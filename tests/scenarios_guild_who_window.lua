-- Recruit's own /who keeps the game's who window shut, narrowly
-- (Guild.QuietWho): only the Social window (FriendsFrame), only when it was
-- shut before, opens with its Who tab in the same moment as our answer, and
-- out of combat; closed one frame later through the game's HideUIPanel for a
-- registered UI panel, never a plain Hide. A window the player opens (before
-- the answer, after it, on another tab, while a /who is dropped) is never
-- closed, and the group finder is never touched. The game's who-to-window
-- switch is never changed; results are still read.
local scenarios, T = ...
local check, boot, slash = T.check, T.boot, T.slash

local function wait(seconds)
    for _ = 1, math.ceil(seconds / 0.5) do MOCK.Tick(0.5) end
end
-- The next frame (no time passes).
local function frame() MOCK.Tick(0) end

local function setup(iface)
    MOCK.SetGuild()
    -- The game's windows, shut. The Social window is a UI panel; its Who tab
    -- shows while that tab is selected.
    local f = CreateFrame("Frame", "FriendsFrame", UIParent)
    f:Hide()
    local who = CreateFrame("Frame", "WhoFrame", f)
    local lfg = CreateFrame("Frame", "PVEFrame", UIParent)
    lfg:Hide()
    UIPanelWindows = { FriendsFrame = { area = "left" }, PVEFrame = { area = "left" } }
    -- The panel manager: a hide through it is fine; a plain Hide of a panel
    -- by the addon is counted (the panel manager would still hold it).
    local viaPanel, raw, panelHides = false, 0, 0
    HideUIPanel = function(p)
        panelHides = panelHides + 1
        viaPanel = true
        p:Hide()
        viaPanel = false
    end
    local ns = boot(iface)
    local guarding = false
    for _, p in ipairs({ f, lfg }) do
        local real = p.Hide
        p.Hide = function(self, ...)
            if guarding and not viaPanel then raw = raw + 1 end
            return real(self, ...)
        end
    end
    local toggled = 0
    C_FriendList.SetWhoToUi = function() toggled = toggled + 1 end
    SetWhoToUI = function() toggled = toggled + 1 end
    return ns, { f = f, who = who, lfg = lfg, toggled = function() return toggled end,
        raw = function() return raw end, panelHides = function() return panelHides end,
        guard = function(on) guarding = on end }
end

-- The game answers: our handler reads the list, then (same moment) the window opens.
local function answer(f, results)
    MOCK.whoResults = results or { { fullName = "Solo", fullGuildName = "", level = 7, filename = "MAGE" } }
    MOCK.FireEvent("WHO_LIST_UPDATE")
    f:Show()
end

