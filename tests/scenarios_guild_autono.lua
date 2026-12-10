-- Clear no's (Guild.NoLevel): a whisper that is certainly a no marks the
-- player declined (auto) when guildAutoNo is on, raises no notice, sends
-- nothing and one click puts it back; a not-now (soft no) raises no notice
-- and marks nothing. A line that could be a yes, a question or hidden text is
-- never a no. Our own made-up lines; real replies are checked with --replies
-- (guild_reply_samples), kept outside the repository.
local scenarios, T = ...
local check, boot = T.check, T.boot

local KEY = "Brave Souls-Mockrealm"

local function wait(seconds)
    for _ = 1, math.ceil(seconds / 0.5) do MOCK.Tick(0.5) end
    MOCK.now = MOCK.now + math.ceil(seconds)
end

local function rec(n) return TALODDB.guild.guilds[KEY].recruits[n .. "-Mockrealm"] end
local function say(n, text) MOCK.FireEvent("CHAT_MSG_WHISPER", text, n .. "-Mockrealm") end
local function shown(ns) return ns.GuildUI.notice ~= nil and ns.GuildUI.notice:IsShown() end
local function label(ns) return ns.GuildUI.notice and ns.GuildUI.notice.label:GetText() or "" end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local function setup(names, iface)
    MOCK.SetGuild()
    local ns = boot(iface or 16001)
    for _, n in ipairs(names) do ns.Guild.Invite(n .. "-Mockrealm", { name = n, level = 5 }) end
    wait(6)
    return ns
end

local function rowFor(list, full)
    list._height = 400
    list:Draw()
    for _, r in ipairs(list.rows) do
        if r.item and r.item.full == full and r:IsShown() then return r end
    end
end

-- Each rule, with lines of our own.
scenarios.guild_autono_rules = function()
    local ns = boot(16001)
    local L = ns.Guild.NoLevel
    local cases = {
        -- 1. hidden / censored, 2. a question: never a no.
        { "|Hcensoredmessage:12|h[Click to view]|h", nil }, { "no?", nil }, { "nah, what guild is it?", nil },
        -- 3. anything that could be a yes.
        { "no problem inv", nil }, { "sorry was afk, yes please invite", nil }, { "count me in", nil },
        { "no worries, sure", nil }, { "i'm in", nil }, { "interested!", nil }, { "ok", nil }, { "inv", nil },
        { "go ahead", nil }, { "yeahh", nil },
        -- unsure: relevant.
        { "not sure", nil }, { "thank you for the invite", nil }, { "hello", nil }, { "", nil },
        { "for now im just leveling", nil }, { "no thanks, but my alt is free", nil }, { "stop", nil },
        -- 4. certain no: the whole line, or a strong phrase.
        { "nah im good", "no" }, { "No thanks!", "no" }, { "nope", "no" },
        { "Not interested.", "no" }, { "I already have a guild", "no" }, { "noo", "no" }, { "no ty :)", "no" },
        { "i dont want to join, sorry", "no" }, { "im good for now", "no" }, { "no no", "no" }, { "n", "no" },
        { "i'll pass", "no" }, { "im not interested sorry", "no" }, { "not looking for a guild", "no" },
        { "i'm not joining", "no" }, { "nah", "no" },
        -- 5. not now: soft.
        { "maybe later", "soft" }, { "not right now", "soft" }, { "too busy atm", "soft" },
        { "not on this character", "soft" }, { "not ready just yet", "soft" }, { "probably not", "soft" },
        -- thanks / thx / ty count for neither a yes nor a no.
        { "im good for now, thanks", "no" }, { "nah im good thx", "no" }, { "ty", nil },
        { "thank you for the invite", nil },
        -- a whole-line no with more after it: never certain.
        { "no thank you, maybe later", "soft" }, { "im not interested in pvp", "soft" },
    }
    for _, c in ipairs(cases) do
        local got = L(c[1])
        check(got == c[2], string.format("%q: %s, want %s", c[1], tostring(got), tostring(c[2])))
    end
    -- The conversation's labels.
    local r = { chat = { { t = 1, text = "nah im good" }, { t = 2, text = "maybe later" }, { t = 3, text = "no problem inv" } } }
    check(ns.Guild.LineKind(r, 1, "X") == "declined" and ns.Guild.LineKind(r, 2, "X") == "softno"
        and ns.Guild.LineKind(r, 3, "X") ~= "declined", "line kinds")
end

