-- Whisper delivery: the game's echo of a whisper (CHAT_MSG_WHISPER_INFORM)
-- is the only proof it went out. An echoed opener marks the recruit sent
-- (r.sentOk = when), a typed reply's line gets ok = true; no echo within the
-- Outbox's wait reads "not confirmed", never sent. "Not found" and "ignoring
-- you" stay as they were. Settled records keep the mark in their cold string
-- (sentOk appended last, so older versions still read the string).
-- Made-up names and lines only.
local scenarios, T = ...
local check, boot = T.check, T.boot

local KEY = "Brave Souls-Mockrealm"
local FULL = "Newbie-Mockrealm"

local function wait(seconds)
    for _ = 1, math.ceil(seconds / 0.5) do MOCK.Tick(0.5) end
    MOCK.now = MOCK.now + math.ceil(seconds)
end

local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local function setup(iface)
    MOCK.SetGuild()
    local ns = boot(iface or 16001)
    ns.Guild.Invite(FULL, { name = "Newbie", level = 5 })
    wait(2)
    return ns
end

local function rowFor(list, full)
    list._height = 400
    list:Draw()
    for _, r in ipairs(list.rows) do
        if r.item and r.item.full == full and r:IsShown() then return r end
    end
end

-- The Invited row's text and tooltip, and the conversation's lines.
local function shown(ns, full)
    full = full or FULL
    local UI = ns.GuildUI
    UI.Show("invited")
    local v = UI.views.invited
    UI.state.chat = full
    local lines = {}
    v.msgs.AddMessage = function(_, t) lines[#lines + 1] = t end
    v.msgs.Clear = function() lines = {} end
    v.shown = nil
    UI.Refresh()
    local row = rowFor(v.list, full)
    local tip
    local real = ns.Tooltip.Text
    ns.Tooltip.Text = function(_, l) tip = table.concat(l, "\n") end
    if row then row:GetScript("OnEnter")(row) end
    ns.Tooltip.Text = real
    return row and row.item and row.item.text or "", tip or "", table.concat(lines, "\n")
end

scenarios.guild_delivery_echo_confirms = function()
    local ns = setup()
    local G = ns.Guild
    local r = G.Recruit(FULL)
    check(#MOCK.whispers == 1 and r.whisper == MOCK.whispers[1].text, "the opener went out")
    check(r.sentOk == nil and G.Delivery(r) == "sending", "no echo yet: sending, not sent: " .. tostring(G.Delivery(r)))

    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", MOCK.whispers[1].text, FULL)
    r = G.Recruit(FULL)
    check(type(r.sentOk) == "number", "the echo marks the opener sent: " .. tostring(r.sentOk))
    local state, at = G.Delivery(r)
    check(state == "sent" and at == r.sentOk, "Delivery: sent at the echo: " .. tostring(state))
    local opener = r.chat[1]
    check(opener and opener.me and G.LineDelivery(r, opener) == "sent", "the opener line reads sent")

    -- A typed reply: its line comes from the echo, marked ok.
    check(G.Reply(FULL, "welcome aboard!"), "reply sent")
    check(G.Outgoing(FULL)[1].state == "sending", "sending until the echo")
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", "welcome aboard!", FULL)
    local line = r.chat[#r.chat]
    check(line.text == "welcome aboard!" and line.ok == true, "the typed reply's line: ok = true")
    check(G.LineDelivery(r, line) == "sent" and #G.Outgoing(FULL) == 0, "reads sent")

    local text, tip, conv = shown(ns)
    check(has(text, "sent"), "Invited row: sent: " .. text)
    check(not has(text, "not confirmed"), "not 'not confirmed'")
    check(has(tip, "sent") and has(tip, date("%b %d %H:%M", r.sentOk)), "tooltip: sent, with the time: " .. tip)
    check(has(conv, "welcome aboard!") and select(2, conv:gsub("sent", "")) >= 2, "conversation: both lines sent: " .. conv)
end

scenarios.guild_delivery_no_echo = function()
    local ns = setup()
    local G = ns.Guild
    local r = G.Recruit(FULL)
    check(G.Delivery(r) == "sending", "within the wait: sending")
    wait(31)
    r = G.Recruit(FULL)
    check(r.sentOk == nil and G.Delivery(r) == "unconfirmed", "no echo: not confirmed: " .. tostring(G.Delivery(r)))
    check(G.LineDelivery(r, r.chat[1]) == "unconfirmed", "the opener line too")

    -- A typed reply never echoed.
    check(G.Reply(FULL, "still there?"), "reply sent")
    check(G.Outgoing(FULL)[1].state == "sending", "sending at first")
    wait(31)
    check(G.Outgoing(FULL)[1].state == "unconfirmed", "no echo: not confirmed: " .. G.Outgoing(FULL)[1].state)

    local text, tip, conv = shown(ns)
    check(has(text, "not confirmed") and not has(text, "|TInterface"), "Invited row: not confirmed, no check mark: " .. text)
    check(has(tip, "not confirmed") and has(tip, date("%b %d %H:%M", r.chat[1].t)), "tooltip: not confirmed, with the time sent: " .. tip)
    check(has(conv, "not confirmed") and has(conv, "still there?"), "conversation: not confirmed: " .. conv)
    -- In the unknown tone, never the good one.
    check(has(text, ns.ColorCode("unknown") .. "not confirmed"), "unknown tone")
end

scenarios.guild_delivery_notfound_ignoring_unchanged = function()
    local ns = setup()
    local G = ns.Guild
    local r = G.Recruit(FULL)
    check(G.Reply(FULL, "you there?"), "reply sent")
    MOCK.FireEvent("CHAT_MSG_SYSTEM", "No player named 'Newbie' is currently playing.")
    check(G.Outgoing(FULL)[1].state == "notfound", "offline marked")
    wait(31)
    check(G.Outgoing(FULL)[1].state == "notfound", "still not found after the wait (not 'not confirmed')")
    check(r.sentOk == nil, "nothing marked sent")

    MOCK.Tick(2)
    check(G.Reply(FULL, "hello?"), "reply sent")
    MOCK.FireEvent("CHAT_MSG_IGNORED", "", "Newbie")
    local out = G.Outgoing(FULL)
    check(out[#out].state == "ignoring" and G.Recruit(FULL).ignoring ~= nil, "ignoring marked and kept")
    local text = shown(ns)
    check(has(text, "ignores you") and not has(text, "sent") and not has(text, "not confirmed"), "row: ignores you only: " .. text)
end

-- The new field in a cold string, the old layout still read.
scenarios.guild_delivery_cold_pack = function()
    local ns = boot(11509)
    MOCK.SetGuild()
    local G = ns.Guild
    local g = G.Data()
    local now = MOCK.now
    local t = now - 10 * 86400
    local function rec(extra)
        local r = { status = "declined", t = t, invited = t, by = "Me-Mockrealm", level = 22, classFile = "HUNTER",
            whisper = "hi there", echo = "hi there", echoT = t,
            chat = { { t = t, me = true, text = "hi there", c = 1 }, { t = t + 60, me = true, text = "ok", c = 1, ok = true } } }
        for k, v in pairs(extra or {}) do r[k] = v end
        return r
    end
    g.recruits["Sent-Mockrealm"] = rec({ sentOk = t + 1 })
    g.recruits["Plain-Mockrealm"] = rec({ chat = { { t = t, me = true, text = "hi there", c = 1 } } })
    check(G.PackAll(g, now) == 2, "both packed")
    local s, p = g.cold["Sent-Mockrealm"], g.cold["Plain-Mockrealm"]
    check(type(s) == "string" and type(p) == "string", "cold strings")
    local function count(x) return select(2, x:gsub("|", "")) + 1 end
    local n = #G.COLD_FIELDS
    check(G.COLD_FIELDS[n] == "sentOk", "sentOk is the last field")
    check(count(s) == n, "with the mark: every field: " .. count(s))
    check(count(p) == n - 1, "without it: the old layout, byte for byte: " .. count(p))
    local r = G.Recruit("Sent-Mockrealm")
    check(r.sentOk == t + 1 and r.chat[2].ok == true and r.chat[1].ok == nil, "read back: sentOk and the line's ok")
    check(G.Delivery(r) == "sent" and G.LineDelivery(r, r.chat[2]) == "sent", "reads sent")
    check(G.Recruit("Plain-Mockrealm").sentOk == nil and G.Delivery(G.Recruit("Plain-Mockrealm")) == nil,
        "the old layout, sent before tracking: no mark, no tag")
    -- What an older version reads: the first n - 1 fields as before, the
    -- chat lines' first four parts.
    local f = {}
    for x in (s .. "|"):gmatch("([^|]*)|") do f[#f + 1] = x end
    check(ns.Store.UnpackValue(f[1]) == "declined" and ns.Store.UnpackValue(f[5]) == 22, "the old fields in place")
    check(f[n - 1]:sub(1, 1) == "#" and f[n - 1]:find("n" .. (t + 60) .. ";T;", 1, true), "the chat field in place: " .. f[n - 1])
    -- A write makes it live with the mark; packing again keeps it.
    r.zone = "Ironforge"
    check(not G.IsCold("Sent-Mockrealm") and g.recruits["Sent-Mockrealm"].sentOk == t + 1, "live with the mark")
    local again = G.PackRecruit(g.recruits["Sent-Mockrealm"], g)
    check(again and count(again) == n, "packs again with the mark")
end

-- Whispers sent before delivery was tracked here (g.sentSince, written once)
-- show no tag: no echo on record says nothing. After it: sent on the echo,
-- not confirmed without one.
scenarios.guild_delivery_before_tracking = function()
    local ns = setup()
    local G = ns.Guild
    local g = G.Data()
    local since = g.sentSince
    check(type(since) == "number" and since <= MOCK.now, "tracking start written: " .. tostring(since))
    local t = since - 3600
    g.recruits["Oldie-Mockrealm"] = { status = "asked", t = t, invited = t, by = "Tester-Mockrealm", level = 9,
        whisper = "hi from before", echo = "hi from before", echoT = t,
        chat = { { t = t, me = true, text = "hi from before", c = 1 }, { t = t + 60, me = true, text = "typed before", c = 1 } } }
    local old = G.Recruit("Oldie-Mockrealm")
    check(G.Delivery(old) == nil, "pre-tracking opener: no state: " .. tostring(G.Delivery(old)))
    check(G.LineDelivery(old, old.chat[1]) == nil and G.LineDelivery(old, old.chat[2]) == nil, "pre-tracking lines: none")
    local text, tip, conv = shown(ns, "Oldie-Mockrealm")
    check(not has(text, "sent") and not has(text, "not confirmed"), "row: no tag: " .. text)
    check(not has(tip, "not confirmed") and not has(tip, "Whisper sent"), "tooltip: no delivery line: " .. tip)
    check(not has(conv, "not confirmed") and not has(conv, "sending"), "conversation: no tag: " .. conv)

    -- After it: the setup's opener, no echo, not confirmed once the wait is over.
    wait(31)
    check(G.Data().sentSince == since, "written once, never moved")
    local r = G.Recruit(FULL)
    check(G.Delivery(r) == "unconfirmed", "post-tracking, no echo: not confirmed: " .. tostring(G.Delivery(r)))
    text = shown(ns)
    check(has(text, "not confirmed"), "row: not confirmed: " .. text)
    -- And with the echo (a late one still counts): sent.
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", MOCK.whispers[1].text, FULL)
    r = G.Recruit(FULL)
    check(G.Delivery(r) == "sent", "post-tracking, echoed: sent: " .. tostring(G.Delivery(r)))
    text = shown(ns)
    check(has(text, "sent") and not has(text, "not confirmed"), "row: sent: " .. text)
end

-- An echoed opener, then a new one to the same player eight days later that
-- the game never echoes: the old echo does not make the new one "sent".
scenarios.guild_delivery_reask_not_sent = function()
    local ns = setup()
    local G = ns.Guild
    MOCK.FireEvent("CHAT_MSG_WHISPER_INFORM", MOCK.whispers[1].text, FULL)
    check(G.Delivery(G.Recruit(FULL)) == "sent", "the first opener: sent")
    MOCK.now = MOCK.now + 8 * 86400
    wait(12)        -- past the Outbox repeat guard
    check(G.Invite(FULL, { name = "Newbie", level = 6 }) and #MOCK.whispers == 2, "asked again: " .. #MOCK.whispers)
    wait(31)
    local r = G.Recruit(FULL)
    local state = G.Delivery(r)
    check(state == "unconfirmed", "the new opener, no echo: not confirmed: " .. tostring(state))
    local line = r.chat[#r.chat]
    check(line.me and G.LineDelivery(r, line) == "unconfirmed", "its line too: " .. tostring(G.LineDelivery(r, line)))
    local text = shown(ns)
    check(has(text, "not confirmed") and not has(text, "|TInterface"), "row: not confirmed: " .. text)
end

-- A /reload during the copy: this Guild.lua beside 0.34.0's Outbox.lua,
-- which has no ECHO_WAIT. The Recruit page still draws a tracked whisper
-- with no echo (no error), with the usual 30 s wait.
scenarios.guild_delivery_old_outbox = function()
    local ns = setup()
    local G = ns.Guild
    ns.Outbox.ECHO_WAIT = nil
    check(G.Reply(FULL, "still there?"), "reply sent")
    local r = G.Recruit(FULL)
    check(G.Delivery(r) == "sending" and G.Outgoing(FULL)[1].state == "sending", "sending at first")
    local text, _, conv = shown(ns)
    check(has(conv, "still there?"), "drawn: " .. conv)
    wait(31)
    check(G.Delivery(r) == "unconfirmed" and G.Outgoing(FULL)[1].state == "unconfirmed", "not confirmed after 30 s")
    text, _, conv = shown(ns)
    check(has(text, "not confirmed") and has(conv, "not confirmed"), "drawn: " .. text)
end
