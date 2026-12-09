-- The recruit-reply notice never misses a real reply (Guild.LineKind,
-- Guild.ReplySummary): only clearly canned auto-replies are never unread,
-- and by default only a whole-line no-thanks is left out; every other reply
-- counts, hidden text in every setting. Settled players never raise it.
-- Reading a reply (the pane, the row tooltip when it shows every unread
-- line, the /ginvite copy step, answering) marks it read; a recruit-key step
-- only updates the words; leaving Invited brings it back for an unread reply
-- from another player. Nothing is sent and every line stays in the conversation.
local scenarios, T = ...
local check, boot = T.check, T.boot

local KEY = "Brave Souls-Mockrealm"

-- The clock (time()) moves too: replies are told apart by when they came.
local function wait(seconds)
    for _ = 1, math.ceil(seconds / 0.5) do MOCK.Tick(0.5) end
    MOCK.now = MOCK.now + math.ceil(seconds)
end

local function data() return TALODDB.guild.guilds[KEY] end
local function rec(n) return data().recruits[n .. "-Mockrealm"] end

-- Each named player whispered once, a moment ago.
local function setup(iface, names, opts)
    MOCK.SetGuild()
    local ns = boot(iface or 11509, opts)
    for _, n in ipairs(names) do
        ns.Guild.Invite(n .. "-Mockrealm", { name = n, level = 5 })
    end
    wait(6)
    return ns
end

local function say(n, text) MOCK.FireEvent("CHAT_MSG_WHISPER", text, n .. "-Mockrealm") end

local function shown(ns) return ns.GuildUI.notice ~= nil and ns.GuildUI.notice:IsShown() end
local function label(ns) return ns.GuildUI.notice and ns.GuildUI.notice.label:GetText() or "" end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local function rowFor(list, full)
    list._height = 400
    list:Draw()
    for _, r in ipairs(list.rows) do
        if r.item and r.item.full == full and r:IsShown() then return r end
    end
end

