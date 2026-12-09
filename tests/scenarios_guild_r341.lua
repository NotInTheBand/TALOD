-- The Auditor's Guild recruiting findings for 0.33.1-0.34.1 (r341-guild-1
-- to -5), as scenarios: the echo of one whisper never marks another player's
-- whisper sent; a same-name player of another realm is not your recruit; a
-- polite "im good" after a question that is not about joining is a reply;
-- a whisper whose sender the game hides is not reported as "no reply"; and
-- Forever never calls a guild invite. Made-up names and lines only.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function wait(seconds)
    for _ = 1, math.ceil(seconds / 0.5) do MOCK.Tick(0.5) end
    MOCK.now = MOCK.now + math.ceil(seconds)
end

local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local function start(iface, message)
    MOCK.SetGuild()
    local ns = boot(iface)
    if message then TALODDB.guildMessages, TALODDB.guildMessageIndex = { message }, 1 end
    return ns
end

local function textTo(target)
    for i = #MOCK.whispers, 1, -1 do
        if MOCK.whispers[i].target == target then return MOCK.whispers[i].text end
    end
end

-- r341-guild-1 (Forever): the same opener text to two players who share a
-- first name. The echo naming one marks only that one; the other stays
-- unconfirmed. An echo that names neither fully marks neither.
scenarios.guild_r341_echo_same_first_name = function()
    local ns = start(16001, "Hey {first}, want an invite?")
    local G = ns.Guild
    G.Invite("Aaron Smith-Mockrealm", { name = "Aaron Smith", level = 5 })
    wait(2)
    G.Invite("Aaron Jones-Mockrealm", { name = "Aaron Jones", level = 5 })
    wait(2)
    local text = textTo("Aaron Smith")
    check(text and text == textTo("Aaron Jones"), "the same opener text to both: " .. tostring(text))
    -- Smith is offline; only Jones's echo comes, with his full name.
    MOCK.FireEvent("CHAT_MSG_SYSTEM", "No player named 'Aaron Smith' is currently playing.")
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", text, "Aaron Jones-Mockrealm")
    local smith, jones = G.Recruit("Aaron Smith-Mockrealm"), G.Recruit("Aaron Jones-Mockrealm")
    check(G.Delivery(jones) == "sent", "Jones, echoed: sent: " .. tostring(G.Delivery(jones)))
    check(G.Delivery(smith) ~= "sent" and smith.sentOk == nil, "Smith, never reached: not sent: " .. tostring(G.Delivery(smith)))
    wait(31)
    check(G.Delivery(smith) == "unconfirmed", "Smith: not confirmed after the wait: " .. tostring(G.Delivery(smith)))

    -- Two more, and an echo with the first name only: it could be either one.
    G.Invite("Aaron Brown-Mockrealm", { name = "Aaron Brown", level = 5 })
    wait(2)
    G.Invite("Aaron Green-Mockrealm", { name = "Aaron Green", level = 5 })
    wait(2)
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", textTo("Aaron Brown"), "Aaron")
    local brown, green = G.Recruit("Aaron Brown-Mockrealm"), G.Recruit("Aaron Green-Mockrealm")
    check(brown.sentOk == nil and green.sentOk == nil, "an echo naming neither fully marks neither")
    wait(31)
    check(G.Delivery(brown) == "unconfirmed" and G.Delivery(green) == "unconfirmed", "both read not confirmed")

    -- One whisper that the first name alone can only be: marked.
    G.Invite("Cora Lee-Mockrealm", { name = "Cora Lee", level = 5 })
    wait(2)
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", textTo("Cora Lee"), "Cora")
    check(G.Delivery(G.Recruit("Cora Lee-Mockrealm")) == "sent", "the only match: sent")
end

