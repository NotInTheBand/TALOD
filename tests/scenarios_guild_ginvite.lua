-- The /ginvite copy step shows the conversation (GuildUI.CopyInvite): every
-- place that opens it (the Invited row's /ginvite button, the conversation's
-- Copy /ginvite, /talod guild invite for a player already whispered) also
-- shows what you sent and what they answered: the last lines in the copy box,
-- and out of combat Recruit > Invited with that player selected. No reply is
-- said plainly; a yes-word is a guess and never does anything; nothing is
-- sent, and the game's chat box is never opened or filled.
local scenarios, T = ...
local check, boot, slash, plateAdd = T.check, T.boot, T.slash, T.plateAdd

local KEY = "Brave Souls-Mockrealm"

local function wait(seconds)
    for _ = 1, math.ceil(seconds / 0.5) do MOCK.Tick(0.5) end
end

local function data() return TALODDB.guild.guilds[KEY] end
local function sent() return #MOCK.whispers, #MOCK.guildInvites end

-- Every chat-box function the game has (and any the mock or the client
-- defines with those prefixes) counts its calls; the chat filters are not
-- the chat box and stay as they are.
local CHAT_BOX = { "ChatFrame_OpenChat", "ChatFrame_SendTell", "ChatFrame_ReplyTell", "ChatFrame_ReplyTell2",
    "ChatEdit_ActivateChat", "ChatEdit_DeactivateChat", "ChatEdit_InsertLink", "ChatEdit_GetActiveWindow",
    "ChatEdit_GetLastActiveWindow", "ChatEdit_ChooseBoxForSend", "ChatEdit_FocusActiveWindow", "ChatEdit_SendText",
    "ChatEdit_ParseText", "ChatEdit_UpdateHeader", "ChatEdit_OnEnterPressed" }
