-- Version check (Version.lua, Signature.lua, Style.Notice): signed release
-- notes over the hidden channel, forged notes refused, the update window once
-- a session; the pacing that keeps a 10,000-copy channel quiet.
local scenarios, T = ...
local check, slash = T.check, T.slash

local P = "TALODV"
local CH = "TALODVersion"

-- Test key and notes signed with it (tools/release_sign.py functions, a key made for the tests only).
local KEY = { bytes = 128, n = "ad605856675d50b2aa66d63a45d386b29b154b63e39c72457c11cc4c9dbe9bb439e137b09e275439c031f7b00d6d93694e5d479e59e59627873c37adc029f11e8391a28b69750e86776c215c140d89f0bf1f1e5113689bac839e4fb18af5d2ca3711b786de505f9b039d58a55a7ecf6b06b9b9e6cb3dac5db01cb35bdb8e9165", r2 = "152a1f993ee5d474c9b0489edbc9377a9cd564fea57a4f2fcddfe81eadbef69bc928eb7481ad0a1d36d5fa29efec9f0f7367382db6cf1ef07fca9ae3d8d31d9df74dbcb57c22b223d9bbe0e4c08ba5a8a78165df81b3b291448b54c4b6efd25520e564806be1b72333a7e107cb7f51c9e054d7ed30643086f26e980d41e09b5d", ninv = 5883795 }
local NOTES = {
    ["0.23.0"] = { v = "0.23.0", d = "2026-09-01", s = "N+55sstClgcDoaoFVJzvBFLBg9iQ9sPdo/q894mEaQNECiNKtm9GKUKZFtV5I0btk7H6c42qC/uecgTXmQK3m2tHSkDBRcINYlPwW8k6QxdQyQh2BexNTXQMsm3bHXUdRqGJwZMQf8n8cGl5aqVIKqgZoUgSY0wNpsBfgVVXR+w=" },
    ["0.24.0"] = { v = "0.24.0", d = "2026-10-09", s = "KelqaSGOXP8meTZFZqJdkZJipvyvsT1953oli10nDKwKgB38hSRZzNO8fD5ITMF92CXvthdNMTYYpHjOiHSg3anZtuE/oCafmCN4ojtrQOrwDcQzTqZSJuAUtoaCa5P2Z8ih/+q1Mdq+OefmLOKat1VyFd/3s+kKzYy1pir0I8s=" },
    ["0.25.0"] = { v = "0.25.0", d = "2026-10-20", s = "kB0ltvL82ic1n6MPz1/Wzenx03PEKSyIxI7CDUQFP7779yZPHx2UaXQfI2ZFrCk6elAcyVg7yNDjZmb+rO0Dx8MdN7Q+v8qzLj29z/CEgVVKQv6Kl2sN1AoMh5M/7ow9FhfIvBIDbvD9x+Nr6yUTxONSFrbVszd9mk1BlIrHsA0=" },
    ["0.26.0"] = { v = "0.26.0", d = "2026-11-01", s = "V5wbvUI005kou6XUIhNwumx7ZJ96oFJU/MNq46iWZOs5xe0prYltx4oeXUPl/HJOpgWafkpEQRDbTwJkB4LXO2lC3vfofRJM52dQU72zr+BcOaMYLr6zDIO4SGtLOKzSWWVUsrm3tk9lKNpPqUPiDzltj/oc/LXOvHIs3/1XSeQ=" },
}

-- Boots with the test key in place of Release.lua's, before the modules start.
local function boot(version, opts)
    opts = opts or {}
    MOCK.iface = 11509
    MOCK.metadata = { Version = version or "0.24.0" }
    if opts.db then TALODDB = opts.db end
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Tester", level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    ns.RELEASE_KEY = KEY
    ns.RELEASE_NOTE = opts.note
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    MOCK.addonMessages = {}
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    return ns
end

local function wait(seconds)
    for _ = 1, math.ceil(seconds / 0.5) do MOCK.Tick(0.5) end
end

local function sent(kind)
    local n = 0
    for _, m in ipairs(MOCK.addonMessages) do
        if m[1] == P and m[2]:find("^" .. kind .. "~") and m[3] == "CHANNEL" then n = n + 1 end
    end
    return n
end

local function lastSent(kind)
    for i = #MOCK.addonMessages, 1, -1 do
        local m = MOCK.addonMessages[i]
        if m[2]:find("^" .. kind .. "~") then return m[2] end
    end
end

local function msg(text, sender) MOCK.FireEvent("CHAT_MSG_ADDON", P, text, "CHANNEL", sender or "Other") end
local function noteMsg(n, sig) return "N~" .. n.v .. "~" .. n.d .. "~" .. (sig or n.s) end
local function shown() return TALODUpdateNotice ~= nil and TALODUpdateNotice:IsShown() end

scenarios.version_signature = function()
    local ns = boot()
    local Sig, V = ns.Signature, ns.Version
    local n = NOTES["0.25.0"]
    check(Sig.Verify("TALOD|0.25.0|2026-10-20", n.s, KEY), "a real note checks out")
    check(not Sig.Verify("TALOD|0.25.1|2026-10-20", n.s, KEY), "a changed version fails")
    check(not Sig.Verify("TALOD|0.25.0|2026-10-21", n.s, KEY), "a changed date fails")
    check(not Sig.Verify("TALOD|0.26.0|2026-11-01", n.s, KEY), "another note's signature fails")
    local flipped = (n.s:sub(1, 1) == "A" and "B" or "A") .. n.s:sub(2)
    check(not Sig.Verify("TALOD|0.25.0|2026-10-20", flipped, KEY), "a changed signature fails")
    check(not Sig.Verify("TALOD|0.25.0|2026-10-20", "junk", KEY) and not Sig.Verify("TALOD|0.25.0|2026-10-20", n.s, nil), "junk / no key")
    check(V.Compare("0.23.5", "0.24.0") == -1 and V.Compare("1.0.0", "0.99.9") == 1 and V.Parse("?") == nil, "versions")
    -- The wait is skewed late: most draws near the end, a few early.
    check(V.Wait(0) == 0 and math.abs(V.Wait(1) - 30) < 1e-6 and V.Wait(0.5) > 25, "late-skewed wait")
end

scenarios.version_channel = function()
    local ns = boot("0.24.0")
    local V = ns.Version

    -- Joins the hidden channel 20 s after login, then asks once.
    wait(10)
    check(MOCK.channels[CH] == nil, "not joined before 20 s")
    wait(12)
    check(MOCK.channels[CH] ~= nil, "joined")
    wait(4)
    check(sent("Q") == 1 and lastSent("Q") == "Q~0.24.0", "asked once with this version: " .. tostring(lastSent("Q")))

    -- Its lines never reach chat.
    check(MOCK.ChatHidden("CHAT_MSG_CHANNEL_NOTICE", "YOU_JOINED", "", "", "5. " .. CH, "", "", 0, 5, CH), "join notice hidden")
    check(MOCK.ChatHidden("CHAT_MSG_CHANNEL", "hi", "Troll", "", "5. " .. CH, "", "", 0, 5, CH), "chat in it hidden")
    check(not MOCK.ChatHidden("CHAT_MSG_CHANNEL", "hi", "Someone", "", "2. Trade", "", "", 0, 2, "Trade"), "Trade untouched")

    -- Forged notes: a fake version, a borrowed signature, junk. None counts.
    msg("N~9.9.9~2026-10-20~" .. NOTES["0.25.0"].s, "Troll")
    wait(3)
    msg(noteMsg(NOTES["0.25.0"], NOTES["0.26.0"].s), "Troll")
    wait(3)
    msg("N~0.30.0~2026-12-01~AAAA", "Troll")
    wait(3)
    check(V.Newer() == nil and not shown(), "forged notes ignored")
    check(V.stats.invalid == 3, "three failed checks: " .. V.stats.invalid)
    msg("N~9.9.9~2026-10-20~" .. NOTES["0.25.0"].s, "Troll")
    wait(3)
    check(V.stats.invalid == 3, "a known forgery is not checked twice")

    -- A real note: checked after combat (the check is a background job), learned, saved, and the window opens.
    MOCK.lockdown = true
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    wait(3)
    check(V.Newer() == nil and not shown(), "not checked in combat")
    MOCK.lockdown = false
    wait(3)
    check(V.Newer() and V.Newer().v == "0.25.0", "real note learned")
    check(TALODDB.versionNews.v == "0.25.0" and TALODDB.versionNews.s == NOTES["0.25.0"].s, "saved with its signature")
    check(shown() and TALODUpdateNotice.headline:GetText():find("0.25.0", 1, true), "window opens")
    TALODUpdateNotice:ShowPage("manual")
    check(TALODUpdateNotice.blocks[1].copy:IsShown(), "manual page with the copy link")
    TALODUpdateNotice:Hide()

    -- Once a session: a still newer note, or the same one again, does not reopen it.
    msg(noteMsg(NOTES["0.26.0"]), "Updater2")
    wait(3)
    msg(noteMsg(NOTES["0.26.0"]), "Updater3")
    wait(3)
    check(V.Newer().v == "0.26.0" and not shown(), "newer news learned, window not reopened")
end

-- Answers: one note covers every ask before it; a real note heard first keeps
-- this copy quiet; a fake one does not; once a minute on the channel, once
-- every 30 minutes from this copy.
scenarios.version_answers = function()
    local news = NOTES["0.25.0"]
    local ns = boot("0.25.0", { note = news })
    local V = ns.Version
    wait(26)
    MOCK.addonMessages = {}

    -- Two asks from copies behind: one answer, after the wait.
    msg("Q~0.24.0", "Behind1")
    wait(5)
    msg("Q~0.23.0", "Behind2")
    wait(35)
    check(sent("N") == 1 and lastSent("N") == noteMsg(news), "one answer for both asks: " .. sent("N"))

    -- Up-to-date asks get nothing.
    msg("Q~0.25.0", "Current")
    wait(40)
    check(sent("N") == 1, "no answer to a copy that knows as much")

    -- 0.34.5: an asker it answered within 30 minutes is left to the others; a new
    -- asker is answered (no flat 30-minute silence after answering anyone).
    msg("Q~0.24.0", "Behind1")
    wait(100)
    check(sent("N") == 1, "the same asker within 30 minutes: no second answer")
    msg("Q~0.24.0", "Behind3")
    wait(100)
    check(sent("N") == 2, "a new asker is answered: " .. sent("N"))
end

scenarios.version_answer_suppressed = function()
    local news = NOTES["0.25.0"]
    local ns = boot("0.25.0", { note = news })
    wait(26)
    MOCK.addonMessages = {}

    -- Another copy's real note after the ask: quiet.
    msg("Q~0.24.0", "Behind1")
    wait(0.5)
    msg(noteMsg(news), "FasterCopy")
    wait(40)
    check(sent("N") == 0, "another copy answered first: quiet")

    -- Within a minute of that note an ask waits for the channel gap, then gets one answer.
    msg("Q~0.24.0", "Behind2")
    wait(20)
    check(sent("N") == 0, "the channel heard the note less than a minute ago")
    wait(80)
    check(sent("N") == 1, "answered after the channel gap")
end

scenarios.version_fake_cannot_silence = function()
    local news = NOTES["0.25.0"]
    local ns = boot("0.25.0", { note = news })
    wait(26)
    MOCK.addonMessages = {}
    -- A troll repeats a fake note for the newest version to keep everyone quiet.
    msg("Q~0.24.0", "Behind1")
    for _ = 1, 8 do
        msg(noteMsg(news, NOTES["0.26.0"].s), "Troll")
        wait(5)
    end
    check(sent("N") == 1, "fakes do not silence the real answer: " .. sent("N"))
end

scenarios.version_hourly_ask = function()
    -- Asked on this realm ten minutes ago (any character of the account): no ask at this login.
    local ns = boot("0.24.0", { db = { versionAskedAt = MOCK.now - 600,
        versionChannels = { ["Mockrealm|Alliance"] = { a = MOCK.now - 600, c = MOCK.now - 600,
            ag = MOCK.time - 600, cg = MOCK.time - 600 } } } })
    wait(30)
    check(sent("Q") == 0, "asked recently: quiet login")
    -- An hour after the last ask (counted on the session clock), the session asks again, once.
    for _ = 1, 1480 do MOCK.Tick(2) end
    check(sent("Q") == 0, "not before the hour")
    for _ = 1, 20 do MOCK.Tick(2) end
    check(sent("Q") == 1, "asks again after an hour")
    wait(70)
    check(sent("Q") == 1, "once")
    check(TALODDB.versionAskedAt == MOCK.now, "remembered for the account")
end

scenarios.version_flood = function()
    local ns = boot("0.24.0")
    wait(26)
    -- 300 messages in one second: 10 handled, the rest dropped and counted.
    for i = 1, 300 do msg("Q~0.0." .. i, "Spammer" .. i) end
    check(ns.Version.stats.qIn == 10 and ns.Version.stats.dropped == 290,
        "flood capped: " .. ns.Version.stats.qIn .. " handled, " .. ns.Version.stats.dropped .. " dropped")
    wait(2)
    msg("Q~0.0.1", "Later")
    check(ns.Version.stats.qIn == 11, "next second handled again")
end

scenarios.version_channel_locked = function()
    -- Someone owns the channel and set a password: the copies move to the next name.
    MOCK.channelsLocked[CH] = true
    boot("0.24.0")
    wait(45)
    check(MOCK.channels[CH] == nil and MOCK.channels[CH .. "2"] ~= nil, "joined the second channel")
    check(sent("Q") == 1, "asked there")
    check(MOCK.ChatHidden("CHAT_MSG_CHANNEL", "hi", "Troll", "", "6. " .. CH .. "2", "", "", 0, 6, CH .. "2"), "second channel hidden too")
end

scenarios.version_every_load = function()
    -- Heard last session: opens at load, until the update.
    local news = NOTES["0.25.0"]
    MOCK.lockdown = true
    local ns = boot("0.24.0", { db = { versionNews = { v = news.v, d = news.d, s = news.s, at = 1 } } })
    wait(1)
    check(not shown(), "not in combat")
    MOCK.lockdown = false
    wait(1)
    check(shown(), "opens at load")
    check(ns.Version.Newer().v == "0.25.0", "still newer")