-- Auto-replies: tagged headers, the game's away text, one text from several
-- players, a long answer faster than anyone types right after the opener.
-- Never unread, no notice; kept.
scenarios.guild_notice_auto_replies = function()
    local ns = setup(11509, { "Afk", "Away", "Tag", "Bot1", "Bot2", "Fast" })
    local G = ns.Guild
    say("Afk", "<Away> I am away from keyboard")
    say("Away", "Away from Keyboard")
    say("Tag", "[AutoReply] Thanks for your message!")
    local canned = "Hello! I am not looking for a guild right now, sorry."
    say("Bot1", canned)
    say("Bot2", canned)
    -- Faster than anyone types: a long answer within a second of your opener's echo.
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", rec("Fast").whisper, "Fast-Mockrealm")
    say("Fast", "Thank you for your message, I will answer later.")
    for _, n in ipairs({ "Afk", "Away", "Tag", "Bot2", "Fast" }) do
        check(rec(n).unread == nil and #rec(n).chat >= 1, n .. ": kept, not unread")
        check(G.LastReplyKind(rec(n), n .. "-Mockrealm") == "auto", n .. ": auto")
    end
    -- The first copy of the canned text was unread until the second showed what it is.
    check(G.LastReplyKind(rec("Bot1"), "Bot1-Mockrealm") == "auto", "Bot1's line too, once seen twice")
    local sum = G.ReplySummary()
    check(sum.total == 0 and not shown(ns), "no notice for auto-replies: " .. label(ns))
    -- Shown as a guess in the conversation.
    ns.GuildUI.Show("invited")
    local v = ns.GuildUI.views.invited
    rowFor(v.list, "Tag-Mockrealm"):Fire("OnClick", "LeftButton")
    local lines = {}
    v.msgs.AddMessage = function(_, t) lines[#lines + 1] = t end
    v.shown = nil
    ns.GuildUI.Refresh()
    check(has(table.concat(lines, "\n"), "(auto-reply: a guess)"), "marked as a guess: " .. table.concat(lines, "\n"))
    -- The Auto chip lists them.
    v.kinds.chips[3]:Fire("OnClick", "LeftButton")
    check(ns.GuildUI.state.invitedChip == "auto", "Auto chip")
    local names = {}
    for _, item in ipairs(v.list.items) do if item.full then names[item.full] = true end end
    check(names["Afk-Mockrealm"] and names["Tag-Mockrealm"] and names["Fast-Mockrealm"], "auto-replies under Auto")
    check(#MOCK.guildInvites == 0, "nothing invited")
end

-- A plain no: unread, under Declined, but no notice. Wants an invite and
-- questions: the notice, with its words.
scenarios.guild_notice_kinds = function()
    local ns = setup(11509, { "Nope", "Keen", "Curious", "Other" })
    local G, UI = ns.Guild, ns.GuildUI
    -- The notice's kinds alone (marking clear no's declined: scenarios_guild_autono.lua).
    TALODDB.guildAutoNo = false
    say("Nope", "no thanks")
    check(rec("Nope").unread == 1 and G.LastReplyKind(rec("Nope"), "Nope-Mockrealm") == "declined", "no thanks: unread, declined")
    check(not shown(ns), "no notice for a no-thanks")
    check(rec("Nope").status ~= "declined" and not rec("Nope").saidNo, "never marked declined by itself")
    wait(2)
    say("Keen", "sure, inv me")
    check(shown(ns) and has(label(ns), "1|r wants an invite"), "notice: " .. label(ns))
    wait(2)
    say("Curious", "what guild is this")
    check(has(label(ns), "1|r wants an invite") and has(label(ns), "1|r question"), "question counted: " .. label(ns))
    wait(2)
    say("Other", "hey there")
    check(has(label(ns), "1|r other reply"), "a plain reply counts by default: " .. label(ns))
    -- "?" makes a question.
    wait(2)
    say("Other", "you raid?")
    check(has(label(ns), "2|r questions"), "\"?\" is a question: " .. label(ns))

    -- The setting: only invite requests, then every reply but auto-replies.
    TALODDB.guildNoticeKinds = "invites"
    UI.UpdateNotice()
    check(label(ns):find("wants an invite", 1, true) and not has(label(ns), "question") and not has(label(ns), "other"),
        "only invites: " .. label(ns))
    TALODDB.guildNoticeKinds = "all"
    UI.UpdateNotice()
    check(has(label(ns), "no thanks") and has(label(ns), "question"), "every reply: " .. label(ns))
    TALODDB.guildNoticeKinds = "asks"
    UI.UpdateNotice()

    -- The click opens the newest counted conversation (Other's question).
    UI.notice:Fire("OnClick", "LeftButton")
    check(UI.state.view == "invited" and UI.state.chat == "Other-Mockrealm", "opens the newest: " .. tostring(UI.state.chat))
    check(rec("Other").unread == nil, "read")
    -- Chips: Wants invite, Questions; the no-thanks under Declined.
    local v = UI.views.invited
    v.kinds.chips[1]:Fire("OnClick", "LeftButton")
    check(#v.list.items == 1 and v.list.items[1].full == "Keen-Mockrealm", "Wants invite: Keen")
    v.kinds.chips[2]:Fire("OnClick", "LeftButton")
    check(#v.list.items == 2, "Questions: two")
    v.chips:Select("declined")
    UI.state.invitedChip = "declined"
    UI.Refresh()
    check(v.list.items[1] and v.list.items[1].full == "Nope-Mockrealm", "no-thanks under Declined")
    check(#MOCK.guildInvites == 0, "nothing invited")
end

-- Hidden text counts (unknown is never filtered); settled players never
-- raise the notice.
scenarios.guild_notice_hidden_and_settled = function()
    local ns = setup(11509, { "Shy", "Done", "Gone" }, { secrets = true })
    local G = ns.Guild
    say("Shy", MOCK.Secret("yes"))
    check(rec("Shy").unread == 1 and G.LastReplyKind(rec("Shy"), "Shy-Mockrealm") == "hidden", "hidden: unread")
    check(shown(ns) and has(label(ns), "hidden repl"), "hidden counted: " .. label(ns))
    ns.Guild.MarkRead("Shy-Mockrealm")
    check(not shown(ns), "read: gone")
    G.SaidNo("Done-Mockrealm", true)
    say("Done", "ok invite me")
    rec("Gone").status = "joined"
    say("Gone", "thanks, joined! any questions?")
    check(G.ReplySummary().total == 0 and not shown(ns), "settled players: no notice")
end

-- Viewing marks read: the pane, the row tooltip, answering, and (Forever) the
-- /ginvite copy step. The notice follows at once.
scenarios.guild_notice_viewed = function()
    local ns = setup(16001, { "Pane", "Tip", "Answer", "Copy" })
    local G, UI = ns.Guild, ns.GuildUI
    for _, n in ipairs({ "Pane", "Tip", "Answer", "Copy" }) do say(n, "yes please") end
    check(has(label(ns), "4|r want an invite"), "four: " .. label(ns))
    -- Answering.
    G.Reply("Answer-Mockrealm", "great, one sec")
    check(rec("Answer").unread == nil and has(label(ns), "3|r want an invite"), "answered: read")
    -- The /ginvite copy step.
    ns.Nav.Go("members")
    UI.CopyInvite("Copy-Mockrealm")
    check(rec("Copy").unread == nil, "copy step: read")
    -- The row tooltip with their last reply.
    UI.Show("invited")
    local v = UI.views.invited
    UI.state.chat = "Pane-Mockrealm"
    UI.Refresh()
    local row = rowFor(v.list, "Tip-Mockrealm")
    local tip
    local real = ns.Tooltip.Text
    ns.Tooltip.Text = function(_, lines) tip = table.concat(lines, "\n") end
    row:GetScript("OnEnter")(row)
    ns.Tooltip.Text = real
    check(has(tip, "Last reply:") and has(tip, "yes please"), "tooltip shows the reply: " .. tostring(tip))
    check(rec("Tip").unread == nil, "tooltip: read")
    -- The pane.
    check(rec("Pane").unread == nil, "pane: read")
    check(G.ReplySummary().total == 0, "all read")
    wait(3)
    check(#MOCK.guildInvites == 0 and #MOCK.whispers == 5, "one answer sent, nothing else: " .. #MOCK.whispers)
end

-- A recruit-key step only updates the words while the notice is up. Leaving
-- Invited brings it back for an unread reply from a player other than the
-- one you had selected; the selected one's lines were read in the pane.
scenarios.guild_notice_no_repop = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    MOCK.cvars.nameplateShowFriends = "1"
    local G, UI = ns.Guild, ns.GuildUI
    for _, n in ipairs({ "One", "Two" }) do G.Invite(n .. "-Mockrealm", { name = n, level = 5 }) end
    for i, n in ipairs({ "Three", "Four", "Five" }) do
        T.plateAdd("nameplate" .. i, MOCK.Friend({ name = n, guid = "Player-1-" .. n, level = 12 }))
    end
    wait(6)
    say("One", "sure")
    say("Two", "inv pls")
    check(shown(ns), "notice up")
    local shows = 0
    local realShow = UI.notice.Show
    UI.notice.Show = function(self, ...) shows = shows + 1 return realShow(self, ...) end
    -- A step while it is up: the words update, it does not pop again.
    G.RecruitStep("bind")
    wait(2)
    check(shown(ns) and shows == 0, "recruit key: quiet update")
    -- Reading one in Invited hides it; back on Find the other is still unread.
    UI.Show("invited")
    check(not shown(ns), "hidden while reading")
    UI.Show("recruit")
    local unread = 0
    for _, n in ipairs({ "One", "Two" }) do if rec(n).unread then unread = unread + 1 end end
    check(unread == 1, "one still unread")
    G.RecruitStep("bind")
    wait(2)
    check(shown(ns) and shows == 1, "the other one's unread reply brings it back")
    check(has(label(ns), "1|r wants an invite"), "one left: " .. label(ns))
    -- Up: further steps only change its words.
    G.RecruitStep("bind")
    wait(2)
    check(shown(ns) and shows == 1, "no second pop while up")
end

-- Ordinary recruit replies, one per player: every one is unread and raises
-- the notice in the default setting (none is auto or a no-thanks).
scenarios.guild_notice_real_acceptances = function()
    local cases = { "id like to join", "count me in", "sorry was afk, yes please invite", "no problem inv",
        "im good with that, inv", "sure, im not in a guild", "hello", "i would love to join your guild",
        "no guild yet sure", "ty", "lets go", "sure, stop by later", "Away from keyboard right now, inv me when back" }
    local names = {}
    for i = 1, #cases do names[i] = "P" .. string.char(64 + i) end
    local ns = setup(11509, names)
    local G = ns.Guild
    check((TALODDB.guildNoticeKinds or "asks") == "asks", "the default setting")
    for i, text in ipairs(cases) do
        local n = names[i]
        say(n, text)
        wait(2)
        local k = G.LastReplyKind(rec(n), n .. "-Mockrealm")
        check(rec(n).unread == 1 and k ~= "auto" and k ~= "declined", text .. ": unread, relevant (" .. tostring(k) .. ")")
    end
    -- A few labels (only labels: every one counts anyway).
    for _, i in ipairs({ 1, 2, 3, 4, 5, 6, 8, 9, 10, 11 }) do
        check(G.LastReplyKind(rec(names[i]), names[i] .. "-Mockrealm") == "invite", cases[i] .. ": wants an invite")
    end
    check(G.LastReplyKind(rec(names[7]), names[7] .. "-Mockrealm") == "reply", "hello: a reply")
    local sum = G.ReplySummary()
    check(sum.total == #cases and shown(ns), "every one counted: " .. sum.total .. " of " .. #cases)
end

-- Only a whole line is a no-thanks; a no-word inside a longer line is not.
-- Auto only for clearly canned text, never for an AFK word inside a line.
scenarios.guild_notice_decline_whole_lines = function()
    local ns = boot(11509)
    local G = ns.Guild
    local function kind(text) return G.LineKind({ chat = { { t = 1, text = text } } }, 1, "X-Mockrealm") end
    for _, s in ipairs({ "no", "No, thanks!", "nah", "not interested.", "no ty", "im good", "I'm good", "already in a guild" }) do
        check(kind(s) == "declined", "declined: " .. s .. " (" .. tostring(kind(s)) .. ")")
    end
    for _, s in ipairs({ "sure, stop by later", "im good with that, inv", "no problem inv", "no?", "no thanks, but my alt is free",
        "stop by later maybe", "stop" }) do
        check(kind(s) ~= "declined" and kind(s) ~= "auto", "not declined: " .. s .. " (" .. tostring(kind(s)) .. ")")
    end
    for _, s in ipairs({ "<AFK> back soon", "[Auto] I am busy", "Away from Keyboard", "Do Not Disturb" }) do
        check(kind(s) == "auto", "auto: " .. s)
    end
    for _, s in ipairs({ "sorry was afk", "afk 2 min, then yes", "brb dnd mode" }) do
        check(kind(s) ~= "auto", "not auto: " .. s .. " (" .. tostring(kind(s)) .. ")")
    end
end

-- Timing alone never hides a line: a fast short "yes", crossed or batched
-- lines after a reply you typed, and a short instant answer to the opener
-- stay unread and counted.
scenarios.guild_notice_fast_human_yes = function()
    local ns = setup(16001, { "Quick", "Cross", "Short" })
    local G = ns.Guild
    say("Quick", "hi who are you")
    wait(3)
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", "a casual leveling guild, want in?", "Quick-Mockrealm")
    say("Quick", "yes")
    local r = rec("Quick")
    check(G.LineKind(r, #r.chat, "Quick-Mockrealm") == "invite" and r.unread == 2, "a fast yes: unread (" .. tostring(r.unread) .. ")")
    -- Crossed: a long line in the same instant as a reply you typed.
    say("Cross", "hello")
    wait(3)
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", "we are a leveling guild", "Cross-Mockrealm")
    say("Cross", "sounds great, what level do you need to be?")
    r = rec("Cross")
    check(G.LineKind(r, #r.chat, "Cross-Mockrealm") ~= "auto" and r.unread == 2, "crossed long line: unread")
    -- Batched right after the opener's echo, but short: a person typed it.
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", rec("Short").whisper, "Short-Mockrealm")
    say("Short", "y")
    r = rec("Short")
    check(G.LineKind(r, #r.chat, "Short-Mockrealm") == "invite" and r.unread == 1, "short instant answer: unread")
    check(G.ReplySummary().total == 3 and shown(ns), "all three counted")
end

-- Hidden text counts in every setting, even with a question beside it.
scenarios.guild_notice_invites_mode_hidden = function()
    local ns = setup(11509, { "Shy" }, { secrets = true })
    local G = ns.Guild
    say("Shy", MOCK.Secret("yes"))
    wait(2)
    say("Shy", "what guild is this?")
    for _, mode in ipairs({ "invites", "asks", "all" }) do
        TALODDB.guildNoticeKinds = mode
        local sum = G.ReplySummary()
        check(sum.total == 1 and sum.hidden == 1 and sum.question == 1, mode .. ": hidden counts (total " .. sum.total .. ")")
    end
end

-- A line counted unread that later turns out canned (a 2nd player sends the
-- same text): the count never falls back on a line already read.
scenarios.guild_notice_count_not_on_read_line = function()
    local ns = setup(11509, { "Old", "Copy" })
    local G = ns.Guild
    say("Old", "hey")
    G.MarkRead("Old-Mockrealm")
    wait(2)
    local canned = "Hello! I am not looking for a guild right now, sorry."
    say("Old", canned)
    check(rec("Old").unread == 1, "counted as it came")
    wait(2)
    say("Copy", canned)
    local sum = G.ReplySummary()
    check(sum.total == 0 and sum.reply == 0 and not shown(ns), "the read \"hey\" is not counted: " .. sum.total)
    check(#G.UnreadLines(rec("Old"), "Old-Mockrealm") == 1, "one unread line, the canned one")
end

-- The row tooltip marks read only when it shows every unread line.
scenarios.guild_notice_tooltip_partial = function()
    local ns = setup(16001, { "Many", "Two" })
    local UI = ns.GuildUI
    for i = 1, 4 do say("Many", "line " .. i) wait(2) end
    say("Two", "first") wait(2)
    say("Two", "second") wait(2)
    UI.Show("invited")
    local v = UI.views.invited
    local function hover(n)
        local row = rowFor(v.list, n .. "-Mockrealm")
        local tip
        local real = ns.Tooltip.Text
        ns.Tooltip.Text = function(_, lines) tip = table.concat(lines, "\n") end
        row:GetScript("OnEnter")(row)
        ns.Tooltip.Text = real
        return tip or ""
    end
    -- The pane reads the one it opened; hover the others.
    local tested = 0
    for _, n in ipairs({ "Many", "Two" }) do
        local before = rec(n).unread
        if before == 4 then
            local tip = hover(n)
            check(has(tip, "line 4") and has(tip, "line 2") and not has(tip, "line 1") and has(tip, "1 older unread"),
                "three of four shown: " .. tip)
            check(rec(n).unread == 4, "not all shown: still unread")
            tested = tested + 1
        elseif before == 2 then
            local tip = hover(n)
            check(has(tip, "first") and has(tip, "second"), "both shown: " .. tip)
            check(rec(n).unread == nil, "all shown: read")
            tested = tested + 1
        end
    end
    check(tested >= 1, "a row hovered unread")
end

-- B answers while A is open in Invited: once you leave, the notice is back for B.
scenarios.guild_notice_repop_other_player = function()
    local ns = setup(16001, { "Ann", "Ben" })
    local UI = ns.GuildUI
    say("Ann", "sure")
    check(shown(ns), "notice up")
    UI.Show("invited")
    UI.state.chat = "Ann-Mockrealm"
    UI.Refresh()
    check(not shown(ns) and rec("Ann").unread == nil, "reading Ann")
    wait(2)
    say("Ben", "inv pls")
    check(shown(ns) and has(label(ns), "1|r wants an invite"), "Ben's new reply brings it back while reading: " .. label(ns))
    ns.RecruitUI.Toggle()
    check(not ns.RecruitUI.IsShown(), "window closed")
    check(shown(ns) and has(label(ns), "1|r wants an invite"), "still up for Ben: " .. label(ns))
end

-- While Invited is open: a new reply from another player brings the notice
-- back; the conversation open counts as read and never brings it back, and
-- replies that were there when Invited opened do not either.
scenarios.guild_notice_open_other_player = function()
    local ns = setup(16001, { "Ann", "Ben", "Cid" })
    local UI = ns.GuildUI
    say("Ann", "sure")
    wait(2)
    say("Cid", "inv me pls")
    check(shown(ns), "notice up")
    UI.Show("invited")
    UI.state.chat = "Ann-Mockrealm"
    UI.Refresh()
    check(not shown(ns), "hidden on opening Invited (Cid's reply was listed already)")
    wait(2)
    say("Ann", "when do you raid?")
    check(not shown(ns) and rec("Ann").unread == nil, "the open conversation: read, no notice")
    wait(2)
    say("Ben", "yes please")
    check(shown(ns) and has(label(ns), "wants an invite"), "Ben's new reply: notice back while reading: " .. label(ns))
    UI.state.chat = "Ben-Mockrealm"
    UI.Refresh()
    check(rec("Ben").unread == nil, "Ben read")
    check(not shown(ns), "Ben read: hidden again (Cid was there when Invited opened)")
    wait(2)
    say("Ben", "ok")
    check(not shown(ns), "Ben's conversation is open: no notice")
end