local function spyChatBox()
    local calls = {}
    local function spy(name)
        return function() calls[#calls + 1] = name end
    end
    for _, name in ipairs(CHAT_BOX) do _G[name] = spy(name) end
    for name, v in pairs(_G) do
        if type(name) == "string" and type(v) == "function" and (name:find("^ChatFrame") or name:find("^ChatEdit"))
            and not name:find("MessageEventFilter") then
            _G[name] = spy(name)
        end
    end
    -- The edit boxes themselves: any method call is a touch.
    local function box(name)
        return setmetatable({}, { __index = function(_, method) return spy(name .. ":" .. method) end })
    end
    ChatFrame1EditBox = box("ChatFrame1EditBox")
    DEFAULT_CHAT_FRAME = DEFAULT_CHAT_FRAME or {}
    DEFAULT_CHAT_FRAME.editBox = box("DEFAULT_CHAT_FRAME.editBox")
    return calls
end

-- Alpha (no reply), Gamma (a yes), Beta (a question), Delta ("not sure"):
-- each whispered once, the game's echo of each opener in the conversation.
local function setup(iface, opts)
    opts = opts or {}
    MOCK.SetGuild()
    local ns = boot(iface, { db = { classicLook = opts.classic or nil } })
    MOCK.cvars.nameplateShowFriends = "1"
    local names = { "Alpha", "Beta", "Gamma", "Delta" }
    for i, n in ipairs(names) do
        plateAdd("nameplate" .. i, MOCK.Friend({ name = n, guid = "Player-1-" .. n, level = 12 }))
    end
    wait(6)
    for _, n in ipairs(names) do
        check(ns.Guild.Invite(n .. "-Mockrealm"), "whispered " .. n)
        wait(2)
    end
    for _, w in ipairs(MOCK.whispers) do
        MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", w.text, w.target .. "-Mockrealm")
    end
    -- People take a moment to answer (a reply within a second is an auto-reply).
    wait(3)
    MOCK.FireEvent("CHAT_MSG_WHISPER", "yes please, inv me", "Gamma-Mockrealm")
    MOCK.FireEvent("CHAT_MSG_WHISPER", "who are you guys?", "Beta-Mockrealm")
    MOCK.FireEvent("CHAT_MSG_WHISPER", "not sure, maybe", "Delta-Mockrealm")
    wait(1)
    return ns
end

local function rowFor(list, full)
    list._height = 400
    list:Draw()
    for _, r in ipairs(list.rows) do
        if r.item and r.item.full == full and r:IsShown() then return r end
    end
end

-- The lines the conversation pane holds now (drawn again).
local function paneLines(ns)
    local v = ns.GuildUI.views.invited
    local lines = {}
    v.msgs.AddMessage = function(_, text) lines[#lines + 1] = text end
    v.msgs.Clear = function() lines = {} end
    v.shown = nil
    ns.GuildUI.Refresh()
    return table.concat(lines, "\n")
end

local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local function onInvited(ns, full)
    local UI = ns.GuildUI
    return ns.RecruitUI.IsShown() and UI.state.view == "invited" and UI.state.chat == full
end

-- Forever, one look: each entry point brings up that player's conversation.
local function entryPoints(classic)
    local calls = spyChatBox()
    local ns = setup(16001, { classic = classic })
    local G, UI = ns.Guild, ns.GuildUI
    check(G.WhisperFirst, "Forever")
    check((TALODDB.classicLook == true) == classic, "the look asked for")
    local w0, i0 = sent()

    -- 1. The Invited row's /ginvite button, with another player selected.
    UI.Show("invited")
    local v = UI.views.invited
    rowFor(v.list, "Alpha-Mockrealm"):Fire("OnClick", "LeftButton")
    check(UI.state.chat == "Alpha-Mockrealm", "Alpha selected")
    MOCK.popup, MOCK.popupData, MOCK.popupShown = nil, nil, nil
    local rb = rowFor(v.list, "Gamma-Mockrealm").rowButton
    check(rb and rb:IsShown() and rb.label:GetText() == "/ginvite", "Gamma's row button: /ginvite")
    rb:Fire("OnClick", "LeftButton")
    check(MOCK.popup == "TALOD_COPY" and MOCK.popupData == "/ginvite Gamma", "copy box with the command only: " .. tostring(MOCK.popupData))
    check(onInvited(ns, "Gamma-Mockrealm"), "Invited shows Gamma's conversation")
    local shown = MOCK.popupShown
    check(has(shown, "Ctrl+C copies the invite command"), "the copy line stays: " .. tostring(shown))
    check(has(shown, "Your whispers with Gamma") and has(shown, "You|r: ") and has(shown, "yes please, inv me"),
        "the conversation under it: " .. tostring(shown))
    check(has(shown, "sounds like a yes: a guess"), "the yes-word marked as a guess")
    check(not has(shown, "No reply"), "Gamma replied")
    local pane = paneLines(ns)
    check(has(pane, "yes please, inv me") and has(pane, "sounds like a yes: a guess"), "the pane marks the guess too: " .. pane)

    -- 2. The conversation's Copy /ginvite (Alpha: no reply yet).
    rowFor(v.list, "Alpha-Mockrealm"):Fire("OnClick", "LeftButton")
    MOCK.popup, MOCK.popupShown = nil, nil
    check(v.copyInvite and v.typed:IsShown(), "typed-invite box for Alpha")
    v.copyInvite:Fire("OnClick", "LeftButton")
    check(MOCK.popupData == "/ginvite Alpha" and onInvited(ns, "Alpha-Mockrealm"), "Copy /ginvite: Alpha's conversation")
    local unknown = ns.Style.HEX.unknown
    check(has(MOCK.popupShown, unknown .. "No reply from Alpha yet.|r"), "no reply, in the unknown tone: " .. tostring(MOCK.popupShown))
    check(has(MOCK.popupShown, "Your whispers with Alpha") and not has(MOCK.popupShown, "a guess"), "Alpha's opener, no guess")
    pane = paneLines(ns)
    check(has(pane, unknown .. "No reply from Alpha yet.|r"), "the pane says no reply: " .. pane)

    -- 3. /talod guild invite for a player already whispered, from another page.
    ns.Nav.Go("members")
    check(not ns.RecruitUI.IsShown(), "Recruit closed")
    MOCK.popup, MOCK.popupShown = nil, nil
    slash("guild invite Beta")
    check(MOCK.popupData == "/ginvite Beta" and onInvited(ns, "Beta-Mockrealm"), "the command: Beta's conversation on Invited")
    check(has(MOCK.popupShown, "who are you guys?") and not has(MOCK.popupShown, "a guess") and not has(MOCK.popupShown, "No reply"),
        "Beta's question, no guess: " .. tostring(MOCK.popupShown))
    -- "not sure" has a yes-word and a no-word: no mark.
    slash("guild invite Delta")
    check(onInvited(ns, "Delta-Mockrealm") and has(MOCK.popupShown, "not sure, maybe") and not has(MOCK.popupShown, "a guess"),
        "Delta: no guess for \"not sure\"")

    -- A words search that leaves the player out is cleared.
    UI.state.replyWords = "who are"
    UI.Refresh()
    check(UI.state.chat == "Beta-Mockrealm", "the search keeps Beta only")
    UI.CopyInvite("Gamma-Mockrealm")
    check(onInvited(ns, "Gamma-Mockrealm") and UI.state.replyWords == "", "search cleared so Gamma shows")

    -- Nothing sent, nothing invited, every player still asked; no chat box.
    local w1, i1 = sent()
    check(w1 == w0 and i1 == i0 and i1 == 0, "copy steps send nothing")
    for _, n in ipairs({ "Alpha", "Beta", "Gamma", "Delta" }) do
        check(data().recruits[n .. "-Mockrealm"].status == "asked", n .. " still asked")
    end
    check(#calls == 0, "chat box untouched: " .. table.concat(calls, ","))
end

scenarios.guild_ginvite_entry_points = function() entryPoints(false) end
scenarios.guild_ginvite_entry_points_classic = function() entryPoints(true) end

-- Next whisper, the recruit key and a Find row whisper new players; they open
-- no copy step and no conversation (there is nothing to type yet).
scenarios.guild_ginvite_whisper_steps = function()
    local calls = spyChatBox()
    MOCK.SetGuild()
    local ns = boot(16001)
    MOCK.cvars.nameplateShowFriends = "1"
    for i, n in ipairs({ "Eps", "Zeta", "Eta" }) do
        plateAdd("nameplate" .. i, MOCK.Friend({ name = n, guid = "Player-1-" .. n, level = 12 }))
    end
    wait(6)
    local UI = ns.GuildUI
    UI.Show("recruit")
    local find = UI.views.recruit
    MOCK.popup = nil
    find.nextStep:Fire("OnClick", "LeftButton")
    wait(2)
    ns.Guild.RecruitStep("bind")
    wait(2)
    local last
    for _, c in ipairs(ns.Guild.Candidates()) do last = c.full end
    check(last, "one left on Find")
    rowFor(find.list, last).rowButton:Fire("OnClick", "LeftButton")
    wait(2)
    check(#MOCK.whispers == 3 and #MOCK.guildInvites == 0, "three whispers")
    check(MOCK.popup == nil and UI.state.view == "recruit", "no copy step, Find stays")
    -- A yes from one of them opens nothing by itself (no event acts).
    ns.Nav.Go("members")
    MOCK.FireEvent("CHAT_MSG_WHISPER", "yes", "Eps-Mockrealm")
    wait(30)
    check(MOCK.popup == nil and not ns.RecruitUI.IsShown(), "a reply opens no copy box and no page")
    check(data().recruits["Eps-Mockrealm"].status == "asked", "and invites nobody")
    check(#calls == 0, "chat box untouched: " .. table.concat(calls, ","))
end

-- In combat no page opens: the copy box alone carries the lines.
scenarios.guild_ginvite_combat = function()
    local calls = spyChatBox()
    local ns = setup(16001)
    local UI = ns.GuildUI
    ns.Nav.Go("members")
    UI.state.chat = nil
    MOCK.lockdown = true
    MOCK.units.player.combat = true
    slash("guild invite Gamma")
    check(MOCK.popupData == "/ginvite Gamma" and has(MOCK.popupShown, "yes please, inv me"), "copy box with the lines")
    check(not ns.RecruitUI.IsShown() and UI.state.chat == nil, "no page in combat")
    -- The row button in combat (page already open): no selection change either.
    MOCK.lockdown, MOCK.units.player.combat = false, false
    UI.Show("invited")
    local v = UI.views.invited
    rowFor(v.list, "Alpha-Mockrealm"):Fire("OnClick", "LeftButton")
    MOCK.units.player.combat = true
    local rb = rowFor(v.list, "Gamma-Mockrealm").rowButton
    rb:Fire("OnClick", "LeftButton")
    check(MOCK.popupData == "/ginvite Gamma" and UI.state.chat == "Alpha-Mockrealm", "combat: lines in the box, selection left alone")
    MOCK.units.player.combat = false
    rb = rowFor(v.list, "Gamma-Mockrealm").rowButton
    rb:Fire("OnClick", "LeftButton")
    check(UI.state.chat == "Gamma-Mockrealm", "out of combat: selected")
    check(#MOCK.guildInvites == 0 and #calls == 0, "nothing invited, chat box untouched")
end

-- Classic Era has no copy step (invites go from a click); the shared pieces
-- still work there and the command still invites.
scenarios.guild_ginvite_era = function()
    local calls = spyChatBox()
    local ns = setup(11509)
    local G, UI = ns.Guild, ns.GuildUI
    check(not G.WhisperFirst, "Era")
    UI.Show("invited")
    local v = UI.views.invited
    local rb = rowFor(v.list, "Gamma-Mockrealm").rowButton
    check(not (rb and rb:IsShown() and rb.label:GetText() == "/ginvite"), "no /ginvite button on Era")
    rowFor(v.list, "Gamma-Mockrealm"):Fire("OnClick", "LeftButton")
    local pane = paneLines(ns)
    check(has(pane, "yes please, inv me") and has(pane, "sounds like a yes: a guess"), "the guess in the pane on Era too")
    check(not has(pane, "No reply"), "no typed-invite line on Era")
    -- The helper works on Era if called.
    ns.Nav.Go("members")
    MOCK.popup = nil
    check(UI.CopyInvite("Alpha-Mockrealm"), "copy step")
    check(onInvited(ns, "Alpha-Mockrealm") and has(MOCK.popupShown, "No reply from Alpha yet"), "Era: Alpha's conversation")
    check(#calls == 0, "chat box untouched")
end

-- The guess: common yes-words, whole words only, nothing with a no-word.
scenarios.guild_ginvite_yes_words = function()
    local ns = boot(16001)
    local yes = ns.GuildUI.SoundsLikeYes
    for _, s in ipairs({ "yes", "Yeah sure!", "ok", "inv pls", "y", "sounds good", "why not", "please invite me", "OK!!" }) do
        check(yes(s), "yes: " .. s)
    end
    for _, s in ipairs({ "no", "no thanks", "not sure", "maybe later", "who are you", "yesterday", "okayish?", "I'm busy",
        "already in a guild", "nah", "", nil, 5 }) do
        check(not yes(s), "not marked: " .. tostring(s))
    end
    -- Other copy boxes are unchanged: the line formats with nothing under it.
    ns.Utils.Copy("Send Coin", "name")
    check(MOCK.popupShown == "Ctrl+C copies the name, Escape closes.", "plain copy box: " .. tostring(MOCK.popupShown))
end

-- /talod guild invite for a player asked whose message has not gone out
-- (queued, or dropped by the throttle): no copy step and nothing sent; once
-- it went out, the copy step opens.
scenarios.guild_ginvite_slash_unsent = function()
    local calls = spyChatBox()
    MOCK.SetGuild()
    local ns = boot(16001)
    local G = ns.Guild
    G.Invite("Late-Mockrealm", { name = "Late", level = 5 })
    local r = data().recruits["Late-Mockrealm"]
    r.unsent = r.unsent or r.whisper
    r.whisper = nil
    local w0, i0 = sent()
    MOCK.popup, MOCK.popupData, MOCK.popupShown = nil, nil, nil
    slash("guild invite Late")
    local w1, i1 = sent()
    check(MOCK.popup == nil and MOCK.popupData == nil, "no /ginvite before the message went out")
    check(w1 == w0 and i1 == i0, "nothing sent: " .. (w1 - w0) .. " whispers")
    -- The message goes out: the same command now opens the copy step.
    r.whisper, r.unsent = r.unsent, nil
    slash("guild invite Late")
    check(MOCK.popupData == "/ginvite Late", "after it went out: the copy step")
    wait(3)
    check(#MOCK.guildInvites == 0 and #calls == 0, "nothing invited, chat box untouched")
end
