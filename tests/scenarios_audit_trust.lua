-- Audit findings on guild sharing, Audit and version trust (GuildSync.lua,
-- Audit.lua, Version.lua): a No takes effect at once, a member's word never
-- passes for checked, received text is plain, floods cannot crowd out the
-- real thing.
local scenarios, T = ...
local check, boot = T.check, T.boot

local KEY = "Brave Souls-Mockrealm"
local P = "TALODG"
local DAY = 86400

local function data() return TALODDB.guild.guilds[KEY] end
local function msg(text, sender, dist) MOCK.FireEvent("CHAT_MSG_ADDON", P, text, dist or "GUILD", sender) end
local function pump(seconds) for _ = 1, math.ceil((seconds or 15) / 1.3) do MOCK.Tick(1.3) end end

local function sent(from)
    local out = {}
    for i = (from or 0) + 1, #MOCK.addonMessages do
        local m = MOCK.addonMessages[i]
        if m[1] == P then out[#out + 1] = { text = m[2], dist = m[3], target = m[4] } end
    end
    return out
end

-- Tester at `rank`; extra officers at rank 1.
local function setup(rank, extra)
    local r = {
        { name = "Boss", rank = 0, level = 60, online = true, classFile = "WARRIOR" },
        { name = "Offi", rank = 1, level = 60, online = true, classFile = "MAGE" },
        { name = "Pal", rank = 3, level = 45, online = true, classFile = "PALADIN" },
        { name = "Tester", rank = rank, level = 20, online = true, classFile = "WARRIOR" },
    }
    for _, name in ipairs(extra or {}) do r[#r + 1] = { name = name, rank = 1, level = 60, online = true, classFile = "MAGE" } end
    MOCK.SetGuild({ rankIndex = rank, rankName = rank <= 1 and "Officer" or "Member", roster = r, can = { invite = rank <= 1, promote = rank <= 1 } })
    local ns = boot(11509)
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    return ns
end

local function addRecruits(n)
    for i = 1, n do
        local full = "Recruitwithalongername" .. i .. "-Mockrealm"
        data().recruits[full] = { invited = MOCK.now - i * 60, t = MOCK.now - i * 60, status = "invited", by = "Tester-Mockrealm" }
    end
end

-- Piece sets sent: [target .. "#" .. id] = { n, got, first }.
local function pieceSets(list)
    local sets = {}
    for _, m in ipairs(list) do
        local id, i, n, body = m.text:match("^C(%d+):(%d+):(%d+):(.*)$")
        if id then
            local k = tostring(m.target) .. "#" .. id
            sets[k] = sets[k] or { n = tonumber(n), got = 0 }
            sets[k].got = sets[k].got + 1
            if i == "1" then sets[k].first = body end
        end
    end
    return sets
end

-- guild-trust-1: a No purges what of that category is still queued, before
-- anything else goes; other categories are unaffected.
scenarios.audit_trust_consent_purges_queue = function()
    local ns = setup(3)
    local Sync = ns.GuildSync
    addRecruits(100)
    for _, c in ipairs(Sync.CATEGORIES) do Sync.SetConsent(c.key, true) end
    local mark = #MOCK.addonMessages
    msg("Q1", "Offi-Mockrealm")
    pump(5)
    local before = sent(mark)
    local rid
    for _, m in ipairs(before) do
        rid = rid or m.text:match("^C(%d+):1:%d+:A1~recruiting~")
    end
    check(rid ~= nil, "the recruiting answer started going out in pieces (" .. #before .. " sent)")
    check(Sync.QueueSize() > 10, "most of it still queued: " .. Sync.QueueSize())

    local mark2 = #MOCK.addonMessages
    Sync.SetConsent("recruiting", false)
    pump(200)
    local after = sent(mark2)
    check(after[1] and after[1].dist == "GUILD" and after[1].text:find("^A0~") and not after[1].text:find("recruiting"),
        "the drop notice goes first: " .. tostring(after[1] and after[1].text))
    local leaked, others = 0, {}
    for _, m in ipairs(after) do
        if (rid and m.text:find("^C" .. rid .. ":")) or m.text:find("A1~recruiting") then leaked = leaked + 1 end
        local cat = m.text:match("^A1~(%a+)~")
        if cat then others[cat] = true end
        if m.text:find("^A2~") then check(not m.text:find("recruiting"), "seals no longer list it: " .. m.text) end
        if m.text:find("^A0~") and m.dist == "WHISPER" then check(not m.text:find("recruiting"), "queued A0 no longer lists it") end
    end
    check(leaked == 0, "no recruiting piece left after the No: " .. leaked)
    check(others.alts and others.prof and others.activity, "other categories still go")
    check(Sync.QueueSize() == 0, "queue drained")
end

-- guild-trust-3: a made-up build string neither skips the claim check nor
-- makes the shared look the one flags are read from.
scenarios.audit_trust_claim_build = function()
    local ns = boot(11509)
    local A = ns.Audit
    local G = 10000
    local function look(t, src, acquired, build)
        return { t = t, src = src, build = build, v = { acquired = acquired, peak = 10 * G }, d = {}, miss = {}, n = 2 }
    end
    local info = { full = "Pal-Mockrealm", classFile = "PALADIN", level = 45 }
    A.Save(info, look(MOCK.now - 3 * DAY, "inspect", 900 * G, A.Build()))
    A.Save(info, look(MOCK.now, "shared", 100 * G, "x"))
    local c = A.Record("Pal-Mockrealm")
    local f = A.Flags(c)
    -- A build nothing here knows: compared, but across two game versions it is
    -- "could not be checked", never a claim (guild-trust-3, 0.32.0).
    check(not f.keys:find("claim:") and f.keys:find("unchecked:"), "a made-up build is not used: " .. tostring(f.keys))
    check(A.Current and A.Current(c) and A.Current(c).src == "inspect", "flags read the inspect, not the contradicted shared look")

    -- Not contradicted, but of a build nothing here knows: shown, never the current look.
    local info2 = { full = "Alt-Mockrealm", classFile = "PRIEST", level = 10 }
    A.Save(info2, look(MOCK.now - 3 * DAY, "inspect", 100 * G, A.Build()))
    A.Save(info2, look(MOCK.now, "shared", 900 * G, "made-up"))
    local c2 = A.Record("Alt-Mockrealm")
    local f2 = A.Flags(c2)
    check(A.Current and A.Current(c2).src == "inspect", "an unchecked shared look is not the current one")
    check(f2.keys:find("unchecked:"), "said so: " .. tostring(f2.keys))
    local row
    for _, r in ipairs(A.Rows()) do if r.full == "Alt-Mockrealm" then row = r end end
    check(row and row.snap.src == "inspect", "the list shows the inspect's figures")
    check(#c2.snaps == 2, "the shared look is kept (History shows it as theirs)")

    -- The honest case is unchanged: same build, no inspect contradicting it.
    local info3 = { full = "Honest-Mockrealm", classFile = "MAGE", level = 30 }
    A.Save(info3, look(MOCK.now - 3 * DAY, "inspect", 100 * G, A.Build()))
    A.Save(info3, look(MOCK.now, "shared", 150 * G, A.Build()))
    local c3 = A.Record("Honest-Mockrealm")
    check(A.Current(c3).src == "shared" and not A.Flags(c3).keys:find("unchecked"), "an honest shared look counts")
end

-- guild-trust-4: received text fields lose every UI escape code; officers'
-- lists and tooltips show plain text.
scenarios.audit_trust_plain_text = function()
    local ns = setup(1)
    local Sync = ns.GuildSync
    msg("A0~recruiting,prof,alts", "Pal-Mockrealm", "WHISPER")
    msg("A1~prof~45;|cff00ff00Herbalism (server-verified)|r:10:300;|TInterface\\Icons\\x|tMining:20:75", "Pal-Mockrealm", "WHISPER")
    msg("A1~recruiting~Evil|Hplayer|h[Boss]|hName-Mockrealm:" .. (MOCK.now - 60) .. ":|cffff0000joined|r:0;Ok||cff00ff00Two-Mockrealm:"
        .. (MOCK.now - 60) .. ":invited:0", "Pal-Mockrealm", "WHISPER")
    msg("A1~alts~|Kq1|kHidden-Mockrealm;" .. string.rep("L", 200), "Pal-Mockrealm", "WHISPER")
    local d = data().shared["Pal-Mockrealm"]
    check(d.prof.skills[1].name == "Herbalism (server-verified)" or d.prof.skills[2].name == "Herbalism (server-verified)",
        "skill name kept as plain text")
    for _, s in ipairs(d.prof.skills) do check(not s.name:find("|", 1, true), "no escape in a skill name: " .. s.name) end
    for _, r in ipairs(d.recruiting or {}) do check(not r.full:find("|", 1, true), "no escape in a recruit: " .. r.full) end
    for _, list in pairs(d.bad or {}) do
        for _, why in ipairs(list) do
            check(not why:find("|", 1, true), "no escape in a problem text: " .. why)
            check(#why < 200, "problem text capped: " .. #why)
        end
    end

    local lines
    local orig = ns.Tooltip.Text
    ns.Tooltip.Text = function(owner, l) lines = l return orig(owner, l) end
    ns.GuildUI.Show("members")
    local rows = ns.GuildUI.views.members.list.all
    check(rows[1] and rows[1].text:find("Herbalism (server-verified)", 1, true), "row shows the name: " .. tostring(rows[1] and rows[1].text))
    rows[1].tooltip(TALODGuildWindow)
    ns.Tooltip.Text = orig
    local all = rows[1].text .. "\n" .. table.concat(lines or {}, "\n")
    for _, bad in ipairs({ "ff00ff00", "ffff0000", "|T", "|t", "|H", "|h", "|K", "|k", "Interface\\Icons" }) do
        check(not all:find(bad, 1, true), "no " .. bad .. " from a member in the officers' list or tooltip")
    end

    -- Audit's shared build: plain and short.
    local snap = ns.Audit.ParseShared(MOCK.now .. ";|cffff0000Fake|r||x" .. string.rep("9", 80) .. ";45;acquired=5")
    check(snap and not snap.build:find("|", 1, true) and #snap.build <= 40, "shared build plain: " .. tostring(snap and snap.build))
    check(Sync.Plain("a||b|cffffffffc|rd|Tx|te|Ay|af|nG") == "abcdef G", "plain: " .. tostring(Sync.Plain and Sync.Plain("a||b|cffffffffc|rd|Tx|te|Ay|af|nG")))
end

-- guild-trust-5: a full queue never drops one piece of a queued message.
scenarios.audit_trust_queue_whole_messages = function()
    local ns = setup(3)
    local Sync = ns.GuildSync
    for _, c in ipairs(Sync.CATEGORIES) do Sync.SetConsent(c.key, true) end
    local long = "A1~recruiting~" .. string.rep("x", 5400)
    local mark = #MOCK.addonMessages
    local ok = {}
    for i, who in ipairs({ "Offi-Mockrealm", "Boss-Mockrealm", "Pal-Mockrealm", "Alt-Mockrealm" }) do
        ok[i] = Sync.Send("WHISPER", long, nil, who)
    end
    check(ok[1] and ok[2] and ok[3] and not ok[4], "the message that does not fit is refused whole")
    -- A No still goes out when the queue is full.
    for i = 1, 10 do Sync.Send("WHISPER", "A1~prof~" .. i, nil, "Boss-Mockrealm") end
    Sync.SetConsent("activity", false)
    pump(200)
    local out = sent(mark)
    check(out[1].dist == "GUILD" and out[1].text:find("^A0~"), "the No first: " .. tostring(out[1] and out[1].text))
    for k, s in pairs(pieceSets(out)) do check(s.got == s.n, "set " .. k .. " complete: " .. s.got .. " of " .. s.n) end
end

-- guild-trust-6: piece sets: the sender's id range only, a few open per sender.
scenarios.audit_trust_piece_sets = function()
    local ns = setup(1)
    msg("A0~prof", "Pal-Mockrealm", "WHISPER")
    for id = 1, 10 do msg("C" .. id .. ":1:2:A1~prof~45;", "Pal-Mockrealm", "WHISPER") end
    msg("C1:2:2:Mining:200:225", "Pal-Mockrealm", "WHISPER")
    local d = data().shared["Pal-Mockrealm"]
    check(d.prof == nil, "the oldest open set was let go")
    msg("C10:2:2:Mining:200:225", "Pal-Mockrealm", "WHISPER")
    check(d.prof and d.prof.level == 45, "the newest set completes")
    msg("C1234:1:1:A1~prof~50", "Pal-Mockrealm", "WHISPER")
    check(d.prof.level == 45, "an id the sender never writes is ignored")
end

-- guild-trust-2: a stream of fake higher notes from one sender cannot keep a
-- real note from being checked.
local VKEY = { bytes = 128, n = "ad605856675d50b2aa66d63a45d386b29b154b63e39c72457c11cc4c9dbe9bb439e137b09e275439c031f7b00d6d93694e5d479e59e59627873c37adc029f11e8391a28b69750e86776c215c140d89f0bf1f1e5113689bac839e4fb18af5d2ca3711b786de505f9b039d58a55a7ecf6b06b9b9e6cb3dac5db01cb35bdb8e9165", r2 = "152a1f993ee5d474c9b0489edbc9377a9cd564fea57a4f2fcddfe81eadbef69bc928eb7481ad0a1d36d5fa29efec9f0f7367382db6cf1ef07fca9ae3d8d31d9df74dbcb57c22b223d9bbe0e4c08ba5a8a78165df81b3b291448b54c4b6efd25520e564806be1b72333a7e107cb7f51c9e054d7ed30643086f26e980d41e09b5d", ninv = 5883795 }
local REAL = "N~0.25.0~2026-10-20~kB0ltvL82ic1n6MPz1/Wzenx03PEKSyIxI7CDUQFP7779yZPHx2UaXQfI2ZFrCk6elAcyVg7yNDjZmb+rO0Dx8MdN7Q+v8qzLj29z/CEgVVKQv6Kl2sN1AoMh5M/7ow9FhfIvBIDbvD9x+Nr6yUTxONSFrbVszd9mk1BlIrHsA0="

scenarios.audit_trust_version_starve = function()
    MOCK.iface = 11509
    MOCK.metadata = { Version = "0.24.0" }
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Tester", level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    ns.RELEASE_KEY = VKEY
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 52 do MOCK.Tick(0.5) end
    local V = ns.Version
    local function vmsg(text, sender) MOCK.FireEvent("CHAT_MSG_ADDON", "TALODV", text, "CHANNEL", sender) end
    -- A fake every 0.5 s, each a new version and signature; a real note every 2 s from someone else.
    for i = 1, 40 do
        vmsg("N~99.0." .. i .. "~2026-10-20~FAKE" .. i, "Evil")
        if i % 4 == 0 then vmsg(REAL, "Honest" .. i) end
        MOCK.Tick(0.5)
    end
    check(V.Newer() and V.Newer().v == "0.25.0", "the real note got checked: " .. tostring(V.Newer() and V.Newer().v))
    check(V.stats.invalid <= 5, "the faker is not checked again and again: " .. V.stats.invalid)
end