-- A clear no marks the player declined (auto): no notice, nothing sent,
-- shown apart from a no you marked, and one click on the row puts it back.
scenarios.guild_autono_marks = function()
    local ns = setup({ "Nah", "Later", "Keen", "Turn", "Inv", "Pane" })
    local G, UI = ns.Guild, ns.GuildUI
    check(rec("Nah").status == "asked", "asked: " .. tostring(rec("Nah").status))
    local w0, i0 = #MOCK.whispers, #MOCK.guildInvites
    say("Nah", "nah im good")
    local r = rec("Nah")
    check(r.status == "skipped" and G.AutoNo(r) and r.noFrom == "asked", "declined (auto): " .. tostring(r.status))
    check(UI.StatusOf(r)[1] == "declined (auto)", "shown apart: " .. tostring(UI.StatusOf(r)[1]))
    check(G.ReplyGroup(r) == "declined", "under Declined")
    check(not shown(ns), "no notice for a clear no")
    -- Soft no: no notice, nothing marked, can be asked again.
    wait(2)
    say("Later", "maybe later")
    check(rec("Later").status == "asked" and not rec("Later").saidNo, "soft no: nothing marked")
    check(G.LastReplyKind(rec("Later"), "Later-Mockrealm") == "softno", "soft no label")
    check(not shown(ns), "no notice for a soft no")
    -- A yes before: a later no is never auto.
    wait(2)
    say("Keen", "sure")
    check(shown(ns), "a yes raises the notice")
    wait(2)
    say("Keen", "no thanks")
    check(rec("Keen").status == "asked" and not rec("Keen").saidNo, "said yes before: never auto-declined")
    -- Invited (the game confirmed it): never auto.
    rec("Inv").status, rec("Inv").ack = "invited", true
    wait(2)
    say("Inv", "no thanks")
    check(rec("Inv").status == "invited" and not rec("Inv").saidNo, "invited: never auto-declined")
    -- Off: nothing marked.
    TALODDB.guildAutoNo = false
    wait(2)
    say("Turn", "not interested")
    check(rec("Turn").status == "asked" and not rec("Turn").saidNo, "setting off: not marked")
    TALODDB.guildAutoNo = true
    check(#MOCK.whispers == w0 and #MOCK.guildInvites == i0, "nothing sent")

    -- One click puts it back.
    UI.Show("invited")
    local v = UI.views.invited
    local rb = rowFor(v.list, "Nah-Mockrealm").rowButton
    check(rb and rb:IsShown() and rb.label:GetText() == "Not a no", "row button: Not a no")
    rb:Fire("OnClick", "LeftButton")
    r = rec("Nah")
    check(r.status == "asked" and r.saidNo == nil and not G.AutoNo(r), "put back: " .. tostring(r.status))
    -- A no you mark yourself is "said no", not auto; the pane's button undoes either.
    G.SaidNo("Nah-Mockrealm", true)
    check(UI.StatusOf(rec("Nah"))[1] == "said no" and not G.AutoNo(rec("Nah")), "marked by you: said no")
    G.SaidNo("Nah-Mockrealm", false)
    -- Turn's second line: not their first reply, never auto.
    say("Turn", "no thank you")
    check(not rec("Turn").saidNo, "Turn: a second line is never auto")
    say("Pane", "no thank you")
    check(G.AutoNo(rec("Pane")), "Pane: declined (auto) now")
    UI.state.chat = "Pane-Mockrealm"
    UI.Refresh()
    check(v.no:IsShown() and v.no.label:GetText() == "Not a no", "pane button: Not a no")
    v.no:Fire("OnClick", "LeftButton")
    check(rec("Pane").status == "asked" and rec("Pane").saidNo == nil, "pane: put back")
    check(#MOCK.whispers == w0 and #MOCK.guildInvites == i0, "still nothing sent")
end

-- Classic Era: a no while the delayed invite waits drops that invite.
scenarios.guild_autono_era = function()
    local ns = setup({ "Wait" }, 11509)
    local r = rec("Wait")
    local before = r.status
    say("Wait", "no thanks")
    if before == "inviting" or before == "asked" or before == "uninvited" then
        check(ns.Guild.AutoNo(rec("Wait")) and rec("Wait").status == "skipped", "Era: declined (auto) from " .. tostring(before))
        check(not ns.Guild.InviteReady("Wait-Mockrealm"), "the waiting invite is dropped")
    else
        check(not rec("Wait").saidNo, "Era: an invite went out (" .. tostring(before) .. "): never auto")
    end
    check(#MOCK.guildInvites == 0 or before == "invited", "no invite from the no")
end

-- Real replies (other players' words, never in the repository): run.py
-- --replies FILE hands them in as REPLY_SAMPLES; without it run.py skips this.
scenarios.guild_reply_samples = function()
    local ns = boot(16001)
    local rows = REPLY_SAMPLES or {}
    check(#rows > 0, "no samples")
    local WANT = { relevant = false, declined = "no", ["soft-no"] = "soft" }
    local joinedNo, wrong, surer = 0, {}, {}
    for i = 1, #rows do
        local row = rows[i]
        local got = ns.Guild.NoLevel(row.text)
        if row.status == "joined" and got ~= nil then joinedNo = joinedNo + 1 end
        local want = WANT[row.expect]
        if want ~= nil and (got or false) ~= want then
            -- Less sure than the expected class (a no now soft or relevant) is
            -- the safe side: only noted. Surer than expected fails.
            local safer = want == "no" or (want == "soft" and got == nil)
            local list = safer and surer or wrong
            list[#list + 1] = i .. ": " .. tostring(got) .. " want " .. row.expect
        end
    end
    if #surer > 0 then print("NOTE less sure than expected (safe side): " .. table.concat(surer, "; ")) end
    check(joinedNo == 0, joinedNo .. " joined players' replies taken for a no")
    check(#wrong == 0, "surer than the expected class: " .. table.concat(wrong, "; "))
end

-- Very sure before a no: a line that sounds like a yes is never a no, and a
-- strong no phrase with more after it ("but ...") is at most a soft no.
scenarios.guild_autono_yes_never_no = function()
    local ns = boot(16001)
    local G = ns.Guild
    for _, s in ipairs({ "i have a guild but id like to join yours", "i have a guild but its dead, please invite",
        "already in a guild, why not", "already in a guild but sounds good", "no thanks needed, sign me up",
        "already have a guild but will join", "already in a guild but of course", "no thank you for asking, lets go",
        "already in a guild but would like to switch", "not interested in raiding but sounds good",
        "im good, inv" }) do
        check(G.NoLevel(s) == nil, string.format("%q is no no: %s", s, tostring(G.NoLevel(s))))
        local r = { chat = { { t = 1, text = s } } }
        local k = G.LineKind(r, 1, "X")
        check(k ~= "declined" and k ~= "softno", string.format("%q kind %s", s, tostring(k)))
    end
    -- A strong phrase with more after it: never certain.
    for _, s in ipairs({ "no thank you, maybe later", "i have a guild for now", "not interested in that guild" }) do
        check(G.NoLevel(s) ~= "no", string.format("%q not certain: %s", s, tostring(G.NoLevel(s))))
    end
    -- Whole-line no's stay certain.
    for _, s in ipairs({ "no thanks", "sorry, i already have a guild", "im not interested sorry", "no thank you",
        "nah im already in a guild", "i dont want to join" }) do
        check(G.NoLevel(s) == "no", string.format("%q certain: %s", s, tostring(G.NoLevel(s))))
    end
end

-- Only their first reply to your opener, with nothing typed by you since,
-- is ever marked: a "nope" to your follow-up question stays a reply.
scenarios.guild_autono_first_reply_only = function()
    local ns = setup({ "Asker", "Chatty" })
    say("Asker", "what kind of guild is it?")
    wait(2)
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", "Casual levelling guild, all welcome. Anything else?", "Asker-Mockrealm")
    wait(2)
    say("Asker", "nope im good")
    check(rec("Asker").status == "asked" and not rec("Asker").saidNo, "answer to your question: never auto: "
        .. tostring(rec("Asker").status))
    -- A second line of theirs: not the first reply.
    say("Chatty", "hey there")
    wait(2)
    say("Chatty", "no thanks")
    check(rec("Chatty").status == "asked" and not rec("Chatty").saidNo, "not their first reply: never auto")
end

-- An opener whose last question asks whether they want to join (the
-- default "Want an invite?"): a bare "no" is a clear no. Any other question
-- ("Are you in a guild?"): a bare "no" may mean yes, so it stays a reply.
scenarios.guild_autono_default_opener_bare_no = function()
    local ns = setup({ "Nono", "Nope", "Shout", "Typed" })
    local r = rec("Nono")
    check(r.whisper and r.whisper:find("Want an invite?", 1, true), "the default opener: " .. tostring(r.whisper))
    say("Nono", "no")
    check(ns.Guild.AutoNo(rec("Nono")), "no: declined (auto)")
    say("Nope", "nope")
    check(ns.Guild.AutoNo(rec("Nope")), "nope: declined (auto)")
    say("Shout", "NOOOO")
    check(ns.Guild.AutoNo(rec("Shout")), "NOOOO: declined (auto)")
    -- You typed something after the opener: never auto.
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", "We raid on weekends too.", "Typed-Mockrealm")
    wait(2)
    say("Typed", "no")
    check(not rec("Typed").saidNo, "after a line of yours: never auto")
end

scenarios.guild_autono_last_question = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    TALODDB.guildMessages = { "Hi {name}, are you in a guild? Want to join ours?" }
    ns.Guild.Invite("Join-Mockrealm", { name = "Join", level = 5 })
    wait(6)
    say("Join", "no")
    check(ns.Guild.AutoNo(rec("Join")), "last question asks to join: declined (auto)")
    TALODDB.guildMessages = { "Hi {name}, we are recruiting, want an invite? Are you in a guild already?" }
    ns.Guild.Invite("Other-Mockrealm", { name = "Other", level = 5 })
    wait(6)
    say("Other", "no")
    check(not rec("Other").saidNo, "last question is another one: a reply")
end

-- An opener that asks something else: a bare "no" may answer it positively.
scenarios.guild_autono_question_opener = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    TALODDB.guildMessages = { "Hi {name}, are you in a guild?" }
    for _, n in ipairs({ "Bare", "Plain", "Full" }) do ns.Guild.Invite(n .. "-Mockrealm", { name = n, level = 5 }) end
    wait(6)
    local r = rec("Bare")
    local mine = 0
    for _, l in ipairs(r.chat or {}) do if l.me then mine = mine + 1 end end
    check(mine == 1 and r.whisper and r.whisper:find("guild?", 1, true), "the opener asks: " .. tostring(r.whisper))
    say("Bare", "no")
    check(rec("Bare").status == "asked" and not rec("Bare").saidNo, "bare no to a question: never auto")
    say("Plain", "nope")
    check(not rec("Plain").saidNo, "bare nope to a question: never auto")
    say("Full", "not interested")
    check(ns.Guild.AutoNo(rec("Full")), "a clear no still marks")
end

-- A change of mind after an auto no: the mark goes, the notice counts it.
scenarios.guild_autono_change_mind = function()
    local ns = setup({ "Flip" })
    local G = ns.Guild
    local t0 = rec("Flip").t
    say("Flip", "nah im good")
    check(G.AutoNo(rec("Flip")), "marked declined (auto)")
    check(not shown(ns), "no notice for the no")
    wait(2)
    say("Flip", "wait actually yes please invite me")
    local r = rec("Flip")
    check(r.status == "asked" and r.saidNo == nil and not G.AutoNo(r), "back to asked: " .. tostring(r.status))
    check(r.t == t0, "the old time is back")
    check(G.ReplySummary().total >= 1, "the notice counts it")
    check(shown(ns), "the notice shows")
    -- A no you mark yourself is yours: a later line leaves it.
    G.SaidNo("Flip-Mockrealm", true)
    wait(2)
    say("Flip", "please?")
    check(rec("Flip").saidNo and not G.AutoNo(rec("Flip")), "your own no stays")
end

-- "Not a no" is an exact undo: status and time come back.
scenarios.guild_autono_undo_exact = function()
    local ns = setup({ "Back" })
    local r = rec("Back")
    local t0, s0 = r.t, r.status
    wait(30)
    say("Back", "not interested")
    check(ns.Guild.AutoNo(r) and r.t ~= t0, "marked")
    wait(30)
    ns.Guild.SaidNo("Back-Mockrealm", false)
    check(r.status == s0 and r.t == t0 and r.saidNo == nil and r.noT == nil, "exact undo: " .. tostring(r.status)
        .. " t " .. tostring(r.t) .. " want " .. tostring(t0))
end

-- A yes earlier in the talk, then your opener sent again and a clear "no
-- thanks": never marked declined by itself (Guild.YesForNo on their earlier
-- lines, for a yes the invite rule does not catch: "sure thing but later").
scenarios.guild_autono_earlier_yes_kept = function()
    local ns = setup({ "Keen", "Cool" })
    local G = ns.Guild
    local r = rec("Keen")
    check(type(r.whisper) == "string" and r.whisper ~= "", "opener sent: " .. tostring(r.whisper))
    say("Keen", "sure thing but later")
    check(G.LineKind(r, #r.chat, "Keen-Mockrealm") ~= "invite", "a yes the invite rule does not catch")
    MOCK.now = MOCK.now + 901   -- past the echo guard (ECHO_SECONDS)
    wait(1)
    -- Your opener again (its echo, past the echo guard), then a clear no.
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", r.whisper, "Keen-Mockrealm")
    wait(2)
    check(#r.chat == 3 and r.chat[3].me, "the opener is in the talk again: " .. #r.chat)
    say("Keen", "no thanks")
    check(not rec("Keen").saidNo and rec("Keen").status ~= "declined",
        "an earlier yes keeps it a reply: " .. tostring(rec("Keen").status) .. " " .. tostring(rec("Keen").saidNo))
    -- The same talk without the yes is a clear no (the rule itself is on).
    local c = rec("Cool")
    say("Cool", "hello there")
    MOCK.now = MOCK.now + 901   -- past the echo guard (ECHO_SECONDS)
    wait(1)
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", c.whisper, "Cool-Mockrealm")
    wait(2)
    say("Cool", "no thanks")
    check(rec("Cool").saidNo or rec("Cool").status == "declined", "without it: declined: " .. tostring(rec("Cool").status))
end