local function run(iface)
    local ns, w = setup(iface)
    local G, f = ns.Guild, w.f
    w.guard(true)

    -- Our /who (the command): the answer is read; the window closes one frame later.
    slash("guild who")
    check(#MOCK.whoQueries == 1, "one search")
    answer(f)
    check(f:IsShown(), "not closed inside the game's own show")
    frame()
    check(not f:IsShown() and w.panelHides() == 1, "our /who: closed through HideUIPanel")
    check(G.Candidates()[1] and G.Candidates()[1].name == "Solo", "results still read")
    check(G.WhoFramesNote():find("FriendsFrame opened, closed again", 1, true), "probe note: " .. G.WhoFramesNote())
    -- The hold is over at once: the player's next open stays.
    f:Show()
    frame()
    check(f:IsShown(), "after our answer: the window opens as usual")
    w.guard(false) f:Hide() w.guard(true)

    -- A /who the player typed (no TALOD search): the window shows.
    wait(6)
    answer(f)
    frame()
    check(f:IsShown(), "a typed /who: shown")
    w.guard(false) f:Hide() w.guard(true)

    -- A window you had open stays open through our search.
    wait(6)
    w.guard(false) f:Show() w.guard(true)
    slash("guild who")
    check(#MOCK.whoQueries == 2, "second search")
    answer(f)
    frame()
    check(f:IsShown(), "already open: stays open")
    w.guard(false) f:Hide() w.guard(true)

    -- The window opened on another tab in the answer's moment: left open.
    wait(6)
    slash("guild who")
    w.who:Hide()
    answer(f)
    frame()
    check(f:IsShown(), "another tab: left open")
    w.guard(false) f:Hide() w.guard(true)
    w.who:Show()

    -- Our search unanswered (a dropped /who): the player opens the window
    -- 1 s and 3 s later; it stays open both times.
    wait(6)
    slash("guild who")
    wait(1)
    f:Show()
    frame()
    wait(1)
    check(f:IsShown(), "opened by you during the hold: left open")
    w.guard(false) f:Hide() w.guard(true)
    wait(2)
    f:Show()
    frame()
    check(f:IsShown(), "unanswered search: the hold is over")
    w.guard(false) f:Hide() w.guard(true)

    -- The answer comes, and the player opens the window a moment after it.
    wait(6)
    slash("guild who")
    MOCK.whoResults = {}
    MOCK.FireEvent("WHO_LIST_UPDATE")
    wait(0.5)
    f:Show()
    frame()
    check(f:IsShown(), "opened 0.5 s after our answer: left open")
    w.guard(false) f:Hide() w.guard(true)

    -- In combat a panel is never hidden, not even on the next frame.
    wait(6)
    slash("guild who")
    MOCK.lockdown = true
    answer(f)
    frame()
    check(f:IsShown() and G.WhoFramesNote():find("combat", 1, true), "combat: left open")
    MOCK.lockdown = false
    w.guard(false) f:Hide() w.guard(true)

    -- Combat starts between the show and the next frame: left open.
    wait(6)
    slash("guild who")
    answer(f)
    MOCK.lockdown = true
    frame()
    check(f:IsShown(), "combat on the next frame: left open")
    MOCK.lockdown = false
    w.guard(false) f:Hide() w.guard(true)

    -- Not a registered UI panel here: never a plain Hide, left open.
    wait(6)
    UIPanelWindows.FriendsFrame = nil
    slash("guild who")
    answer(f)
    frame()
    check(f:IsShown() and G.WhoFramesNote():find("not a UI panel", 1, true), "no panel entry: left open")
    UIPanelWindows.FriendsFrame = { area = "left" }
    w.guard(false) f:Hide() w.guard(true)

    -- The group finder is never touched, even in the answer's moment.
    wait(6)
    slash("guild who")
    MOCK.whoResults = {}
    MOCK.FireEvent("WHO_LIST_UPDATE")
    w.lfg:Show()
    frame()
    check(w.lfg:IsShown(), "the group finder: never closed")
    w.guard(false) w.lfg:Hide() w.guard(true)

    -- The recruit key's /who: the same hold.
    wait(6)
    for _, c in ipairs(G.Candidates()) do G.Skip(c.full) end
    local before = #MOCK.whoQueries
    local what = G.RecruitStep("bind")
    check(what == "who" and #MOCK.whoQueries == before + 1, "the key: one search (" .. tostring(what) .. ")")
    answer(f, {})
    frame()
    check(not f:IsShown(), "the key's /who: closed again")
    check(w.raw() == 0, "never a plain Hide on a panel: " .. w.raw())
    check(w.toggled() == 0, "the game's who-to-window switch never changed")
    check(#MOCK.guildInvites == 0, "nothing invited")
end

scenarios.guild_who_window_forever = function() run(16001) end
scenarios.guild_who_window_era = function() run(11509) end

-- Hands Free sends a /who every few seconds; the game drops some. The
-- player opens the Social window between them: it stays open.
scenarios.guild_who_window_handsfree = function()
    local ns, w = setup(16001)
    local G = ns.Guild
    w.guard(true)
    -- Two searches the game never answers, as Hands Free sends them.
    for _ = 1, 2 do
        wait(6)
        slash("guild who")
        wait(1.5)
    end
    w.f:Show()   -- the player presses O
    frame()
    wait(3)
    check(w.f:IsShown(), "opened by you after dropped searches: left open")
    -- The player opens it again right after a new search went out.
    w.guard(false) w.f:Hide() w.guard(true)
    wait(6)
    slash("guild who")
    w.f:Show()
    frame()
    check(w.f:IsShown(), "opened by you before the answer: left open")
    -- Its answer then lands in the open window; nothing is closed.
    answer(w.f)
    frame()
    check(w.f:IsShown() and w.raw() == 0 and w.panelHides() == 0, "the open window stays")
    check(G.WhoFramesNote():find("left open", 1, true), "probe note: " .. G.WhoFramesNote())
end

-- r341-guild-4: the player's own /who typed during TALOD's hold, answered
-- first: its window stays open and its results are not read as recruits.
-- Only an answer that fits TALOD's own search, with no other search sent
-- since, closes the window.
scenarios.guild_who_window_player_typed = function()
    local ns, w = setup(16001)
    local G, f = ns.Guild, w.f
    TALODDB.guildRecruitMinLevel, TALODDB.guildRecruitMaxLevel = 10, 20
    w.guard(true)
    slash("guild who")
    check(#MOCK.whoQueries == 1, "our search")
    MOCK.Tick(0.5)
    -- The player types /who 50-60; its answer comes first and opens the window.
    C_FriendList.SendWho("50-60")
    answer(f, { { fullName = "Bigguy", fullGuildName = "", level = 55, filename = "WARRIOR" } })
    frame()
    check(f:IsShown(), "the player's /who window stays open")
    local found = false
    for _, c in ipairs(G.Candidates()) do if c.name == "Bigguy" then found = true end end
    check(not found, "the player's results are not read as recruits")
    check(w.raw() == 0 and w.panelHides() == 0, "nothing closed")
    w.guard(false) f:Hide() w.guard(true)

    -- Even an answer that fits our search, while another search was sent
    -- since ours: whose it is cannot be told, the window stays.
    wait(6)
    slash("guild who")
    MOCK.Tick(0.5)
    C_FriendList.SendWho("10-20")
    answer(f, { { fullName = "Midguy", fullGuildName = "", level = 15, filename = "MAGE" } })
    frame()
    check(f:IsShown(), "another search since ours: left open")
    w.guard(false) f:Hide() w.guard(true)

    -- Our own search answered alone still closes it.
    wait(6)
    slash("guild who")
    answer(f, { { fullName = "Ourguy", fullGuildName = "", level = 12, filename = "MAGE" } })
    frame()
    check(not f:IsShown(), "our own answer: closed as before")
end

-- rel343-gt-2: a /who the player sends just BEFORE Recruit's (its answer
-- fitting Recruit's levels and coming first): it cannot be told from ours,
-- so its window stays open and nothing is added. A fitting /who typed after
-- ours adds nothing either. Ours alone still closes and is read.
scenarios.guild_who_window_player_first = function()
    local ns, w = setup(16001)
    local G, f = ns.Guild, w.f
    TALODDB.guildRecruitMinLevel, TALODDB.guildRecruitMaxLevel = 10, 20
    w.guard(true)
    local function listed(name)
        for _, c in ipairs(G.Candidates()) do if c.name == name then return true end end
        return false
    end
    C_FriendList.SendWho("12-14")
    MOCK.Tick(0.2)
    slash("guild who")
    answer(f, { { fullName = "Earlyguy", fullGuildName = "", level = 13, filename = "MAGE" } })
    frame()
    check(f:IsShown(), "the player's earlier /who: its window stays open")
    check(not listed("Earlyguy"), "its rows are not added")
    w.guard(false) f:Hide() w.guard(true)

    wait(6)
    slash("guild who")
    MOCK.Tick(0.5)
    C_FriendList.SendWho("15")
    answer(f, { { fullName = "Lateguy", fullGuildName = "", level = 15, filename = "MAGE" } })
    frame()
    check(f:IsShown() and not listed("Lateguy"), "a fitting /who typed after ours: open, nothing added")
    w.guard(false) f:Hide() w.guard(true)

    wait(6)
    slash("guild who")
    answer(f, { { fullName = "Ourguy", fullGuildName = "", level = 12, filename = "MAGE" } })
    frame()
    check(not f:IsShown() and listed("Ourguy"), "ours alone: read and closed")
end

-- The level check on its own (no other search seen): an answer whose
-- readable levels are outside Recruit's range is not Recruit's, so it is not
-- read and its window stays open.
scenarios.guild_who_window_level_check = function()
    local ns, w = setup(11509)
    local G, f = ns.Guild, w.f
    TALODDB.guildRecruitMinLevel, TALODDB.guildRecruitMaxLevel = 10, 20
    w.guard(true)
    slash("guild who")
    answer(f, { { fullName = "Outguy", fullGuildName = "", level = 44, filename = "MAGE" } })
    frame()
    local found = false
    for _, c in ipairs(G.Candidates()) do if c.name == "Outguy" then found = true end end
    check(f:IsShown() and not found, "out of range: not ours, open, nothing added")
end

-- rel343-gt-1 (Forever): a row whose level the game hides is skipped; the
-- readable rows of Recruit's own answer are still read and its window closed.
scenarios.guild_who_window_hidden_level = function()
    MOCK.EnableSecrets()     -- before the addon loads (its secret helpers read it then)
    local ns, w = setup(16001)
    local G, f = ns.Guild, w.f
    TALODDB.guildRecruitMinLevel, TALODDB.guildRecruitMaxLevel = 10, 20
    w.guard(true)
    slash("guild who")
    answer(f, { { fullName = "Seenguy", fullGuildName = "", level = 12, filename = "MAGE" },
        { fullName = "Hidguy", fullGuildName = "", level = MOCK.Secret(14), filename = "MAGE" } })
    frame()
    local seen, hid = false, false
    for _, c in ipairs(G.Candidates()) do
        if c.name == "Seenguy" then seen = true end
        if c.name == "Hidguy" then hid = true end
    end
    check(seen, "the readable row is read")
    check(not hid, "the hidden one is skipped")
    check(not f:IsShown(), "our answer: closed as usual")
end

-- R344-7: Recruit's search stays open until its own answer comes or it times
-- out, whether the Who window was already open or opened during the wait. A
-- /who the player types meanwhile is foreign: an answer that fits Recruit's
-- levels can't be told from ours, so nothing is read and the status asks to
-- search again. Ours alone is still read (the open window is left alone).
scenarios.guild_who_window_open_foreign = function()
    local ns, w = setup(16001)
    local G, f = ns.Guild, w.f
    TALODDB.guildRecruitMinLevel, TALODDB.guildRecruitMaxLevel = 10, 20
    w.guard(true)
    local function listed(name)
        for _, c in ipairs(G.Candidates()) do if c.name == name then return true end end
        return false
    end
    local function again() return (G.WhoStatus() or ""):find("search again", 1, true) ~= nil end

    -- The window already open: a /who typed after ours, answered first.
    w.guard(false) f:Show() w.guard(true)
    slash("guild who")
    check(#MOCK.whoQueries == 1, "our search")
    MOCK.Tick(0.5)
    C_FriendList.SendWho("15")
    answer(f, { { fullName = "Typedguy", fullGuildName = "", level = 15, filename = "MAGE" } })
    frame()
    check(not listed("Typedguy"), "window open: the typed /who's rows are not read as recruits")
    check(again(), "window open: the status asks to search again (" .. tostring(G.WhoStatus()) .. ")")
    check(f:IsShown() and w.panelHides() == 0, "the open window is left alone")

    -- The window opened by the player before our answer, then a typed /who.
    w.guard(false) f:Hide() w.guard(true)
    wait(6)
    slash("guild who")
    MOCK.Tick(0.5)
    f:Show()
    frame()
    C_FriendList.SendWho("16")
    answer(f, { { fullName = "Openedguy", fullGuildName = "", level = 16, filename = "MAGE" } })
    frame()
    check(not listed("Openedguy"), "opened during the wait: the typed /who's rows are not read")
    check(again(), "opened during the wait: the status asks to search again")
    check(f:IsShown(), "the window you opened stays open")

    -- With the window open, ours alone is still read.
    wait(6)
    slash("guild who")
    answer(f, { { fullName = "Ourguy", fullGuildName = "", level = 12, filename = "MAGE" } })
    frame()
    check(listed("Ourguy") and not again(), "window open, ours alone: read")
    check(f:IsShown() and w.panelHides() == 0, "and the open window stays")

    -- A /who typed after ours was answered (or timed out) is not tied to ours.
    wait(16)
    slash("guild who")
    wait(16)
    C_FriendList.SendWho("17")
    wait(6)
    slash("guild who")
    answer(f, { { fullName = "Laterguy", fullGuildName = "", level = 17, filename = "MAGE" } })
    frame()
    check(listed("Laterguy"), "a /who typed after ours timed out does not spoil the next search")
end