-- r341-guild-1 (Era): the same name on two realms, the same text ({name}).
scenarios.guild_r341_echo_same_name_two_realms = function()
    local ns = start(11509)
    local G = ns.Guild
    G.Invite("Bob-Mockrealm", { name = "Bob", level = 5 })
    wait(12)
    G.Invite("Bob-Otherrealm", { name = "Bob", level = 5 })
    wait(2)
    local mine, other = MOCK.whispers[1], MOCK.whispers[#MOCK.whispers]
    check(#MOCK.whispers == 2 and mine.text == other.text, "the same text to both: " .. #MOCK.whispers)
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", other.text, "Bob-Otherrealm")
    check(G.Delivery(G.Recruit("Bob-Otherrealm")) == "sent", "Bob of the other realm: sent")
    check(G.Recruit("Bob-Mockrealm").sentOk == nil, "your realm's Bob: not marked by the other's echo")
end

-- r341-guild-2 (Era): a clear no from a same-name player of another realm
-- (no record of his own) is not your recruit's: status, waiting invite and
-- conversation stay. And undoing an auto-no gives back the exact status.
scenarios.guild_r341_other_realm_no = function()
    local ns = start(11509)
    local G = ns.Guild
    G.Invite("Bob-Mockrealm", { name = "Bob", level = 5 })
    wait(2)
    local r = G.Recruit("Bob-Mockrealm")
    local lines = #(r.chat or {})
    check(r.status == "inviting", "waiting for the second click: " .. tostring(r.status))
    MOCK.FireEvent("CHAT_MSG_WHISPER", "no thanks", "Bob-Otherrealm")
    r = G.Recruit("Bob-Mockrealm")
    check(r.status == "inviting" and not G.AutoNo(r), "not declined by another realm's Bob: " .. tostring(r.status))
    check(#(r.chat or {}) == lines, "his line is not in your recruit's conversation")
    wait(10)
    check(G.InviteReady("Bob-Mockrealm"), "the invite still waits for its click")

    -- Your Bob says no himself: declined (auto); undo gives back "inviting" and the invite.
    MOCK.FireEvent("CHAT_MSG_WHISPER", "no thanks", "Bob")
    r = G.Recruit("Bob-Mockrealm")
    check(G.AutoNo(r) and r.status == "skipped", "his own no: declined (auto)")
    G.SaidNo("Bob-Mockrealm", false)
    r = G.Recruit("Bob-Mockrealm")
    check(r.status == "inviting", "undo: the exact earlier status: " .. tostring(r.status))
    check(G.InviteReady("Bob-Mockrealm"), "undo: the invite waits for its click again")
end

-- r341-guild-3: "im good" after a question that is not about joining is a
-- reply; after the default opener's "Want an invite?" it stays a no.
scenarios.guild_r341_im_good = function()
    local ns = start(16001, "Hi {name}, want to join <{guild}>? How are you doing today?")
    local G = ns.Guild
    G.Invite("Dana Moss-Mockrealm", { name = "Dana Moss", level = 5 })
    G.Invite("Eli Rook-Mockrealm", { name = "Eli Rook", level = 5 })
    wait(3)
    MOCK.FireEvent("CHAT_MSG_WHISPER", "im good thx", "Dana Moss-Mockrealm")
    MOCK.FireEvent("CHAT_MSG_WHISPER", "im good", "Eli Rook-Mockrealm")
    for _, full in ipairs({ "Dana Moss-Mockrealm", "Eli Rook-Mockrealm" }) do
        local r = G.Recruit(full)
        check(not G.AutoNo(r) and r.status == "asked", full .. ": a reply, not declined: " .. tostring(r.status))
    end
    -- The default opener asks to join: the same words are a no.
    TALODDB.guildMessages = nil
    TALODDB.guildMessageIndex = nil
    G.Invite("Finn Hale-Mockrealm", { name = "Finn Hale", level = 5 })
    wait(3)
    check(G.AsksToJoin(G.Recruit("Finn Hale-Mockrealm").whisper), "the default opener asks to join")
    MOCK.FireEvent("CHAT_MSG_WHISPER", "im good for now, thanks", "Finn Hale-Mockrealm")
    check(G.AutoNo(G.Recruit("Finn Hale-Mockrealm")), "after the default opener: declined (auto)")
end

-- r341-guild-5 (Forever): a whisper whose sender the game hides is dropped
-- (it cannot be tied to anyone), but the /ginvite step no longer says
-- "No reply yet" as if nothing came.
scenarios.guild_r341_hidden_sender = function()
    local ns = start(16001)
    local G, UI = ns.Guild, ns.GuildUI
    G.Invite("Gail Ford-Mockrealm", { name = "Gail Ford", level = 5 })
    wait(3)
    check(has(UI.NoReplyText("Gail Ford-Mockrealm"), "No reply"), "nothing came yet: no reply")
    local lines = #(G.Recruit("Gail Ford-Mockrealm").chat or {})
    MOCK.FireEvent("CHAT_MSG_WHISPER", "sure!", MOCK.Secret("Gail Ford"))
    check(#(G.Recruit("Gail Ford-Mockrealm").chat or {}) == lines, "the hidden sender's line is not filed under anyone")
    local text = UI.NoReplyText("Gail Ford-Mockrealm")
    check(not has(text, "No reply"), "no longer 'No reply': " .. text)
    check(has(text, "could not be read") and has(text, ns.ColorCode("unknown")), "says it could not be read, unknown tone: " .. text)
end

-- Forever never calls a guild invite, whatever asks for one: only the typed
-- /ginvite works there (the call is refused or blocked).
scenarios.guild_r341_forever_no_invite_call = function()
    local ns = start(16001)
    local G, O = ns.Guild, ns.Outbox
    local calls = 0
    local real1, real2 = C_GuildInfo and C_GuildInfo.Invite, GuildInvite
    if C_GuildInfo then C_GuildInfo.Invite = function() calls = calls + 1 end end
    GuildInvite = function() calls = calls + 1 end
    local ok, why = O.GuildInvite("Hank Ives")
    check(ok == false and why == "typed", "Outbox: refused as typed: " .. tostring(ok) .. " " .. tostring(why))
    G.Invite("Hank Ives-Mockrealm", { name = "Hank Ives", level = 5 })
    wait(12)
    G.Invite("Hank Ives-Mockrealm")
    if G.InviteNext then G.InviteNext() end
    if G.RecruitStep then G.RecruitStep("bind") end
    MOCK.FireEvent("CHAT_MSG_WHISPER", "yes please inv", "Hank Ives-Mockrealm")
    wait(12)
    if G.InviteNext then G.InviteNext() end
    check(calls == 0 and #MOCK.guildInvites == 0, "no guild invite call on Forever: " .. calls .. " " .. #MOCK.guildInvites)
    if C_GuildInfo then C_GuildInfo.Invite = real1 end
    GuildInvite = real2
end

-- r341-guild-6: a reply while Recruit > Invited is open no longer rebuilds
-- every row (and the chip lists) in the reply's own frame: the page keeps
-- what it shows, the rebuild runs in steps in the background (a few ms a
-- frame), and the reply shows once it is done. A large list: 2650 recruits,
-- 430 of them settled (cold).
scenarios.guild_r341_invited_reply_in_steps = function()
    local ns = start(16001)
    local G = ns.Guild
    local g = G.Data()
    local now = MOCK.now
    for i = 1, 2650 do
        local t = (i <= 430) and (now - 10 * 86400) or (now - 3600 - i)
        local full = "Rec" .. i .. " Body-Mockrealm"
        g.recruits[full] = { status = (i % 3 == 0) and "declined" or "asked", t = t, invited = t, by = "Tester-Mockrealm",
            level = 10 + i % 40, classFile = "MAGE", whisper = "Hi there, want an invite?", echo = "Hi there, want an invite?",
            echoT = t, chat = { { t = t, me = true, text = "Hi there, want an invite?", c = 1 } } }
    end
    G.PackAll(g, now)
    ns.Data.Changed("guild")
    -- A clock that moves 1 ms a read outside the background (the page's first
    -- build, in the frame it opens, reads about 5 ms: over the page's 2 ms
    -- background threshold, under the general 8 ms one, so only Data.Lazy
    -- moves the next one to the background) and 0.05 ms a step inside it.
    -- The page opens before the warm-up (a build there spans frames and
    -- would read as slow whatever the threshold).
    local ms = 0
    debugprofilestop = function()
        ms = ms + (coroutine.running() and 0.05 or 1)
        return ms
    end
    ns.GuildUI.Show("invited")
    wait(6)
    for _ = 1, 400 do MOCK.Tick(0.1) if not ns.Data.Busy() then break end end
    check(not ns.Data.Busy(), "the page is built")
    local full = "Rec1000 Body-Mockrealm"
    local function inReplied()
        local base = ns.Data.Peek("guild:invited")
        for _, item in ipairs(base and base.chips and base.chips.lists.replied or {}) do
            if item.full == full then return true end
        end
        return false
    end
    check(not inReplied(), "not under Replied before the reply")
    MOCK.FireEvent("CHAT_MSG_WHISPER", "sure, sounds good", full)
    check(ns.Data.Busy(), "the rebuild is left to the background, not done in the reply's frame")
    local frames = 0
    while ns.Data.Busy() and frames < 4000 do
        MOCK.Tick(0.05)
        frames = frames + 1
    end
    check(not ns.Data.Busy() and frames > 1, "rebuilt in steps over several frames: " .. frames)
    check(inReplied(), "the reply shows once the rebuild is in")
    debugprofilestop = nil
end

-- rel343-gt-3 (Era, the mirror of r341-guild-2): your recruit is Bob of
-- another realm; a player Bob of your own realm (no realm in the chat name),
-- with no record, says "no thanks": not your recruit's reply.
scenarios.guild_r343_own_realm_namesake_no = function()
    local ns = start(11509)
    local G = ns.Guild
    G.Invite("Bob-Otherrealm", { name = "Bob", level = 5 })
    wait(2)
    local r = G.Recruit("Bob-Otherrealm")
    local lines = #(r.chat or {})
    check(r.status == "inviting", "waiting for the second click: " .. tostring(r.status))
    MOCK.FireEvent("CHAT_MSG_WHISPER", "no thanks", "Bob")
    r = G.Recruit("Bob-Otherrealm")
    check(r.status == "inviting" and not G.AutoNo(r), "not declined by your own realm's Bob: " .. tostring(r.status))
    check(#(r.chat or {}) == lines, "his line is not in your recruit's conversation")
    wait(10)
    check(G.InviteReady("Bob-Otherrealm"), "the invite still waits for its click")
    -- The recruit himself, with his realm: his reply counts.
    MOCK.FireEvent("CHAT_MSG_WHISPER", "sure, thanks!", "Bob-Otherrealm")
    check(G.Recruit("Bob-Otherrealm").replied ~= nil, "his own reply is filed")
end

-- rel343-gt-4: the old-opener cleanup pauses between records. Records
-- removed and thousands added while it is paused: it finishes without an
-- error and leaves the new records alone.
scenarios.guild_r343_strip_openers_paused = function()
    local ns = start(16001)
    local G = ns.Guild
    local g = G.Data()
    local old = MOCK.now - 60 * 86400
    for i = 1, 200 do
        g.recruits["Old" .. i .. " One-Mockrealm"] = { status = "asked", t = old, invited = old, whisper = "hi " .. i,
            chat = { { t = old, me = true, text = "hi " .. i } } }
    end
    for i = 1, 200 do
        g.cold["Cold" .. i .. " One-Mockrealm"] = G.PackRecruit({ status = "asked", t = old, invited = old, whisper = "yo " .. i,
            chat = { { t = old, me = true, text = "yo " .. i } } }, g)
    end
    -- A pause (Data.Step) part-way through each walk: there, as a click or
    -- an event between two frames would, every walked record goes and
    -- thousands come (a table rehash).
    local realStep, steps = ns.Data.Step, 0
    ns.Data.Step = function()
        steps = steps + 1
        if steps == 50 or steps == 260 then
            for k in pairs(g.recruits) do if k:find("^Old") then g.recruits[k] = nil end end
            for k in pairs(g.cold) do if k:find("^Cold") then g.cold[k] = nil end end
            for i = 1, 3000 do
                g.recruits["New" .. steps .. "x" .. i .. " Two-Mockrealm"] = { status = "asked", t = MOCK.now, invited = MOCK.now,
                    whisper = "new " .. i }
                g.cold["NewCold" .. steps .. "x" .. i .. " Two-Mockrealm"] = "sasked|n" .. MOCK.now
            end
        end
    end
    local ok, n = pcall(G.StripOldOpeners, MOCK.now - 30 * 86400, true)
    ns.Data.Step = realStep
    check(ok, "no error after the pause: " .. tostring(n))
    check(type(n) == "number" and n >= 49 and n < 400, "only the records still there were stripped: " .. tostring(n))
    check(g.recruits["New50x1 Two-Mockrealm"].whisper == "new 1", "new records untouched")
end