end

scenarios.version_saved_forgery = function()
    -- A hand-edited save file is checked like a message.
    local ns = boot("0.24.0", { db = { versionNews = { v = "0.99.0", d = "2026-10-20", s = NOTES["0.25.0"].s, at = 1 } } })
    wait(1)
    check(not shown() and ns.Version.Newer() == nil and TALODDB.versionNews.v == nil, "forged save dropped")
end

scenarios.version_updated = function()
    -- Updated to the released version: no window, nothing announced unprompted.
    local own = NOTES["0.25.0"]
    local old = NOTES["0.24.0"]
    boot("0.25.0", { note = own, db = { versionNews = { v = old.v, d = old.d, s = old.s, at = 1 } } })
    wait(60)
    check(not shown(), "up to date: no window")
    check(sent("N") == 0 and sent("Q") == 1, "only the ask")
    slash("version")
    check(shown() and TALODUpdateNotice.headline:GetText():find("You have", 1, true), "/talod version: up-to-date window")
    local tabs = TALODUpdateNotice.tabs
    for _ = 1, 5 do slash("version") end
    check(#TALODUpdateNotice.buttonPool == 1 and TALODUpdateNotice.tabs == tabs, "opening it again reuses its buttons and tabs")
    slash("version status")
end

scenarios.version_off_and_full = function()
    local ns = boot("0.24.0", { db = { versionCheck = false } })
    wait(30)
    check(MOCK.channels[CH] == nil and #MOCK.addonMessages == 0, "off: no channel, nothing sent")
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    wait(3)
    check(ns.Version.Newer() == nil, "off: nothing heard")
    -- On again with every slot taken: tries each name once, says why.
    MOCK.channelsFull = true
    TALODDB.versionCheck = true
    wait(60)
    check(ns.Version.stats.joinTries == 3 and ns.Version.stats.joinError, "three names tried, reason kept")
    check(table.concat(ns.Version.StatusLines(), "\n"):find("password, ban", 1, true), "status says why")
end

-- Fixed draws for the late-skewed waits (math.random() with no arguments only).
local function fixRandom(u)
    local real = math.random
    math.random = function(a, b)
        if a then return real(a, b) end
        return u
    end
end

-- Bigger steps for long stretches (the version check works on GetTime).
local function waitLong(seconds, step)
    step = step or 2
    for _ = 1, math.ceil(seconds / step) do MOCK.Tick(step) end
end

local function statusText(ns) return table.concat(ns.Version.StatusLines(), "\n") end

-- An ask 31 s after a note: the answer waits for the channel gap and then a
-- fresh random wait, so copies that drew late times do not all send the moment
-- the minute is over.
scenarios.version_answer_after_gap = function()
    local news = NOTES["0.25.0"]
    boot("0.25.0", { note = news })
    wait(26)
    MOCK.addonMessages = {}
    fixRandom(0.97)   -- a late draw: about 29.9 s
    msg(noteMsg(news), "FasterCopy")
    wait(31)
    msg("Q~0.24.0", "Behind")
    wait(35)
    check(sent("N") == 0, "no answer right at the end of the channel gap: " .. sent("N"))
    wait(30)
    check(sent("N") == 1, "answered after the gap plus its own wait: " .. sent("N"))
end

-- Losing the channel (left by hand, another addon, a kick): the status says
-- so, the copy joins again later and asks again once.
scenarios.version_channel_lost = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    check(MOCK.channels[CH] ~= nil and sent("Q") == 1, "joined and asked")
    MOCK.channels[CH] = nil
    wait(12)
    local status = statusText(ns)
    check(status:find("left the channel", 1, true) and status:find("next try in 5 min", 1, true), "status says why: " .. status)
    check(V.State and V.State() ~= "checked", "not shown as checked while off the channel")
    waitLong(240)
    check(MOCK.channels[CH] == nil, "waits before joining again")
    waitLong(80)
    check(MOCK.channels[CH] ~= nil, "joined again")
    check(sent("Q") == 2 and lastSent("Q") == "Q~0.24.0", "asked again once: " .. sent("Q"))
    -- Lost again: the next try backs off further, and the extra ask is spent.
    MOCK.channels[CH] = nil
    wait(12)
    check(statusText(ns):find("next try in 15 min", 1, true), "backs off: " .. statusText(ns))
    waitLong(960)
    check(MOCK.channels[CH] ~= nil, "joined again after 15 minutes")
    check(sent("Q") == 2, "no third ask within the hour: " .. sent("Q"))
end

-- Every name refused: tries the three names again after 5, 15, then every 30 minutes.
scenarios.version_join_retry = function()
    MOCK.channelsLocked[CH], MOCK.channelsLocked[CH .. "2"], MOCK.channelsLocked[CH .. "3"] = true, true, true
    local ns = boot("0.24.0")
    local V = ns.Version
    waitLong(60)
    check(V.stats.joinTries == 3, "three names tried: " .. V.stats.joinTries)
    local status = statusText(ns)
    check(status:find("password, ban", 1, true) and status:find("next try in 5 min", 1, true), "status: " .. status)
    waitLong(240)
    check(V.stats.joinTries == 3, "waits five minutes: " .. V.stats.joinTries)
    waitLong(100)
    check(V.stats.joinTries == 6, "second round: " .. V.stats.joinTries)
    check(statusText(ns):find("next try in 15 min", 1, true), "then fifteen: " .. statusText(ns))
    waitLong(800)
    check(V.stats.joinTries == 6, "waits fifteen minutes: " .. V.stats.joinTries)
    waitLong(150)
    check(V.stats.joinTries == 9, "third round: " .. V.stats.joinTries)
    check(statusText(ns):find("next try in 30 min", 1, true), "then thirty: " .. statusText(ns))
    waitLong(1900)
    check(V.stats.joinTries == 12, "fourth round after thirty minutes: " .. V.stats.joinTries)
    waitLong(1600)
    check(V.stats.joinTries == 12, "the next one thirty minutes later, not sooner: " .. V.stats.joinTries)
    check(sent("Q") == 0, "nothing sent without a channel")
    -- The second name frees up: the next round (still thirty minutes on) joins it and asks.
    MOCK.channelsLocked[CH .. "2"] = nil
    waitLong(300)
    check(MOCK.channels[CH .. "2"] ~= nil and sent("Q") == 1, "joined the second name and asked")
    check(V.State() == "checked", "checked: " .. tostring(V.State()))
end

-- /talod version: an unknown state is never shown as fine.
scenarios.version_status_unknown = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    slash("version")
    check(V.State and V.State() == "waiting" and TALODUpdateNotice.tone ~= "good", "before the join: " .. tostring(TALODUpdateNotice.tone))
    check(TALODUpdateNotice.sub:GetText():find("Not checked", 1, true), "says it: " .. TALODUpdateNotice.sub:GetText())
    TALODUpdateNotice:Hide()
    wait(26)
    slash("version")
    check(V.State() == "waiting" and TALODUpdateNotice.tone ~= "good", "asked, answers not in yet: " .. tostring(V.State()))
    TALODUpdateNotice:Hide()
    wait(90)
    slash("version")
    check(V.State() == "checked" and TALODUpdateNotice.tone == "good", "asked and listened: " .. tostring(V.State()))
    TALODUpdateNotice:Hide()
    TALODDB.versionCheck = false
    wait(1)
    slash("version")
    check(V.State() == "off" and TALODUpdateNotice.tone ~= "good", "off: " .. tostring(TALODUpdateNotice.tone))
    TALODUpdateNotice:Hide()
    -- On again, every name refused: unknown, with the reason.
    MOCK.channelsLocked[CH], MOCK.channelsLocked[CH .. "2"], MOCK.channelsLocked[CH .. "3"] = true, true, true
    TALODDB.versionCheck = true
    waitLong(60)
    slash("version")
    local sub = TALODUpdateNotice.sub:GetText()
    check(V.State() == "nochannel" and TALODUpdateNotice.tone ~= "good", "no channel: " .. tostring(V.State()))
    check(sub:find("password, ban", 1, true) and sub:find("5 min", 1, true), "reason in the window: " .. sub)
end

-- The window opens again at each /reload, so the button does not promise "next login".
scenarios.version_remind_label = function()
    local news = NOTES["0.25.0"]
    boot("0.24.0", { db = { versionNews = { v = news.v, d = news.d, s = news.s, at = 1 } } })
    wait(1)
    check(shown(), "opens")
    local b = TALODUpdateNotice.buttonPool[1]
    local label = b.label:GetText()
    check(not label:lower():find("login", 1, true), "label: " .. label)
    check(tostring(b.tip):find("reload", 1, true), "tooltip names /reload: " .. tostring(b.tip))
end

-- Hidden (secret) message arguments are counted and shown in the status.
scenarios.version_secret_args = function()
    MOCK.EnableSecrets()
    local ns = boot("0.24.0")
    wait(26)
    MOCK.FireEvent("CHAT_MSG_ADDON", P, MOCK.Secret("Q~0.23.0"), "CHANNEL", "Other")
    MOCK.FireEvent("CHAT_MSG_ADDON", P, "Q~0.23.0", "CHANNEL", MOCK.Secret("Other"))
    check(ns.Version.stats.hidden == 2 and ns.Version.stats.qIn == 0, "two hidden: " .. tostring(ns.Version.stats.hidden))
    check(statusText(ns):find("2 hidden", 1, true), "status shows them: " .. statusText(ns))
end

-- One fast sender gets a share of the inbox, not all of it.
scenarios.version_inbox_per_sender = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    for _ = 1, 50 do msg("Q~0.0.1", "Spammer") end
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    msg("Q~0.23.0", "Other")
    check(V.stats.qIn == 3, "the spammer's share plus the other ask: " .. V.stats.qIn)
    check(V.stats.nIn == 1, "the real note got in: " .. V.stats.nIn)
    wait(3)
    check(V.Newer() and V.Newer().v == "0.25.0", "learned")
end

-- The check queue: senders never checked go in the order they arrived (a
-- claimed higher version does not jump the queue), and a full queue makes room
-- for a newcomer by dropping a sender whose notes already failed.
scenarios.version_check_queue_order = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    for i = 1, 5 do msg("N~0.99.0~2026-12-01~FAKE" .. i, "Forger" .. i) end
    wait(1)
    check(V.Newer() and V.Newer().v == "0.25.0", "the first to arrive is checked first: " .. V.stats.invalid)
end

scenarios.version_check_queue_full = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    local function forgeries(round)
        for i = 1, 20 do
            msg("N~0.99.0~2026-12-01~R" .. round .. "F" .. i, "Forger" .. i)
            if i % 10 == 0 then MOCK.time = MOCK.time + 1 end   -- the next second, no tick: the queue stays as filled
        end
    end
    forgeries(1)
    waitLong(50, 0.5)
    check(V.stats.invalid == 20, "twenty forgeries checked: " .. V.stats.invalid)
    forgeries(2)
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    wait(1)
    check(V.Newer() and V.Newer().v == "0.25.0", "the real note took a failed sender's place: " .. V.stats.invalid)
end

-- An older copy that hears an ask naming a newer version asks at once (after a
-- short random wait), once a session; another copy's ask makes it unneeded.
scenarios.version_ask_on_newer = function()
    local ns = boot("0.25.0")
    local V = ns.Version
    wait(26)
    check(sent("Q") == 1, "asked at login")
    MOCK.addonMessages = {}
    msg("Q~0.26.0", "Holder")
    wait(66)   -- at once, or once the hard cap's 60 s gap after the login ask is over: a held ask
               -- is tried again every 5 s, so up to 5 s (and a tick) after the gap
    check(sent("Q") == 1 and lastSent("Q") == "Q~0.25.0", "asked again at once: " .. sent("Q"))
    msg(noteMsg(NOTES["0.26.0"]), "Holder")
    wait(3)
    check(V.Newer() and V.Newer().v == "0.26.0", "learned")
    -- Once a session.
    msg("Q~0.27.0", "Newest")
    wait(15)
    check(sent("Q") == 1, "once a session: " .. sent("Q"))
end

scenarios.version_ask_on_newer_crowd = function()
    local ns = boot("0.25.0")
    wait(26)
    MOCK.addonMessages = {}
    fixRandom(0.9)
    msg("Q~0.26.0", "Holder")
    wait(0.5)
    msg("Q~0.25.0", "OtherOld")   -- another old copy asked first: its answer reaches this one too
    wait(15)
    check(sent("Q") == 0, "someone else asked: quiet: " .. sent("Q"))
    msg("Q~0.25.0", "Same")
    wait(15)
    check(sent("Q") == 0, "an ask for what it knows: quiet")
    check(ns.Version.stats.qIn == 3, "asks heard: " .. ns.Version.stats.qIn)
end

-- One missed read (a loading screen, say) is not a lost channel: two in a row are.
scenarios.version_channel_blip = function()
    local ns = boot("0.24.0")
    wait(26)
    local id = MOCK.channels[CH]
    MOCK.channels[CH] = nil
    wait(4)
    MOCK.channels[CH] = id
    wait(20)
    check(ns.Version.stats.lost == 0 and ns.Version.State() ~= "nochannel", "still joined: " .. ns.Version.stats.lost)
end

-- 0.34.3 ------------------------------------------------------------------

-- A note's signature check is spread over frames as a background job: never
-- more than a few ms of it in one frame, and the note counts only once the
-- last step is done. PERF_MS (tests/run.py) is a real millisecond clock.
scenarios.version_check_frames = function()
    debugprofilestop = PERF_MS
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    MOCK.Tick(0.25)
    MOCK.Tick(0.25)
    check(V.Newer() == nil, "not counted before the check is done")
    for _ = 1, 40 do MOCK.Tick(0.25) end
    check(V.Newer() and V.Newer().v == "0.25.0", "learned once the check finished")
    local st = V.stats
    check((st.checkFrames or 0) >= 2, "spread over frames: " .. tostring(st.checkFrames))
    check((st.checkMaxMs or 99) <= 4, "worst frame of the check: " .. tostring(st.checkMaxMs) .. " ms")
    -- A forged note goes the same way and fails.
    msg("N~0.99.0~2026-12-01~" .. NOTES["0.26.0"].s, "Forger")
    for _ = 1, 40 do MOCK.Tick(0.25) end
    check(V.stats.invalid == 1 and V.Newer().v == "0.25.0", "forged note fails after its steps")
    check((st.checkMaxMs or 99) <= 4, "worst frame after two checks: " .. tostring(st.checkMaxMs) .. " ms")
    print(string.format("check frames %d, worst %.3f ms", st.checkFrames, st.checkMaxMs))
    debugprofilestop = nil
end

-- The stepped check is the same check: same result on every test vector,
-- with or without steps, and when every step yields its coroutine.
scenarios.version_signature_steps = function()
    local ns = boot()
    local Sig = ns.Signature
    local cases = {}
    for _, n in pairs(NOTES) do
        cases[#cases + 1] = { "TALOD|" .. n.v .. "|" .. n.d, n.s, true }
        cases[#cases + 1] = { "TALOD|" .. n.v .. "|2099-01-01", n.s, false }
        cases[#cases + 1] = { "TALOD|" .. n.v .. "|" .. n.d, (n.s:sub(1, 1) == "A" and "B" or "A") .. n.s:sub(2), false }
        cases[#cases + 1] = { "OTHER|" .. n.v .. "|" .. n.d, n.s, false }
    end
    local broken = {}
    for k, v in pairs(KEY) do broken[k] = v end
    broken.ninv = KEY.ninv + 2
    local n = NOTES["0.25.0"]
    for _, c in ipairs(cases) do
        local plain = Sig.Verify(c[1], c[2], KEY)
        local steps = 0
        local stepped = Sig.Verify(c[1], c[2], KEY, function() steps = steps + 1 end)
        local co = coroutine.create(function() return Sig.Verify(c[1], c[2], KEY, coroutine.yield) end)
        local ok, r = coroutine.resume(co)
        local yields = 0
        while coroutine.status(co) ~= "dead" do yields = yields + 1; ok, r = coroutine.resume(co) end
        check(plain == c[3] and stepped == c[3] and r == c[3], "same result: " .. c[1])
        if c[3] then check(steps == 19 and yields == 19, "19 steps: " .. steps .. " / " .. yields) end
    end
    check(not Sig.Verify("TALOD|0.25.0|" .. n.d, n.s, broken, function() end), "a wrong helper number still fails")
end

-- Asking is per realm and faction (the channel's reach): an ask by another
-- character of the account elsewhere does not count here, and is not shown as checked.
scenarios.version_ask_per_realm = function()
    local ns = boot("0.24.0", { db = { versionAskedAt = MOCK.now - 600,
        versionChannels = { ["Otherrealm|Horde"] = { a = MOCK.now - 600 } } } })
    local V = ns.Version
    wait(21)
    check(V.State() ~= "checked", "joined, not asked here: " .. tostring(V.State()))
    wait(5)
    check(sent("Q") == 1, "asks on its own realm: " .. sent("Q"))
    check(V.State() == "waiting", "listening: " .. tostring(V.State()))
    wait(90)
    check(V.State() == "checked", "then checked")
    local e = TALODDB.versionChannels["Mockrealm|Alliance"]
    -- (the mock's time() stands still: c is the ask's time counted back from now)
    check(e and e.a == MOCK.now and e.c and e.c >= MOCK.now - 120, "kept for this realm")
end

scenarios.version_ask_per_realm_same = function()
    local ns = boot("0.24.0", { db = { versionAskedAt = MOCK.now - 600,
        versionChannels = { ["Mockrealm|Alliance"] = { a = MOCK.now - 600, c = MOCK.now - 600,
            ag = MOCK.time - 600, cg = MOCK.time - 600 } } } })
    wait(30)
    check(sent("Q") == 0, "asked on this realm ten minutes ago: quiet")
    check(ns.Version.State() == "checked", "checked: " .. tostring(ns.Version.State()))
end

-- Six senders at two messages a second and the real note in the same second: the note is read.
scenarios.version_notes_not_starved = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    for i = 1, 6 do msg("Q~0.0." .. i, "Asker" .. i); msg("Q~0.0." .. i, "Asker" .. i) end
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    check(V.stats.nIn == 1, "the note got in past six askers: " .. V.stats.nIn)
    wait(1)
    for i = 1, 6 do msg("N~0.99.0~2026-12-01~F" .. i .. "A", "Forger" .. i); msg("N~0.99.0~2026-12-01~F" .. i .. "B", "Forger" .. i) end
    msg(noteMsg(NOTES["0.26.0"]), "Updater2")
    check(V.stats.nIn == 14, "and past six note forgers: " .. V.stats.nIn)
    wait(60)
    check(V.Newer() and V.Newer().v == "0.26.0", "learned")
end

-- Thirty forged notes from new names a quarter second apart, then the real one: it is checked.
scenarios.version_check_queue_flood = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    for i = 1, 30 do
        msg("N~0.99.0~2026-12-01~Q" .. i, "Fresh" .. i)
        MOCK.Tick(0.25)
    end
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    wait(10)
    check(V.Newer() and V.Newer().v == "0.25.0", "real note checked within 10 s: " .. V.stats.invalid .. " invalid")
end

-- A forged ask naming a higher version spends the extra ask for that version
-- only; a later real one still gets its quick ask (20 minutes on at the latest).
scenarios.version_extra_ask_forged = function()
    local ns = boot("0.25.0")
    local V = ns.Version
    wait(26)
    MOCK.addonMessages = {}
    msg("Q~99.0.0", "Troll")
    wait(66)   -- 60 s after the login ask at the earliest (the hard cap's gap), tried again every 5 s
    check(sent("Q") == 1, "one extra ask: " .. sent("Q"))
    for _ = 1, 4 do msg("Q~99.0.0", "Troll"); wait(15) end
    check(sent("Q") == 1, "the same claim again: nothing: " .. sent("Q"))
    waitLong(1200)
    msg("Q~0.26.0", "Holder")
    wait(11)
    check(sent("Q") == 2, "a real newer version named later: asked again: " .. sent("Q"))
    msg(noteMsg(NOTES["0.26.0"]), "Holder")
    wait(3)
    check(V.Newer() and V.Newer().v == "0.26.0", "learned")
end

scenarios.version_extra_ask_spaced = function()
    boot("0.25.0")
    wait(26)
    MOCK.addonMessages = {}
    msg("Q~99.0.0", "Troll")
    wait(66)   -- 60 s after the login ask at the earliest (the hard cap's gap), tried again every 5 s
    msg("Q~99.0.1", "Troll")
    wait(60)
    check(sent("Q") == 1, "a second claimed version within 20 minutes waits: " .. sent("Q"))
    waitLong(1170)
    check(sent("Q") == 2, "then asks: " .. sent("Q"))
end

-- A join call that raises an error moves to the next name and backs off, with the reason.
scenarios.version_join_error = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    local real = JoinTemporaryChannel
    JoinTemporaryChannel = function() error("join exploded") end
    waitLong(60)
    check(V.stats.joinTries == 3, "three names: " .. V.stats.joinTries)
    local status = statusText(ns)
    check(status:find("join exploded", 1, true) and status:find("next try in 5 min", 1, true), "reason: " .. status)
    check(V.State() == "nochannel", "nochannel: " .. tostring(V.State()))
    waitLong(200)
    check(V.stats.joinTries == 3, "backs off: " .. V.stats.joinTries)
    JoinTemporaryChannel = real
    waitLong(120)
    check(MOCK.channels[CH] ~= nil, "joined at the next try")
end

-- The channel's last note and this copy's last answer are kept across a /reload.
scenarios.version_reload_keeps_limits = function()
    local news = NOTES["0.25.0"]
    boot("0.25.0", { note = news, db = { versionChannels = {
        ["Mockrealm|Alliance"] = { a = MOCK.now - 7200, s = MOCK.now - 300,
            w = { MOCK.now - 3000, MOCK.now - 2000, MOCK.now - 1000, MOCK.now - 600, MOCK.now - 300 } } } } })
    wait(26)
    MOCK.addonMessages = {}
    msg("Q~0.24.0", "Behind")
    wait(40)
    check(sent("N") == 0, "5 notes in the hour before the reload: quiet")
end

scenarios.version_reload_keeps_heard = function()
    local news = NOTES["0.25.0"]
    boot("0.25.0", { note = news, db = { versionChannels = {
        ["Mockrealm|Alliance"] = { a = MOCK.now - 7200, h = MOCK.now - 20, hv = "0.25.0" } } } })
    wait(1)
    fixRandom(0.0)
    wait(25)   -- 46 s since the note was heard
    MOCK.addonMessages = {}
    msg("Q~0.24.0", "Behind")
    wait(10)
    check(sent("N") == 0, "the channel heard it under a minute ago: waits")
    wait(20)
    check(sent("N") == 1, "then answers: " .. sent("N"))
    local e = TALODDB.versionChannels["Mockrealm|Alliance"]
    check(e.s == MOCK.now and e.hv == "0.25.0" and e.h == MOCK.now, "kept: sent and heard")
end

-- Joins and asks wait for the end of combat.
scenarios.version_combat_defers = function()
    MOCK.channelsLocked[CH], MOCK.channelsLocked[CH .. "2"], MOCK.channelsLocked[CH .. "3"] = true, true, true
    local ns = boot("0.24.0")
    local V = ns.Version
    waitLong(60)
    check(V.stats.joinTries == 3, "first round")
    MOCK.channelsLocked[CH] = nil
    MOCK.lockdown = true
    waitLong(300)
    check(V.stats.joinTries == 3 and MOCK.channels[CH] == nil, "no join in combat: " .. V.stats.joinTries)
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    check(V.stats.joinTries == 4, "joins as combat ends: " .. V.stats.joinTries)
    wait(2)
    check(MOCK.channels[CH] ~= nil, "joined")
    MOCK.lockdown = true
    wait(10)
    check(sent("Q") == 0, "no ask in combat")
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    wait(1)
    check(sent("Q") == 1, "asks after combat: " .. sent("Q"))
end

-- Another character asked here but left before any answer could come: this copy asks.
scenarios.version_ask_not_covered = function()
    boot("0.24.0", { db = { versionChannels = { ["Mockrealm|Alliance"] = { a = MOCK.now - 600 } } } })
    wait(30)
    check(sent("Q") == 1, "asks: " .. sent("Q"))
end

-- A check paused by a long fight (background jobs wait for the end of combat) is finished afterwards, not dropped.
scenarios.version_check_long_combat = function()
    debugprofilestop = PERF_MS
    local ns = boot("0.24.0")
    wait(26)
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    MOCK.Tick(0.25)
    MOCK.Tick(0.25)
    MOCK.lockdown = true
    waitLong(400)
    check(ns.Version.Newer() == nil, "not finished in combat")
    MOCK.lockdown = false
    for _ = 1, 40 do MOCK.Tick(0.25) end
    check(ns.Version.Newer() and ns.Version.Newer().v == "0.25.0", "finished after combat")
    debugprofilestop = nil
end

-- A clock that moves a fixed 0.25 ms at every read: the stepped check pauses
-- the same way on every machine (no real timing involved).
local function steppedClock()
    local ms = 0
    debugprofilestop = function() ms = ms + 0.25 return ms end
end

-- The frames are timed on this thread's CPU clock, as the frame-budget
-- scenarios are (TALOD_CPU_MS from tests/run.py): a busy machine does not
-- count. The addon's own clock (debugprofilestop) stays PERF_MS, cheap to
-- read: it is read on every note, and a costlier read would be timed too.
local cpuMs = TALOD_CPU_MS or function() return os.clock() * 1000 end

-- 600 notes from 300 senders in one frame (a real one among them): every frame
-- stays within the budget, none is dropped for the crowd, the real one is learned.
scenarios.version_note_burst = function()
    -- Three to five bursts, each on a fresh load (the first on a fresh Lua
    -- state), held to the frame rule by T.frameRule: the first burst's worst
    -- frame, the median of the bursts' worst frames, and each frame at its
    -- cheapest over them.
    local runs, slices = {}, {}
    local ns
    for run = 1, 5 do
        debugprofilestop = PERF_MS
        if run > 1 then
            -- A fresh load on the same saved table (the old frames gone).
            MOCK.FireEvent("PLAYER_LOGOUT")
            for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
            for k in pairs(MOCK.events) do MOCK.events[k] = nil end
            MOCK.timers = {}
        end
        ns = boot("0.24.0", run > 1 and { db = TALODDB } or nil)
        local V = ns.Version
        wait(26)
        -- The other modules' background work after login done first: the slices measured below
        -- are the version check's (it keeps about 1 ms of a frame), not the login warm-up's.
        for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.05) end
        -- The messages are built first and handed to the version check directly: the
        -- time measured is its own (the mock's event dispatch is not the addon's).
        local texts, names = {}, {}
        for i = 1, 300 do
            if i == 150 then texts[#texts + 1], names[#names + 1] = noteMsg(NOTES["0.25.0"]), "Updater" end
            texts[#texts + 1], names[#names + 1] = "N~0.99.0~2026-12-01~B" .. i .. "x", "Burst" .. i
            texts[#texts + 1], names[#names + 1] = "N~0.99.1~2026-12-01~B" .. i .. "y", "Burst" .. i
        end
        -- Garbage the other modules left at load is collected first: the frames
        -- measured below count the version check's own work and garbage, not a
        -- collector step that pays off the whole addon's start-up.
        collectgarbage("collect")
        local sw = T.sliceWatch(ns)
        sw.worst = 0
        local read0 = V.stats.nIn
        local t0 = cpuMs()
        for i = 1, #texts do V.OnMessage(P, texts[i], "CHANNEL", names[i]) end
        MOCK.Tick(1 / 60)
        local costs = { cpuMs() - t0 }
        for _ = 1, 60 do
            local t = cpuMs()
            MOCK.Tick(1 / 60)
            costs[#costs + 1] = cpuMs() - t
        end
        runs[run], slices[run] = costs, sw.worst
        check(V.stats.nIn - read0 == 601 and V.stats.dropped == 0, "all read, none dropped: " .. (V.stats.nIn - read0) .. " / " .. V.stats.dropped)
        debugprofilestop = nil
        if run >= 3 and T.frameHeld(runs) <= 4.07 then break end
    end
    -- The check's steps keep about 1 ms of a frame (Data.Pause).
    T.frameRule("600-note burst", runs, nil, slices, 1.25)
    -- Mid-queue behind 300 never-checked senders: reached from both ends of the turn order.
    debugprofilestop = PERF_MS
    waitLong(1500)
    debugprofilestop = nil
    local V = ns.Version
    check(V.Newer() and V.Newer().v == "0.25.0", "the real note among them learned: " .. V.stats.invalid .. " invalid")
end

-- A check really spans frames (stepped clock); a second note that arrives while
-- it is paused waits and is checked after it.
scenarios.version_check_stepped = function()
    steppedClock()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    -- The login warm-up done first (on this clock it takes many frames): the
    -- check is then the only job, as the rest of the test assumes.
    for _ = 1, 20000 do if not ns.Data.Busy() then break end MOCK.Tick(0.25) end
    check(not ns.Data.Busy(), "the warm-up is done")
    local frames0 = V.stats.checkFrames
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    for _ = 1, 2 do MOCK.Tick(0.25) end
    check(V.Newer() == nil, "paused mid-check: not counted yet")
    msg(noteMsg(NOTES["0.26.0"]), "Updater2")
    for _ = 1, 2 do MOCK.Tick(0.25) end
    check(V.Newer() == nil, "still paused")
    for _ = 1, 120 do MOCK.Tick(0.25) end
    check(V.stats.valid == 2 and V.Newer() and V.Newer().v == "0.26.0", "both checked: " .. V.stats.valid)
    check(V.stats.checkFrames - frames0 >= 10, "each check over several frames: " .. (V.stats.checkFrames - frames0))
    debugprofilestop = nil
end

-- No frames for the background jobs for over five minutes while a check is
-- paused: it goes on from where it stopped; a note after it is checked too.
scenarios.version_check_stalled = function()
    steppedClock()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    -- The login warm-up done first (on this clock it takes many frames): the
    -- check is then the only job, as the rest of the test assumes.
    for _ = 1, 20000 do if not ns.Data.Busy() then break end MOCK.Tick(0.25) end
    check(not ns.Data.Busy(), "the warm-up is done")
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    for _ = 1, 4 do MOCK.Tick(0.25) end
    check(V.Newer() == nil, "paused")
    MOCK.time = MOCK.time + 400   -- no frames at all for 400 s
    msg(noteMsg(NOTES["0.26.0"]), "Updater2")
    for _ = 1, 120 do MOCK.Tick(0.25) end
    check(V.stats.valid == 2 and V.Newer() and V.Newer().v == "0.26.0", "both checked: " .. V.stats.valid)
    debugprofilestop = nil
end

-- The list of senders whose notes failed is full: the oldest is forgotten, not the whole list.
scenarios.version_liars_oldest_first = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    local function forge(name, tag)
        msg("N~0.99.0~2026-12-01~" .. tag, name)
        waitLong(4, 1)
    end
    for i = 1, 3 do forge("Old", "OLD" .. i) end
    for i = 1, 298 do forge("Liar" .. i, "L" .. i) end
    for i = 1, 3 do forge("Recent", "REC" .. i) end
    check(V.stats.invalid == 304, "304 failed checks: " .. V.stats.invalid)
    forge("Newcomer", "NEW1")   -- the 301st sender: one has to go
    check(V.stats.invalid == 305, "newcomer checked")
    local before = V.stats.invalid
    forge("Recent", "REC4")
    check(V.stats.invalid == before, "a sender that failed three times lately is still not heard: " .. V.stats.invalid)
    forge("Old", "OLD4")
    check(V.stats.invalid == before + 1, "the oldest was forgotten: " .. V.stats.invalid)
end

-- Times saved in the future (an edited save, a clock moved back) never stand.
scenarios.version_future_times = function()
    local ns = boot("0.24.0", { db = { versionChannels = { ["Mockrealm|Alliance"] = {
        a = MOCK.now + 5000, c = MOCK.now + 5000, s = MOCK.now + 5000, h = MOCK.now + 5000, hv = "0.24.0" } } } })
    local e = TALODDB.versionChannels["Mockrealm|Alliance"]
    check(e.c == nil and e.a == MOCK.now and e.s == MOCK.now and e.h == MOCK.now, "dropped / set to now")
    wait(22)
    check(ns.Version.State() ~= "checked", "not shown as checked: " .. tostring(ns.Version.State()))
end

-- The wall clock (time()) moves with GetTime() at several sub-second phases:
-- one ask, green once its answers had time to come, no repeat within the hour.
local function askClockPhase(phase)
    MOCK.FollowClock(phase)
    local ns = boot("0.24.0")
    local V = ns.Version
    for _ = 1, 1200 do MOCK.Tick(0.25) end   -- 300 s in quarter seconds
    check(sent("Q") == 1, "phase " .. phase .. ": one ask in 300 s, not " .. sent("Q"))
    check(V.State() == "checked", "phase " .. phase .. ": green after the answers: " .. tostring(V.State()))
    waitLong(3200)
    check(sent("Q") == 1, "phase " .. phase .. ": still one ask after 58 min: " .. sent("Q"))
    waitLong(200)
    check(sent("Q") == 2, "phase " .. phase .. ": the hourly ask: " .. sent("Q"))
end
scenarios.version_ask_clock_phase_0 = function() askClockPhase(0) end
scenarios.version_ask_clock_phase_20 = function() askClockPhase(0.2) end
scenarios.version_ask_clock_phase_45 = function() askClockPhase(0.45) end
scenarios.version_ask_clock_phase_70 = function() askClockPhase(0.7) end
scenarios.version_ask_clock_phase_95 = function() askClockPhase(0.95) end

-- A clock set back mid-session does not keep the status green with no asks.
scenarios.version_clock_set_back = function()
    MOCK.FollowClock(0.5)
    local ns = boot("0.24.0", { db = { versionChannels = { ["Mockrealm|Alliance"] = {
        a = time() - 3000, c = time() - 3000, ag = MOCK.time - 3000, cg = MOCK.time - 3000 } } } })
    local V = ns.Version
    wait(30)
    check(sent("Q") == 0 and V.State() == "checked", "asked 50 min ago here: green, quiet")
    MOCK.lockdown = true          -- in combat: no ask can go out
    MOCK.now = MOCK.now - 7200    -- the clock set back two hours
    waitLong(700)
    check(sent("Q") == 0, "no ask in combat")
    check(V.State() ~= "checked", "an hour since the last ask, whatever the clock says: " .. tostring(V.State()))
    MOCK.lockdown = false
    MOCK.wallFollow = nil
end

-- One sender's notes: two a second, the rest dropped (fails if the share is removed).
scenarios.version_note_sender_share = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    for i = 1, 10 do msg("N~0.9" .. i .. ".0~2026-12-01~S" .. i, "OneSender") end
    check(V.stats.nIn == 2 and V.stats.dropped == 8, "two read, eight dropped: " .. V.stats.nIn .. " / " .. V.stats.dropped)
end

-- 20 notes read a frame; the rest wait in order (no clock involved).
scenarios.version_note_frame_bound = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    for i = 1, 50 do msg("N~0.99.0~2026-12-01~F" .. i, "Frame" .. i) end
    check(V.stats.nIn == 20 and V.NoteQueueLength() == 30, "20 read, 30 waiting: " .. V.stats.nIn)
    MOCK.Tick(0.25)
    check(V.stats.nIn == 40 and V.NoteQueueLength() == 10, "20 more next frame: " .. V.stats.nIn)
    MOCK.Tick(0.25)
    check(V.stats.nIn == 50 and V.NoteQueueLength() == 0, "the rest: " .. V.stats.nIn)
end

-- The note queue holds at most 2,000: the oldest forged-looking entries make
-- room (a sender with its whole share waiting); a single real note is kept.
scenarios.version_note_queue_cap = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    local most = 0
    for i = 1, 1100 do
        if i == 100 then msg(noteMsg(NOTES["0.25.0"]), "Updater") end
        msg("N~0.99.0~2026-12-01~C" .. i .. "x", "Cap" .. i)
        msg("N~0.99.1~2026-12-01~C" .. i .. "y", "Cap" .. i)
        most = math.max(most, V.NoteQueueLength())
    end
    check(most <= 2000, "at most 2,000 waiting: " .. most)
    check(V.NoteQueueLength() == 2000, "full: " .. V.NoteQueueLength())
    waitLong(1500)
    check(V.Newer() and V.Newer().v == "0.25.0", "the real note kept and learned")
end

-- A hard cap on asks whatever the session logic does: drive the one place an
-- ask is sent on every tick for two hours. At most 5 in any 60 minutes
-- (1 hourly + 3 extra + 1 rejoin), never two within 60 s.
scenarios.version_ask_hard_cap = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    local times, n = {}, 0
    for _ = 1, 13 do
        MOCK.Tick(2)
        if sent("Q") > n then times[#times + 1], n = GetTime(), sent("Q") end
    end
    for _ = 1, 3600 do
        MOCK.Tick(2)
        V.SendAsk(GetTime())
        local now = sent("Q")
        if now > n then times[#times + 1], n = GetTime(), now end
    end
    for i = 2, #times do
        check(times[i] - times[i - 1] >= 60, "60 s apart: " .. (times[i] - times[i - 1]))
    end
    for i = 1, #times do
        local inHour = 0
        for j = i, #times do if times[j] - times[i] < 3600 then inHour = inHour + 1 end end
        check(inHour <= 5, "at most 5 in an hour: " .. inHour)
    end
    check(#times >= 6 and #times <= 11, "asks in two hours: " .. #times)
    check(V.stats.askBlocked > 0 and V.stats.askBlockedWhy, "blocked asks counted, with the reason")
    check(statusText(ns):find("ask cap", 1, true), "the status says so: " .. statusText(ns))
end

-- The cap carries across a /reload (kept per realm with the other times).
scenarios.version_ask_cap_reload = function()
    local q = {}
    for i = 1, 5 do q[i] = MOCK.now - 600 + i * 70 end
    local ns = boot("0.24.0", { db = { versionChannels = { ["Mockrealm|Alliance"] = { a = MOCK.now - 200, q = q } } } })
    local V = ns.Version
    wait(26)
    V.SendAsk(GetTime())
    check(sent("Q") == 0, "five asks in the last hour before the reload: blocked")
    check(V.State() ~= "checked", "a blocked ask is not a check: " .. tostring(V.State()))
    check(statusText(ns):find("ask cap", 1, true), "reason shown")
end

-- The minimum gap holds across characters of the account (versionAskedAt).
scenarios.version_ask_gap_account = function()
    local ns = boot("0.24.0", { db = { versionAskedAt = MOCK.now - 20 } })
    local V = ns.Version
    wait(26)
    check(sent("Q") == 0, "another character asked 20 s ago: not yet")
    wait(60)
    check(sent("Q") == 1, "then asks: " .. sent("Q"))
end

-- A /reload: the logout event, then a fresh load on the same saved table; the
-- old frames are gone; GetTime() keeps counting (as in the client).
local function reload(version, opts)
    MOCK.FireEvent("PLAYER_LOGOUT")
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    opts = opts or {}
    opts.db = TALODDB
    return boot(version, opts)
end

local function savedHas(needle)
    local found = false
    local function walk(v, depth)
        if depth > 8 or found then return end
        if type(v) == "string" and v:find(needle, 1, true) then found = true
        elseif type(v) == "table" then for k, x in pairs(v) do walk(k, depth + 1) walk(x, depth + 1) end end
    end
    walk(TALODDB, 0)
    return found
end

-- A real note heard in combat waits for its check: meanwhile the status is
-- unknown, never green. A /reload in combat keeps it unknown (only a flag is
-- saved, nothing from the note), and the copy asks again once combat ends.
scenarios.version_pending_note_status = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0")
    wait(26)
    wait(100)
    check(ns.Version.State() == "checked", "checked before")
    MOCK.lockdown = true
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    wait(3)
    check(ns.Version.State() ~= "checked", "a note waiting for its check: not green: " .. tostring(ns.Version.State()))
    local before = sent("Q")
    ns = reload("0.24.0")
    check(not savedHas(NOTES["0.25.0"].s) and not savedHas("Updater"), "nothing from the note in the saved data")
    wait(40)
    check(ns.Version.State() ~= "checked", "after the reload, in combat: unknown: " .. tostring(ns.Version.State()))
    check(sent("Q") == 0, "no ask in combat")
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    wait(8)   -- the join waited for the end of combat too
    check(sent("Q") == 0, "asked under an hour ago: no new ask for the flag: " .. sent("Q"))
    wait(100)
    check(ns.Version.State() ~= "checked", "no answer checked yet: still unknown")
    waitLong(3500)
    check(sent("Q") == 1, "the next scheduled ask: " .. sent("Q"))
    msg(noteMsg(NOTES["0.25.0"]), "Holder")
    wait(3)
    check(ns.Version.Newer() and ns.Version.Newer().v == "0.25.0", "answer learned")
    check(ns.Version.State() == "checked", "flag cleared once an answer was checked: " .. tostring(ns.Version.State()))
end

local function floodTexts(n, prefix)
    local texts, names = {}, {}
    for i = 1, n do
        texts[i] = "N~0.99.0~2026-12-01~" .. prefix .. i
        names[i] = prefix .. "Name" .. i
    end
    return texts, names
end

-- 5,000 note messages in one frame: the intake is bounded before parsing.
-- Held to the frame rule on the CPU clock over three to five floods (the first
-- on a fresh load) by T.frameRule: the first flood's worst frame, the median
-- of the floods' worst frames, each frame at its cheapest over the floods; and
-- by count, the same on any machine: no frame reads
-- more than NOTE_FRAME_MAX (20) notes, the flood's nor the drain's after it
-- (without the bound every note was read in the flood's frame).
local NOTES_A_FRAME = 20
scenarios.version_flood_cost = function()
    local runs, mostRead, slices = {}, 0, {}
    for run = 1, 5 do
        local ns = run == 1 and boot("0.24.0") or reload("0.24.0")
        local V = ns.Version
        wait(26)
        local texts, names = floodTexts(5000, "Z")
        local sw = T.sliceWatch(ns)
        collectgarbage("collect")
        collectgarbage("stop")
        sw.worst = 0
        local read0 = V.stats.nIn
        local t0 = cpuMs()
        for i = 1, 5000 do V.OnMessage(P, texts[i], "CHANNEL", names[i]) end
        local costs = { cpuMs() - t0 }
        mostRead = math.max(mostRead, V.stats.nIn - read0)
        for i = 1, 120 do
            read0 = V.stats.nIn
            local t = cpuMs()
            MOCK.Tick(1 / 60)
            costs[i + 1] = cpuMs() - t
            mostRead = math.max(mostRead, V.stats.nIn - read0)
        end
        collectgarbage("restart")
        runs[run], slices[run] = costs, sw.worst
        check(V.NoteQueueLength() <= 2000, "queue bounded: " .. V.NoteQueueLength())
        if run >= 3 and T.frameHeld(runs) <= 4.07 then break end
    end
    T.frameRule("5000-message flood", runs, nil, slices, 1.25)
    print(string.format("5000-message flood: at most %d notes read in a frame", mostRead))
    check(mostRead >= 1 and mostRead <= NOTES_A_FRAME, string.format("notes read in one frame: at most %d (%d)", NOTES_A_FRAME, mostRead))
end

-- 1,050 new names in one frame with the real note in the middle: it is learned.
scenarios.version_flood_1050 = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    for i = 1, 1050 do
        if i == 525 then msg(noteMsg(NOTES["0.25.0"]), "Updater") end
        msg("N~0.99.0~2026-12-01~M" .. i, "Mid" .. i)
    end
    waitLong(3000)
    check(V.Newer() and V.Newer().v == "0.25.0", "the real note learned: " .. V.stats.invalid .. " checked")
end

-- A full queue after a flood: a lone sender's note in a later frame survives
-- (a flood entry makes room for it).
scenarios.version_flood_lone_survives = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    local texts, names = floodTexts(2500, "L")
    for i = 1, 2500 do V.OnMessage(P, texts[i], "CHANNEL", names[i]) end
    check(V.NoteQueueLength() == 2000, "full: " .. V.NoteQueueLength())
    MOCK.time = MOCK.time + 0.01   -- the next frame, before any drain
    msg(noteMsg(NOTES["0.25.0"]), "Lone")
    check(V.Queued("Lone") == 1, "the lone note is kept")
end

-- A /reload every 90 s for half an hour: one ask, not one per session.
scenarios.version_reload_no_reask = function()
    MOCK.FollowClock(0.3)   -- time() moves: the saved ask time really ages between loads
    local ns = boot("0.24.0")
    local total = 0
    for _ = 1, 20 do
        waitLong(90)
        total = total + sent("Q")
        ns = reload("0.24.0")
    end
    check(total == 1, "asks over 20 reloads: " .. total)
end

-- Ten realms in turn, a new character each time: at most 6 asks an hour for the account.
scenarios.version_account_cap = function()
    local realm = "Realm1"
    GetRealmName = function() return realm end
    local ns = boot("0.24.0")
    local total = 0
    for i = 1, 20 do
        waitLong(150)
        total = total + sent("Q")
        realm = "Realm" .. ((i % 10) + 1)
        MOCK.units.player = { exists = true, guid = "Player-1-00" .. (10 + i), name = "Alt" .. i, level = 20, faction = "Alliance" }
        ns = reload("0.24.0")
    end
    check(total <= 6, "asks in 50 minutes across ten realms: " .. total)
    check(total >= 5, "still asks on new realms: " .. total)
end

local function forceAsks(V, seconds)
    local n0 = sent("Q")
    for _ = 1, math.ceil(seconds / 2) do
        MOCK.Tick(2)
        V.SendAsk(GetTime())
    end
    return sent("Q") - n0
end

-- The ask log is saved across a real /reload: the cap holds.
scenarios.version_ask_cap_saved = function()
    local ns = boot("0.24.0")
    wait(26)
    local first = sent("Q") + forceAsks(ns.Version, 600)
    check(first == 5, "five asks: " .. first)
    local q = TALODDB.versionChannels["Mockrealm|Alliance"].q
    check(type(q) == "table" and #q == 5, "five kept in the save")
    ns = reload("0.24.0")
    check(forceAsks(ns.Version, 600) == 0, "still capped after the reload")
end

-- Clock forward an hour, then /reload: the cap still holds (GetTime() kept counting).
scenarios.version_clock_forward_reload = function()
    local ns = boot("0.24.0")
    wait(26)
    local first = sent("Q") + forceAsks(ns.Version, 600)
    MOCK.now = MOCK.now + 3700
    ns = reload("0.24.0")
    local second = forceAsks(ns.Version, 600)
    check(first + second <= 5, "at most 5 in the hour: " .. first .. " + " .. second)
end

-- Clock set back a day and the game restarted (GetTime() starts over): saved
-- times in the future count as now, at most an hour; never as a check.
scenarios.version_clock_back_restart = function()
    local ns = boot("0.24.0")
    wait(26)
    forceAsks(ns.Version, 600)
    wait(100)
    MOCK.now = MOCK.now - 86400
    MOCK.time = 50
    ns = reload("0.24.0")
    wait(30)
    check(ns.Version.State() ~= "checked", "not checked from times in the future: " .. tostring(ns.Version.State()))
    check(sent("Q") == 1, "times in the future are unknown, not recent asks: the first ask goes: " .. sent("Q"))
end

-- F1: after a /reload with a real note pending, a forged note checked does not
-- clear the flag; the real one is learned from the answer to the next ask.
scenarios.version_flag_forged_no_clear = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0")
    wait(130)
    MOCK.lockdown = true
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    wait(3)
    ns = reload("0.24.0")
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    wait(30)
    msg("N~0.99.0~2026-12-01~FORGED", "Troll")
    wait(10)
    check(ns.Version.stats.invalid == 1, "the forgery was checked")
    check(ns.Version.State() ~= "checked", "a forged note does not clear the flag: " .. tostring(ns.Version.State()))
    waitLong(3600)
    check(sent("Q") >= 1, "asked again on schedule")
    msg(noteMsg(NOTES["0.25.0"]), "Holder")
    wait(100)
    check(ns.Version.Newer() and ns.Version.Newer().v == "0.25.0", "the real note learned")
    check(ns.Version.State() == "checked", "then green")
end

-- F2: a computer restart (GetTime() from zero again) and a day-old save: the
-- saved times are not trusted (the two clocks disagree): not green, one ask.
scenarios.version_restart_old_save = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0")
    wait(130)
    check(sent("Q") == 1 and ns.Version.State() == "checked", "asked and covered")
    local back = MOCK.time - 200
    MOCK.time = 200 + 0.3
    MOCK.now = MOCK.now + 72000 + back   -- the wall clock 20 hours on, though GetTime() starts over
    ns = reload("0.24.0")
    wait(26)   -- joined (20 s) and past the ask (23 s)
    check(ns.Version.State() ~= "checked", "not green from 20 hours ago: " .. tostring(ns.Version.State()))
    check(sent("Q") == 1, "one ask after the restart: " .. sent("Q"))
end

-- F3: a note read while the check queue is full is held, counted, never dropped silently.
scenarios.version_check_queue_spill = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    MOCK.lockdown = true   -- no checks: the check queue fills
    for f = 1, 20 do
        for i = 1, 20 do msg("N~0.99.0~2026-12-01~S" .. f .. "x" .. i, "Spill" .. f .. "x" .. i) end
        MOCK.Tick(0.25)
    end
    msg("N~0.99.0~2026-12-01~SLAST", "SpillLast")   -- 401: one is taken for its check (it waits for combat)
    MOCK.Tick(0.25)
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    check(V.stats.spilled == 1, "held in the overflow slot: " .. tostring(V.stats.spilled))
    check(V.State() ~= "checked", "unknown")
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    waitLong(120)
    check(V.Newer() and V.Newer().v == "0.25.0", "learned once the queue had room")
end

-- F4: a holder whose note verified sends an old note and then a new one in a flood frame: both kept.
scenarios.version_verified_second_note = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    msg(noteMsg(NOTES["0.25.0"]), "Holly")
    wait(4)
    check(V.Newer() and V.Newer().v == "0.25.0", "first note verified")
    local texts, names = floodTexts(150, "V")
    for i = 1, 150 do V.OnMessage(P, texts[i], "CHANNEL", names[i]) end
    V.OnMessage(P, noteMsg(NOTES["0.25.0"]), "CHANNEL", "Holly")
    V.OnMessage(P, noteMsg(NOTES["0.26.0"]), "CHANNEL", "Holly")
    check(V.Queued("Holly") == 2, "both kept: " .. V.Queued("Holly"))
    waitLong(400)
    check(V.Newer().v == "0.26.0", "the newer one learned")
end

-- F7: a flag time in the future (an edited save) expires within an hour, across /reloads too.
scenarios.version_flag_future = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0", { db = { versionChannels = { ["Mockrealm|Alliance"] = { np = MOCK.now + 99999, npg = 1e9 } } } })
    for _ = 1, 4 do
        waitLong(1200)
        ns = reload("0.24.0")
    end
    wait(5)
    local _, why = ns.Version.State()
    check(not tostring(why):find("before the /reload", 1, true), "the flag expired: " .. tostring(why))
end

-- F8: in a full queue the lone (real) entry is never evicted before flood entries.
scenarios.version_flood_real_kept = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    local texts, names = floodTexts(2500, "R")
    for i = 1, 2500 do V.OnMessage(P, texts[i], "CHANNEL", names[i]) end
    MOCK.time = MOCK.time + 0.01
    msg(noteMsg(NOTES["0.25.0"]), "Lone")
    for i = 1, 50 do
        MOCK.time = MOCK.time + 0.01
        msg("N~0.98.0~2026-12-01~A" .. i, "After" .. i)
    end
    check(V.Queued("Lone") == 1, "the lone entry is still there")
end

-- R6-1: 1,250 senders x 2 notes and then a new sender's real note in one frame:
-- the queue is full; the new sender's first note takes the place of a second
-- note; what was dropped is marked lost (unknown, never green) and counted.
scenarios.version_lost_full_queue = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    wait(100)
    check(V.State() == "checked", "checked before")
    for i = 1, 1250 do
        V.OnMessage(P, "N~0.99.0~2026-12-01~G" .. i .. "x", "CHANNEL", "Full" .. i)
        V.OnMessage(P, "N~0.99.1~2026-12-01~G" .. i .. "y", "CHANNEL", "Full" .. i)
    end
    V.OnMessage(P, noteMsg(NOTES["0.25.0"]), "CHANNEL", "Updater")
    check(V.Queued("Updater") == 1, "the new sender's first note is kept")
    check(V.stats.lostNotes >= 1, "drops counted: " .. V.stats.lostNotes)
    check(V.State() ~= "checked", "not green")
    -- Last of 2,000 waiting, one check about every 2.25 s: about an hour and a half.
    waitLong(6500)
    check(V.Newer() and V.Newer().v == "0.25.0", "learned")
end

-- R6-1: a note whose check job died is marked lost: unknown, never green; the
-- mark ends once an ask after it was answered (covered) with nothing left waiting.
scenarios.version_lost_job_error = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    wait(100)
    local verify = ns.Signature.Verify
    ns.Signature.Verify = function() error("check failed") end
    msg(noteMsg(NOTES["0.25.0"]), "Updater")
    waitLong(400)
    ns.Signature.Verify = verify
    TALODDB.errorLog = {}   -- the error above is this test's own
    check(V.stats.lostNotes >= 1, "counted as lost: " .. V.stats.lostNotes)
    local state, why = V.State()
    check(state ~= "checked", "never green while a note is lost: " .. tostring(state))
    check(tostring(why):find("waiting for the next answer", 1, true), "says what happens: " .. tostring(why))
    -- It ends once our own (early) ask, 30 minutes after the loss, has been listened out.
    waitLong(2200)
    check(V.stats.earlyAsks == 1, "the early ask went: " .. tostring(V.stats.earlyAsks))
    check(V.State() == "checked", "our own ask listened out ends it: " .. tostring(V.State()))
    msg(noteMsg(NOTES["0.25.0"]), "Holder")
    wait(100)
    check(V.Newer() and V.Newer().v == "0.25.0", "the note learned")
end

-- A dropped note past a sender's share in the direct path is marked lost too.
scenarios.version_lost_share = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    wait(100)
    for i = 1, 3 do msg("N~0.9" .. i .. ".0~2026-12-01~SH" .. i, "Sharer") end
    -- The second replaces the first unchecked (A1), the third is past the share: two losses.
    check(V.stats.lostNotes == 2, "counted as lost: " .. V.stats.lostNotes)
    check(V.State() ~= "checked", "not green")
end

-- The verified-senders list is capped at 200.
scenarios.version_verified_cap = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    for i = 1, 250 do V.MarkVerified("Holder" .. i) end
    check(V.VerifiedCount() == 200, "at most 200: " .. V.VerifiedCount())
end

-- R6-3: an edited save with np as a string: no error; a number string reads as a number, junk as unknown.
scenarios.version_flag_string = function()
    local ns = boot("0.24.0", { db = { versionChannels = { ["Mockrealm|Alliance"] = { np = tostring(MOCK.now - 100) },
        ["Other|Horde"] = { np = "junk" } } } })
    wait(30)
    check(#(TALODDB.errorLog or {}) == 0, "no error")
    local _, why = ns.Version.State()
    check(tostring(why):find("before the /reload", 1, true), "a number string counts: " .. tostring(why))
end

-- R6-4: GetTime() stopped (the computer asleep) while the wall clock went on 2 h: not green.
scenarios.version_sleep_not_green = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0")
    wait(130)
    check(ns.Version.State() == "checked", "checked")
    MOCK.lockdown = true   -- no new ask
    MOCK.now = MOCK.now + 7200
    wait(2)
    check(ns.Version.State() ~= "checked", "the wall clock says the check is 2 h old: " .. tostring(ns.Version.State()))
    MOCK.lockdown = false
end

-- R6-8: after a /reload shortly after this character's ask, the text says when the next ask is.
scenarios.version_reload_text = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0")
    wait(40)
    ns = reload("0.24.0")
    wait(40)
    local _, why = ns.Version.State()
    check(not tostring(why):find("a few seconds after joining", 1, true), "no promise of an ask: " .. tostring(why))
end

-- B1: a waiting note dropped to make room is marked lost; the status is never
-- green until a note verifies.
scenarios.version_lost_queue_room = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(126)
    check(V.State() == "checked", "checked before")
    local texts, names = floodTexts(2019, "B")
    for i = 1, 2019 do V.OnMessage(P, texts[i], "CHANNEL", names[i]) end
    V.OnMessage(P, noteMsg(NOTES["0.25.0"]), "CHANNEL", "Real")
    local lost0 = V.stats.lostNotes
    MOCK.time = MOCK.time + 0.01
    for i = 1, 21 do msg("N~0.99.0~2026-12-01~NB" .. i, "Next" .. i) end
    check(V.stats.evicted >= 1 and V.stats.lostNotes > lost0, "an eviction counts as lost: " .. V.stats.lostNotes - lost0)
    -- 0.34.5: never green while notes still wait; green only once an own ask after
    -- the last loss has been listened out with nothing left waiting.
    local early = false
    for _ = 1, 30 do
        waitLong(300)
        if V.State() == "checked" and V.NoteQueueLength() > 0 then early = true end
    end
    check(not early, "never green while notes wait")
    check(V.State() == "checked" and V.stats.earlyAsks >= 1, "green after its own ask: " .. tostring(V.State()))
end

-- A2: the extra ask is under the hard cap too: forged newer versions named every
-- 10 s and a /reload every 2 minutes for an hour: at most 5 asks.
scenarios.version_extra_ask_capped = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.25.0")
    local total, k = 0, 0
    for _ = 1, 30 do
        for _ = 1, 12 do
            k = k + 1
            msg("Q~9." .. k .. ".0", "Troll")
            wait(10)
        end
        total = total + sent("Q")
        ns = reload("0.25.0")
    end
    check(total <= 5, "asks in an hour: " .. total)
end

-- A3: a hidden (secret) message on our prefix may be a note: unknown, never green.
scenarios.version_hidden_unknown = function()
    MOCK.EnableSecrets()
    local ns = boot("0.24.0")
    wait(126)
    check(ns.Version.State() == "checked", "checked before")
    MOCK.FireEvent("CHAT_MSG_ADDON", P, MOCK.Secret("N~0.25.0~x~y"), "CHANNEL", "Other")
    check(ns.Version.stats.hidden == 1, "counted")
    check(ns.Version.State() ~= "checked", "unknown: " .. tostring(ns.Version.State()))
end

-- A4: a verified sender's second note is never displaced, by either way of making room.
scenarios.version_verified_not_displaced = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    V.MarkVerified("Holly")
    for i = 1, 20 do V.OnMessage(P, "N~0.99.0~2026-12-01~D" .. i, "CHANNEL", "Direct" .. i) end
    V.OnMessage(P, "N~0.97.0~2026-12-01~H1", "CHANNEL", "Holly")
    V.OnMessage(P, "N~0.98.0~2026-12-01~H2", "CHANNEL", "Holly")
    local texts, names = floodTexts(2100, "W")
    for i = 1, 2100 do V.OnMessage(P, texts[i], "CHANNEL", names[i]) end
    check(V.NoteQueueLength() == 2000 and V.Queued("Holly") == 2, "full, Holly's two waiting")
    V.OnMessage(P, "N~0.99.0~2026-12-01~NEW", "CHANNEL", "Newcomer")   -- a first note: may take a second note's place
    check(V.Queued("Holly") == 2, "not the verified sender's second note")
    MOCK.time = MOCK.time + 0.01
    msg("N~0.99.0~2026-12-01~LATER", "Later")   -- the next frame: the oldest forged-looking entry makes room
    check(V.Queued("Holly") == 2, "still not hers")
end

-- A6: the Settings status line says yes / no / unknown for "newer than this copy".
scenarios.version_settings_newer_unknown = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    check(V.StatusLines()[3]:find("newer than this copy: unknown", 1, true), "before the check: " .. V.StatusLines()[3])
    wait(126)
    check(V.StatusLines()[3]:find("newer than this copy: none heard from anyone online", 1, true), "checked: " .. V.StatusLines()[3])
    msg(noteMsg(NOTES["0.25.0"]), "Holder")
    wait(4)
    check(V.StatusLines()[3]:find("newer than this copy: yes", 1, true), "newer: " .. V.StatusLines()[3])
end

-- B3: after a loss, another copy's ask (a forged one too) never ends the mark;
-- an extra ask nobody answers does not either.
scenarios.version_lost_forged_ask = function()
    local ns = boot("0.25.0")
    local V = ns.Version
    wait(126)
    for i = 1, 3 do msg("N~0.9" .. i .. ".0~2026-12-01~L" .. i, "Loser") end
    check(V.State() ~= "checked", "lost: unknown")
    waitLong(1300)
    msg("Q~9.9.9", "Troll")
    waitLong(200)
    check(V.State() ~= "checked", "a forged ask and an unanswered extra ask do not end it: " .. tostring(V.State()))
end

-- B5: ask times saved in the future (an edited save) are unknown, not recent asks.
scenarios.version_future_ask_log = function()
    local q, qa = {}, {}
    for i = 1, 5 do q[i] = MOCK.now + 30 * 86400 + i end
    local ns = boot("0.24.0", { db = { versionChannels = { ["Mockrealm|Alliance"] = { q = q },
        account = { q = q, ag = MOCK.now + 86400 } } } })
    wait(26)
    check(sent("Q") == 1, "the first ask goes at once: " .. sent("Q"))
end

-- A1: one character sends a forged higher note and the real note in the same
-- frame, on each ask and every 55 s: the real note is skipped behind its own
-- forged one, so the copy cannot check it: never green.
scenarios.version_a1_own_note_first = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    local k, green = 0, false
    local function burst()
        k = k + 1
        V.OnMessage(P, "N~9.9." .. k .. "~2026-12-01~EVIL" .. k, "CHANNEL", "Evil")
        V.OnMessage(P, noteMsg(NOTES["0.25.0"]), "CHANNEL", "Evil")
    end
    wait(24)
    burst()
    for _ = 1, 12 do
        for _ = 1, 11 do
            wait(5)
            if V.State() == "checked" and not V.Newer() then green = true end
        end
        burst()
    end
    check(not green, "never green while the real note could not be checked")
    check(V.stats.lostNotes >= 1, "marked: " .. V.stats.lostNotes)
end

-- A1: three forgeries first (the sender is then not heard again), then the real
-- note replayed by that sender after the ask: skipped, so never green.
scenarios.version_a1_standing_replay = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(21)   -- joined: checks run from here
    for i = 1, 3 do
        msg("N~9.9." .. i .. "~2026-12-01~ST" .. i, "Evil")
        wait(3)
    end
    wait(3)
    check(V.stats.invalid == 3, "three forgeries checked: " .. V.stats.invalid)
    msg(noteMsg(NOTES["0.25.0"]), "Evil")   -- after this copy's ask at 23 s
    local green = false
    for _ = 1, 30 do
        wait(5)
        if V.State() == "checked" and not V.Newer() then green = true end
    end
    check(not green, "never green after the skipped replay")
end

-- A1: a plain replay of the real note by a character with no record still teaches the copy.
scenarios.version_a1_plain_replay = function()
    local ns = boot("0.24.0")
    wait(26)
    msg(noteMsg(NOTES["0.25.0"]), "Replayer")
    wait(5)
    check(ns.Version.Newer() and ns.Version.Newer().v == "0.25.0", "learned")
end

-- F1: one bad copy of the newest version first (its sender now has a failed
-- check), then on each ask 100 junk messages and the real note from that sender
-- in one frame: the real note is past the frame's intake and dropped; it must
-- count as lost (never green), whoever sent it.
scenarios.version_failed_sender_flood = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(21)
    msg("N~0.25.0~2026-10-20~" .. NOTES["0.26.0"].s, "Evil")   -- the current version, a wrong signature
    wait(4)
    check(V.stats.invalid == 1, "the bad copy failed its check")
    local function burst()
        for i = 1, 100 do V.OnMessage(P, "Q~0.0." .. i, "CHANNEL", "Junk" .. i) end
        V.OnMessage(P, noteMsg(NOTES["0.25.0"]), "CHANNEL", "Evil")
    end
    burst()
    local green = false
    for _ = 1, 40 do
        wait(5)
        if V.State() == "checked" and not V.Newer() then green = true end
    end
    check(not green, "never green after the real note was dropped")
    check(V.stats.lostNotes >= 1, "counted: " .. V.stats.lostNotes)
end

-- F2: a hidden message holds the status unknown only until an ask of ours is
-- listened out with nothing waiting; the hidden count stays in the status.
scenarios.version_hidden_clears = function()
    MOCK.EnableSecrets()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(126)
    MOCK.FireEvent("CHAT_MSG_ADDON", P, MOCK.Secret("N~0.25.0~x~y"), "CHANNEL", "Other")
    check(V.State() ~= "checked", "unknown at first")
    waitLong(3700)   -- the next hourly ask, listened out
    check(V.State() == "checked", "cleared after an ask of ours was listened out: " .. tostring(V.State()))
    check(statusText(ns):find("1 hidden", 1, true), "the count stays in the status")
end

-- F2: a real lost note keeps the strict rule: an unanswered ask does not end it.
scenarios.version_lost_stays_strict = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(126)
    for i = 1, 3 do msg("N~0.9" .. i .. ".0~2026-12-01~K" .. i, "Keeper") end
    -- 0.34.5: the loss came within 5 minutes of our login ask (it may have been the
    -- answer to it), so only an own ask from 30 minutes later can end it.
    waitLong(1700)
    check(V.State() ~= "checked", "a lost note: still unknown before that ask: " .. tostring(V.State()))
    waitLong(2000)
    check(V.State() == "checked", "ended by our own ask 30 minutes on: " .. tostring(V.State()))
end

-- F2: the hidden-message rule never turns a real loss green: a hidden message and
-- a real drop in one session; after the hidden mark clears, still unknown.
scenarios.version_hidden_and_lost = function()
    MOCK.EnableSecrets()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(126)
    MOCK.FireEvent("CHAT_MSG_ADDON", P, MOCK.Secret("N~0.25.0~x~y"), "CHANNEL", "Other")
    for i = 1, 3 do msg("N~0.9" .. i .. ".0~2026-12-01~HL" .. i, "Dropper") end   -- a real loss (past the share)
    waitLong(1700)
    local state, why = V.State()
    check(state ~= "checked", "the real loss keeps it unknown: " .. tostring(state))
    check(tostring(why):find("could not be checked", 1, true), "for the lost note: " .. tostring(why))
    -- 0.34.5: the same own ask (30 minutes on, the loss followed our ask) ends both.
    waitLong(2000)
    check(V.State() == "checked", "both ended by our own ask: " .. tostring(V.State()))
end

-- R344-1: a hidden message, then a /reload: the soft mark comes back (only its
-- time is saved) and stays until an ask of ours is listened out; never green before.
scenarios.version_hidden_reload = function()
    MOCK.EnableSecrets()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0")
    wait(126)
    check(ns.Version.State() == "checked", "checked before")
    MOCK.FireEvent("CHAT_MSG_ADDON", P, MOCK.Secret("N~0.25.0~x~y"), "CHANNEL", "Other")
    ns = reload("0.24.0")
    check(not savedHas("0.25.0~x"), "nothing from the message saved")
    wait(30)
    check(ns.Version.State() ~= "checked", "after the reload: unknown: " .. tostring(ns.Version.State()))
    waitLong(3700)
    check(ns.Version.State() == "checked", "cleared once our next ask was listened out: " .. tostring(ns.Version.State()))
end

-- R344-2: a note dropped from the check queue to make room (its sender failed
-- before) is a loss: the replay through a full queue cannot turn it green.
scenarios.version_makeroom_lost = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(21)
    msg("N~0.25.0~2026-10-20~" .. NOTES["0.26.0"].s, "Evil")   -- a bad copy: Evil now has a failed check
    wait(4)
    MOCK.lockdown = true   -- no checks: the queue fills
    msg("N~0.99.0~2026-12-01~FILLER", "Filler")   -- taken for its check first (it waits for the end of combat)
    MOCK.Tick(0.25)
    msg(noteMsg(NOTES["0.25.0"]), "Evil")
    for f = 1, 20 do
        for i = 1, (f == 20 and 19 or 20) do msg("N~0.99.0~2026-12-01~M" .. f .. "x" .. i, "Many" .. f .. "x" .. i) end   -- 399: with Evil's, 400 waiting
        MOCK.Tick(0.25)
    end
    local lost0 = V.stats.lostNotes
    msg("N~0.99.0~2026-12-01~NEWCOMER", "Newcomer")
    check(V.stats.evicted >= 1 and V.stats.lostNotes > lost0, "the dropped note counts as lost")
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    -- 0.34.5: unknown until an own ask 30 minutes after the loss (it followed our
    -- login ask) has been listened out, then green.
    local green = false
    for _ = 1, 11 do
        waitLong(150)
        if V.State() == "checked" and not V.Newer() then green = true end
    end
    check(not green, "not green before our own ask")
    waitLong(1500)
    check(V.State() == "checked" and V.stats.earlyAsks == 1, "green after it: " .. tostring(V.State()))
end

-- R344-5: the per-second share drop marks the loss (one sender, the same note three times in a second).
scenarios.version_share_drop_marked = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(126)
    for _ = 1, 3 do msg(noteMsg(NOTES["0.25.0"]), "Thrice") end
    check(V.stats.lostNotes == 1, "the third, past the share, is the only loss: " .. V.stats.lostNotes)
end

-- R344-5: a drop into a full queue (no room to make) marks the loss.
scenarios.version_full_queue_drop_marked = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    for f = 1, 25 do
        for i = 1, 100 do V.OnMessage(P, "N~0.99.0~2026-12-01~Q" .. f .. "x" .. i, "CHANNEL", "Full" .. f .. "x" .. i) end
        MOCK.time = MOCK.time + 0.01   -- a new frame, no drain
    end
    check(V.NoteQueueLength() == 2000, "full: " .. V.NoteQueueLength())
    check(V.stats.lostNotes >= 1, "the notes dropped at the full queue are losses: " .. V.stats.lostNotes)
end

-- R344-4 / R344-5: a forged ask makes this copy send an extra ask; that round does
-- not clear the soft hidden mark (only our own ask does).
scenarios.version_hidden_not_by_foreign_ask = function()
    MOCK.EnableSecrets()
    local ns = boot("0.25.0")
    wait(126)
    MOCK.FireEvent("CHAT_MSG_ADDON", P, MOCK.Secret("N~0.26.0~x~y"), "CHANNEL", "Other")
    wait(60)
    msg("Q~9.9.9", "Troll")
    waitLong(300)
    check(ns.Version.stats.extraAsks == 1, "the extra ask went out")
    check(ns.Version.State() ~= "checked", "still unknown after the extra ask's round: " .. tostring(ns.Version.State()))
end

---------------------------------------------------------------------------
-- 0.34.5 (c): the lost and hidden marks end only with an own ask listened out;
-- one early ask 5-10 minutes after a loss.
---------------------------------------------------------------------------
-- A loss: one sender's note three times in a second (the third is past its share).
local function loseOne(name)
    for _ = 1, 3 do msg("N~0.99.0~2026-12-01~AAAA", name or "Sharer") end
end

-- Steps 1 s at a time until the ask count grows (or `limit` s pass); returns the seconds waited.
local function untilAsk(V, limit)
    local start, n = MOCK.time, V.stats.qOut
    while V.stats.qOut == n and MOCK.time - start < limit do MOCK.Tick(1) end
    return MOCK.time - start, V.stats.qOut > n
end

-- A loss well after our last ask: the early ask goes 30 minutes later (a holder that
-- answered us, or one at its hourly cap, may be silent until then); the mark ends
-- once that ask is listened out with nothing dropped and nothing waiting.
scenarios.version_early_ask_after_loss = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    waitLong(400)   -- the login ask was ~400 s ago
    check(V.State() == "checked", "checked before")
    loseOne()
    check(V.stats.lostNotes == 1, "one loss: " .. V.stats.lostNotes)
    check(V.State() ~= "checked", "unknown after the loss")
    local took, asked = untilAsk(V, 2000)
    check(asked and took >= 1799 and took <= 1801, string.format("one early ask %.0f s after the loss", took))
    check(V.stats.earlyAsks == 1, "counted as early: " .. tostring(V.stats.earlyAsks))
    wait(60)
    check(V.State() ~= "checked", "still unknown while its answers may come")
    wait(40)
    check(V.State() == "checked", "green once our own ask was listened out: " .. tostring(select(2, V.State())))
    waitLong(1200)
    check(V.stats.earlyAsks == 1 and V.stats.qOut == 2, "one early ask only: " .. V.stats.qOut)
end

-- A loss right after our own ask may have been a holder's answer to it; that holder
-- answers us again only after 30 minutes. The early ask waits for that, and only an
-- ask from then on can end the mark.
scenarios.version_early_ask_guarded = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    wait(100)   -- the login ask was ~100 s ago
    check(V.State() == "checked", "checked before")
    loseOne()
    local took, asked = untilAsk(V, 2000)
    check(asked and took >= 1799 and took <= 1801, string.format("the early ask 30 min after the loss: %.0f s", took))
    check(V.State() ~= "checked", "unknown until then")
    wait(100)
    check(V.State() == "checked", "then green: " .. tostring(select(2, V.State())))
end

-- Never someone else's ask: a plain ask from another copy, and a forged ask naming a
-- higher version (which makes this copy send an extra ask), do not end the mark.
scenarios.version_lost_not_by_foreign_ask = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    waitLong(400)
    loseOne()
    msg("Q~0.24.0", "Other")
    msg("Q~9.9.9", "Troll")
    waitLong(240)
    check(V.stats.extraAsks == 1, "the extra ask went out: " .. V.stats.extraAsks)
    check((V.stats.earlyAsks or 0) == 0, "no early ask yet")
    check(V.State() ~= "checked", "a foreign or forged ask does not end it: " .. tostring(V.State()))
    -- The early ask (30 minutes after the loss) ends the mark.
    waitLong(1700)
    check(V.stats.earlyAsks == 1, "the early ask went: " .. tostring(V.stats.earlyAsks))
    wait(100)
    check(V.State() == "checked", "our own ask ended it: " .. tostring(V.State()))
end

-- A verified note heard after a loss (an answer to someone else's ask) does not end
-- the mark by itself: the missed note may have been a newer one.
scenarios.version_lost_not_by_verified_note = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    waitLong(400)
    loseOne()
    msg(noteMsg(NOTES["0.25.0"]), "Holder")
    wait(10)
    check(V.Newer() and V.Newer().v == "0.25.0", "learned")
    check(V.State() ~= "checked", "the loss still stands: " .. tostring(V.State()))
end

-- Under a flood that drops a note after every ask, the status stays unknown, and the
-- caps hold: at most 5 asks in any hour on the realm, never two within 60 s.
scenarios.version_lost_attack_unknown = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    wait(100)
    local seen, times, green = V.stats.qOut, {}, 0
    local start = MOCK.time
    loseOne("Flood0")
    local k = 0
    while MOCK.time - start < 3 * 3600 do
        MOCK.Tick(1)
        if V.stats.qOut > seen then
            seen = V.stats.qOut
            times[#times + 1] = MOCK.time
            wait(20)   -- the attacker drops a note inside every ask's listening time
            k = k + 1
            loseOne("Flood" .. k)
        end
        if V.State() == "checked" then green = green + 1 end
    end
    check(green == 0, "never green under the attack: " .. green .. " s green")
    check(#times >= 3, "it kept asking: " .. #times)
    for i = 2, #times do
        check(times[i] - times[i - 1] >= 60, "asks 60 s apart")
    end
    for i = 1, #times do
        local n = 0
        for j = i, #times do if times[j] - times[i] < 3600 then n = n + 1 end end
        check(n <= 5, "at most 5 asks in an hour: " .. n)
    end
end

-- The early ask goes through the hard cap: held while the account cap is full, then sent.
scenarios.version_early_ask_capped = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    waitLong(400)
    loseOne()
    -- Four more asks on this realm in the next minutes: the realm cap (5) full for an hour.
    for _ = 1, 5 do
        MOCK.Tick(61)
        V.SendAsk(GetTime(), true)   -- not our own ask (an extra ask: it does not end the mark)
    end
    local before = V.stats.qOut
    waitLong(1200)
    check(V.stats.qOut == before and (V.stats.earlyAsks or 0) == 0, "held by the cap: " .. V.stats.qOut - before)
    check(tostring(V.stats.askBlockedWhy):find("ask cap", 1, true), "the cap said why: " .. tostring(V.stats.askBlockedWhy))
    waitLong(2400)
    check(V.stats.earlyAsks == 1, "sent once the cap allows: " .. tostring(V.stats.earlyAsks))
end

---------------------------------------------------------------------------
-- 0.34.5 (b): the holder answers each asker at most once in 30 minutes, at most
-- 5 notes an hour, 60 s apart (no flat 30-minute silence after answering anyone).
---------------------------------------------------------------------------
local function holder()
    local news = NOTES["0.25.0"]
    local ns = boot("0.25.0", { note = news })
    wait(26)
    MOCK.addonMessages = {}
    return ns, news
end

scenarios.version_holder_two_askers = function()
    holder()
    msg("Q~0.24.0", "Behind1")
    wait(40)
    check(sent("N") == 1, "the first asker answered: " .. sent("N"))
    waitLong(300)
    msg("Q~0.24.0", "Behind2")
    wait(40)
    check(sent("N") == 2, "a second asker 5 minutes later answered too: " .. sent("N"))
end

scenarios.version_holder_same_asker = function()
    local ns = holder()
    msg("Q~0.24.0", "Behind1")
    wait(40)
    check(sent("N") == 1, "answered once")
    for _ = 1, 3 do
        waitLong(500)
        msg("Q~0.24.0", "Behind1")
        wait(40)
    end
    check(sent("N") == 1, "the same asker within 30 minutes: no second answer: " .. sent("N"))
    check(ns.Version.stats.askerQuiet == 3, "counted: " .. tostring(ns.Version.stats.askerQuiet))
    waitLong(300)   -- past 30 minutes since the answer
    msg("Q~0.24.0", "Behind1")
    wait(40)
    check(sent("N") == 2, "after 30 minutes it is answered again: " .. sent("N"))
end

scenarios.version_holder_hourly_cap = function()
    holder()
    for i = 1, 8 do
        msg("Q~0.24.0", "Asker" .. i)
        wait(40)
        waitLong(80)
    end
    check(sent("N") == 5, "at most 5 notes an hour: " .. sent("N"))
    -- An hour after the first note: room again.
    waitLong(3600 - 8 * 120 + 30)
    msg("Q~0.24.0", "Late")
    wait(40)
    check(sent("N") == 6, "a slot freed after the hour: " .. sent("N"))
end

scenarios.version_holder_note_gap = function()
    holder()
    local stamps, count = {}, 0
    for i = 1, 90 do
        msg("Q~0.24.0", "Dense" .. i)
        for _ = 1, 20 do
            MOCK.Tick(0.5)
            if sent("N") > count then count = sent("N") stamps[#stamps + 1] = MOCK.time end
        end
    end
    check(#stamps == 5, "5 notes in 15 minutes of asks every 10 s: " .. #stamps)
    for i = 2, #stamps do
        check(stamps[i] - stamps[i - 1] >= 60, string.format("60 s between notes: %.1f", stamps[i] - stamps[i - 1]))
    end
end

-- Hearing an exact copy of its note after the ask still keeps the holder quiet.
scenarios.version_holder_suppressed_still = function()
    local _, news = holder()
    msg("Q~0.24.0", "Behind1")
    wait(1)
    msg(noteMsg(news), "Faster")
    wait(40)
    check(sent("N") == 0, "quiet after hearing its note: " .. sent("N"))
end

-- The note cap survives a /reload; the per-asker memory is not saved (no names kept).
scenarios.version_holder_cap_reload = function()
    MOCK.FollowClock(0.3)
    holder()
    for i = 1, 5 do
        msg("Q~0.24.0", "Asker" .. i)
        wait(40)
        waitLong(80)
    end
    check(sent("N") == 5, "five notes: " .. sent("N"))
    check(not savedHas("Asker"), "no asker name saved")
    reload("0.25.0", { note = NOTES["0.25.0"] })
    wait(30)
    MOCK.addonMessages = {}
    msg("Q~0.24.0", "Fresh")
    wait(40)
    check(sent("N") == 0, "the hour's 5 notes are remembered across the /reload: " .. sent("N"))
end

---------------------------------------------------------------------------
-- 0.34.5: one spelling of a signature (decision 23: normalize, never reject).
---------------------------------------------------------------------------
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
-- The four spellings of a signature ending "x=" (2 unused bits).
local function spellings(s)
    local v = B64:find(s:sub(-2, -2), 1, true) - 1
    local base = v - v % 4
    local out = {}
    for k = 0, 3 do out[#out + 1] = s:sub(1, -3) .. B64:sub(base + k + 1, base + k + 1) .. "=" end
    return out
end

local function encode(bytes)
    local out = {}
    for i = 1, #bytes, 3 do
        local b1, b2, b3 = bytes[i], bytes[i + 1], bytes[i + 2]
        local n = b1 * 65536 + (b2 or 0) * 256 + (b3 or 0)
        local c = { math.floor(n / 262144) % 64, math.floor(n / 4096) % 64, math.floor(n / 64) % 64, n % 64 }
        out[#out + 1] = B64:sub(c[1] + 1, c[1] + 1) .. B64:sub(c[2] + 1, c[2] + 1)
            .. (b2 and B64:sub(c[3] + 1, c[3] + 1) or "=") .. (b3 and B64:sub(c[4] + 1, c[4] + 1) or "=")
    end
    return table.concat(out)
end

scenarios.version_signature_canonical = function()
    local ns = boot()
    local Sig = ns.Signature
    check(type(Sig.Canonical) == "function", "Signature.Canonical exists")
    if type(Sig.Canonical) ~= "function" then return end
    for v, n in pairs(NOTES) do
        local text = "TALOD|" .. v .. "|" .. n.d
        local forms, count = {}, 0
        for _, s in ipairs(spellings(n.s)) do
            local ok, canon = Sig.Verify(text, s, KEY), Sig.Canonical(s)
            check(ok == true, v .. ": every spelling checks out (" .. s:sub(-3) .. ")")
            check(canon == n.s and Sig.Canonical(s) == n.s, v .. ": one stored form")
            if not forms[canon or "?"] then forms[canon or "?"], count = true, count + 1 end
        end
        check(count == 1, v .. ": four spellings, one form")
        -- A different signature (a bit that counts) still fails, in every spelling.
        local mid = math.floor(#n.s / 2)
        local c = n.s:sub(mid, mid)
        local other = n.s:sub(1, mid - 1) .. (c == "A" and "B" or "A") .. n.s:sub(mid + 1)
        for _, s in ipairs(spellings(other)) do
            check(not Sig.Verify(text, s, KEY), v .. ": a different signature is rejected")
        end
    end
    -- Canonical is decode-then-encode for any base64 text, every padding shape.
    for len = 1, 40 do
        local bytes = {}
        for i = 1, len do bytes[i] = (i * 37 + len * 11) % 256 end
        local canon = encode(bytes)
        local spelled = canon
        if canon:sub(-2) == "==" then
            local v = B64:find(canon:sub(-3, -3), 1, true) - 1
            spelled = canon:sub(1, -4) .. B64:sub(v + (len % 16) + 1, v + (len % 16) + 1) .. "=="
        elseif canon:sub(-1) == "=" then
            local v = B64:find(canon:sub(-2, -2), 1, true) - 1
            spelled = canon:sub(1, -3) .. B64:sub(v + (len % 4) + 1, v + (len % 4) + 1) .. "="
        end
        check(encode(Sig.Base64(spelled)) == canon and Sig.Canonical(spelled) == canon, "decode-encode " .. len)
    end
    check(Sig.Canonical("abc") == nil and Sig.Canonical("ab=c") == nil and Sig.Canonical(nil) == nil, "not base64: nil")
end

-- A copy behind learns a note in any spelling and keeps and passes on the one form.
scenarios.version_canonical_learn = function()
    local n = NOTES["0.25.0"]
    for i, s in ipairs(spellings(n.s)) do
        local ns = boot("0.24.0", { db = {} })
        local V = ns.Version
        wait(26)
        msg("N~" .. n.v .. "~" .. n.d .. "~" .. s, "Updater" .. i)
        wait(10)
        check(V.Newer() and V.Newer().v == "0.25.0", "learned spelling " .. i)
        check(V.Best() and V.Best().s == n.s and TALODDB.versionNews.s == n.s, "kept in the one form, spelling " .. i)
        -- As a holder now it passes the one form on.
        MOCK.addonMessages = {}
        msg("Q~0.24.0", "Behind" .. i)
        wait(100)   -- the channel minute after the note it heard, then the wait
        check(lastSent("N") == noteMsg(n), "answers with the one form: " .. tostring(lastSent("N")))
    end
end

-- The exact-copy shortcut catches every spelling: a holder that hears its note in
-- another spelling after an ask stays quiet, and nothing is checked again.
scenarios.version_canonical_exact_copy = function()
    local ns, news = holder()
    local V = ns.Version
    for i, s in ipairs(spellings(news.s)) do
        MOCK.addonMessages = {}
        local valid, nIn = V.stats.valid, V.stats.nIn
        msg("Q~0.24.0", "Behind" .. i)
        wait(1)
        msg("N~" .. news.v .. "~" .. news.d .. "~" .. s, "Faster" .. i)
        wait(40)
        check(V.stats.nIn == nIn + 1, "heard")
        check(sent("N") == 0, "quiet after hearing spelling " .. i .. ": " .. sent("N"))
        check(V.stats.valid == valid, "nothing checked again")
        waitLong(120)
    end
    -- A note of the same version with another signature does not silence it.
    MOCK.addonMessages = {}
    msg("Q~0.24.0", "Behind9")
    wait(1)
    msg(noteMsg(news, NOTES["0.26.0"].s), "Troll")
    wait(40)
    check(sent("N") == 1, "a different signature does not count as heard: " .. sent("N"))
end

-- 0.34.5 gate ---------------------------------------------------------------

-- Never green from `from` to `to` seconds of game time (sampled every 10 s).
local function neverGreen(V, seconds)
    for _ = 1, math.ceil(seconds / 10) do
        waitLong(10)
        if V.State() == "checked" and not V.Newer() then return false end
    end
    return true
end

-- N-R2: a loss 400 s after our ask (outside the old 5-minute window). A holder
-- that answered us, or one at its hourly cap, stays silent for up to 30 minutes,
-- so no ask of ours before then can end the mark: unknown all that time; the own
-- ask 30 minutes after the loss, listened out, ends it.
scenarios.version_nr2_unknown_until_30min = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(23)
    wait(400)
    for _ = 1, 3 do msg("N~0.9" .. "1.0~2026-12-01~NR2", "Dropper") end   -- the third is past the share: lost
    check(V.stats.lostNotes >= 1, "lost")
    check(neverGreen(V, 1780), "never green in the 30 minutes after the loss")
    waitLong(400)
    check(V.State() == "checked", "green after the own ask 30 minutes on was listened out: " .. tostring(V.State()))
end

-- N-R2: the same for a hidden message.
scenarios.version_nr2_hidden_30min = function()
    MOCK.EnableSecrets()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(23)
    wait(301)
    MOCK.FireEvent("CHAT_MSG_ADDON", P, MOCK.Secret("N~0.25.0~x~y"), "CHANNEL", "Other")
    check(neverGreen(V, 1780), "never green in the 30 minutes after the hidden message")
end

-- N-R1: a holder that has sent its 5 notes still answers a new asker once its
-- last note is 30 minutes old (it does not drop the answer).
scenarios.version_nr1_capped_holder_answers = function()
    local news = NOTES["0.25.0"]
    boot("0.25.0", { note = news })
    wait(26)
    MOCK.addonMessages = {}
    for i = 1, 5 do
        msg("Q~0.24.0", "Early" .. i)
        waitLong(130, 1)
    end
    check(sent("N") == 5, "five notes: " .. sent("N"))
    waitLong(1810)   -- the last note is now over 30 minutes old, the first under an hour
    msg("Q~0.24.0", "Late")
    waitLong(120, 1)
    check(sent("N") == 6, "the late asker is answered: " .. sent("N"))
end

-- At most 6 notes in any hour per holder, whatever the askers do (9 names asking every 10 s, 3 hours).
scenarios.version_notes_per_hour_bound = function()
    local news = NOTES["0.25.0"]
    boot("0.25.0", { note = news })
    wait(26)
    MOCK.addonMessages = {}
    local times, n = {}, 0
    for k = 1, 1080 do
        msg("Q~0.0.1", "Hostile" .. (k % 9))
        for _ = 1, 5 do
            MOCK.Tick(2)
            if sent("N") > n then times[#times + 1], n = GetTime(), sent("N") end
        end
    end
    local worst = 0
    for i = 1, #times do
        local c = 0
        for j = i, #times do if times[j] - times[i] < 3600 then c = c + 1 end end
        worst = math.max(worst, c)
    end
    print(string.format("notes in 3 h: %d, worst rolling hour: %d", #times, worst))
    check(worst <= 6, "at most 6 in any hour: " .. worst)
end

-- No ask loop: a loss every 10 minutes for 6 hours (moving wall clock) gives the hourly asks, not more.
scenarios.version_no_ask_loop = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    local k = 0
    for _ = 1, 36 do
        waitLong(600)
        k = k + 1
        for _ = 1, 3 do msg("N~0.9" .. k .. ".0~2026-12-01~LP" .. k, "Looper" .. k) end
    end
    print("asks in 6 h with a loss every 10 min: " .. sent("Q"))
    check(sent("Q") <= 7, "the hourly asks only: " .. sent("Q"))
    check(V.State() ~= "checked", "and never green with a loss always fresh")
end

-- G345N-1: a note that does not come over the channel (a whisper) is ignored:
-- it neither teaches nor silences a holder's answer.
scenarios.version_whisper_ignored = function()
    local news = NOTES["0.25.0"]
    local ns = boot("0.25.0", { note = news })
    wait(26)
    MOCK.addonMessages = {}
    msg("Q~0.24.0", "Behind")
    MOCK.FireEvent("CHAT_MSG_ADDON", P, noteMsg(news), "WHISPER", "Evil")
    wait(40)
    check(sent("N") == 1, "the whispered copy did not silence the answer: " .. sent("N"))
    local ns2 = ns
    check(ns2.Version.stats.nIn == 0, "not read at all: " .. ns2.Version.stats.nIn)
end

scenarios.version_whisper_not_learned = function()
    local ns = boot("0.24.0")
    wait(26)
    MOCK.FireEvent("CHAT_MSG_ADDON", P, noteMsg(NOTES["0.25.0"]), "WHISPER", "Holder")
    MOCK.FireEvent("CHAT_MSG_ADDON", P, noteMsg(NOTES["0.25.0"]), "GUILD", "Holder")
    wait(10)
    check(ns.Version.Newer() == nil, "a note outside the channel is not learned")
    -- Past the frame's intake budget too (the flood path).
    for i = 1, 120 do ns.Version.OnMessage(P, "Q~0.0." .. i, "CHANNEL", "Asker" .. i) end
    ns.Version.OnMessage(P, noteMsg(NOTES["0.25.0"]), "WHISPER", "Holder")
    check(ns.Version.Queued("Holder") == 0, "a whisper past the intake budget is not queued either")
end

-- The 30-minute rule across a /reload (GetTime goes on) and a restart (GetTime from zero, the wall clock on).
scenarios.version_nr2_reload = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0")
    wait(450)   -- the loss comes over 5 minutes after the ask
    for _ = 1, 3 do msg("N~0.91.0~2026-12-01~RL", "Dropper") end
    wait(60)
    ns = reload("0.24.0")
    check(neverGreen(ns.Version, 1700), "never green in the 30 minutes after the loss, across the reload")
end

scenarios.version_nr2_restart = function()
    MOCK.FollowClock(0.3)
    local ns = boot("0.24.0")
    wait(450)   -- the loss comes over 5 minutes after the ask
    for _ = 1, 3 do msg("N~0.91.0~2026-12-01~RS", "Dropper") end
    wait(60)
    local back = MOCK.time - 100
    MOCK.time = 100.3
    MOCK.now = MOCK.now + back + 120   -- GetTime() from zero again; the wall clock goes on (2 minutes off)
    ns = reload("0.24.0")
    check(neverGreen(ns.Version, 1600), "never green in the 30 minutes after the loss, across a restart")
end

-- Flood: 2,500 new names in one frame (losses): never green in the 30 minutes after.
scenarios.version_nr2_flood = function()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(450)   -- the flood comes over 5 minutes after the ask
    local texts, names = floodTexts(2500, "NF")
    for i = 1, 2500 do V.OnMessage(P, texts[i], "CHANNEL", names[i]) end
    check(V.stats.lostNotes >= 1, "losses")
    check(neverGreen(V, 1780), "never green in the 30 minutes after the flood")
end

-- G345RN-6: a holder's answer whose distribution cannot be read (a secret value) may
-- have been a note on the channel: the hidden mark, never "not ours". Unknown for
-- the 30 minutes after it; a later readable answer still teaches.
scenarios.version_hidden_dist_answer = function()
    MOCK.EnableSecrets()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    MOCK.FireEvent("CHAT_MSG_ADDON", P, noteMsg(NOTES["0.25.0"]), MOCK.Secret("CHANNEL"), "Holder")
    check(V.stats.hidden == 1, "counted as hidden: " .. V.stats.hidden)
    check(neverGreen(V, 1700), "never green while the answer could not be read")
    msg(noteMsg(NOTES["0.25.0"]), "Holder")
    wait(5)
    check(V.Newer() and V.Newer().v == "0.25.0", "a readable answer teaches")
end

-- The same past the frame's intake budget (the flood path).
scenarios.version_hidden_dist_flood = function()
    MOCK.EnableSecrets()
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(126)
    check(V.State() == "checked", "checked before")
    for i = 1, 120 do V.OnMessage(P, "Q~0.0." .. i, "CHANNEL", "Asker" .. i) end
    V.OnMessage(P, noteMsg(NOTES["0.25.0"]), MOCK.Secret("CHANNEL"), "Holder")
    check(V.stats.hidden == 1, "counted as hidden: " .. V.stats.hidden)
    check(V.State() ~= "checked", "unknown: " .. tostring(V.State()))
end

-- The flood path's work, counted in Lua VM instructions (deterministic, unlike the
-- frame clock): 5,000 note messages in one frame, on the channel and as whispers,
-- at most what 0.34.5's base needed (a908121: 582,782 for both). The channel check
-- and the hidden-distribution mark must not make a flood dearer.
local function floodInstructions(dist)
    local ns = boot("0.24.0")
    local V = ns.Version
    wait(26)
    local texts, names = floodTexts(5000, "I")
    local count = 0
    debug.sethook(function() count = count + 1 end, "", 1)
    for i = 1, 5000 do V.OnMessage(P, texts[i], dist, names[i]) end
    debug.sethook()
    return count
end

scenarios.version_flood_instructions_channel = function()
    local n = floodInstructions("CHANNEL")
    print("5000-note channel flood: " .. n .. " VM instructions")
    check(n <= 585000, "channel flood within a908121's work: " .. n)
end

scenarios.version_flood_instructions_whisper = function()
    local n = floodInstructions("WHISPER")
    print("5000-message whisper flood: " .. n .. " VM instructions")
    check(n <= 450000, "whisper flood dropped cheaply: " .. n)
end

-- == is not safe on a secret (type() is): the message handlers compare an argument
-- only after it passed the readable check. Lua 5.1 never calls __eq for a table
-- against nil, so the mock's secrets cannot raise on it; the source is checked.
scenarios.version_no_raw_compare_on_secret = function()
    local f = assert(io.open(ADDON_DIR .. "/Version.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local function body(head)
        local a = src:find(head, 1, true)
        check(a ~= nil, "found " .. head)
        if not a then return "" end
        local b = src:find("\nend\n", a, true)
        return src:sub(a, b)
    end
    local function firstCompare(code, name)
        local first
        for _, pat in ipairs({ "[^%w_]" .. name .. "%s*[~=]=", "[~=]=%s*" .. name .. "[^%w_]" }) do
            local at = code:find(pat)
            if at and (not first or at < first) then first = at end
        end
        return first
    end
    for _, head in ipairs({ "local function Overflow(", "function Version.OnMessage(" }) do
        local code = body(head):gsub("%-%-[^\n]*", "")   -- code only: comments may say anything
        for _, name in ipairs({ "dist", "text", "sender" }) do
            local cmp = firstCompare(code, name)
            local readable = code:find("IsReadable(" .. name .. ")", 1, true)
            check(cmp == nil or (readable ~= nil and readable < cmp),
                head .. " compares " .. name .. " before it is known readable")
        end
        check(not code:find("[^%w_]prefix%s*[~=]="), head .. " compares the prefix raw")
    end
end
