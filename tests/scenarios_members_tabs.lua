-- The Members page opened while the login warm-up is part way through
-- building it (a clock that moves at every read, so the build pauses between
-- views and frames, as on a slow frame in the game): by the command,
-- by the page list, then a tab switch. One window, one tab marked, one view
-- shown, at once and after the warm-up has finished.
local scenarios, T = ...
local check, boot, slash = T.check, T.boot, T.slash

local NAME = "TALODMembersWindow"

local function windows()
    local all, shown = {}, {}
    for _, w in ipairs(MOCK.frames) do
        if w._name == NAME then
            all[#all + 1] = w
            if w:IsShown() then shown[#shown + 1] = w end
        end
    end
    return all, shown
end

-- One Members window, shown, the page's own; its tab bar marks only the
-- view's tab and only that view is shown.
local function inspect(ns, want, label)
    local UI = ns.GuildUI
    local all, shown = windows()
    check(#all == 1, label .. ": one Members window, not " .. #all)
    check(#shown == 1 and shown[1] == UI.membersFrame, label .. ": the window shown is the page's (" .. #shown .. " shown)")
    local f = shown[1] or UI.membersFrame
    if not f then return end
    check(UI.state.view == want, label .. ": view " .. tostring(UI.state.view) .. ", wanted " .. want)
    local tab = UI.TAB_OF[want]
    check(f.tabs.selected == tab, label .. ": tabs.selected " .. tostring(f.tabs.selected) .. ", wanted " .. tostring(tab))
    local lines = {}
    for _, b in ipairs(f.tabs) do
        if b.line:IsShown() then lines[#lines + 1] = b.key end
    end
    check(#lines == 1 and lines[1] == tab, label .. ": underlined tabs: " .. table.concat(lines, ","))
    local open = {}
    for key, v in pairs(UI.views) do
        if UI.PAGE_OF[key] == "members" and v:IsShown() then open[#open + 1] = key end
    end
    table.sort(open)
    check(#open == 1 and open[1] == want, label .. ": views shown: " .. table.concat(open, ","))
end

-- An officer logs in; ticks until the warm-up has made the Members window
-- and paused inside it (its views not all built). Returns ns, or nil when the
-- build never paused there.
local function midBuild(iface)
    MOCK.SetGuild()
    local ns = boot(iface)
    if ns.GuildActivity and ns.GuildActivity.Recheck then ns.GuildActivity.Recheck() end
    local ms = 0
    debugprofilestop = function() ms = ms + 0.25 return ms end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.time = MOCK.time + 10
    for _ = 1, 4000 do
        if _G[NAME] and not ns.GuildUI.membersFrame then return ns end
        MOCK.Tick(0.016)
    end
    return nil
end

local function settle(ns)
    for _ = 1, 8000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    MOCK.RunTimers()
    for _ = 1, 4 do MOCK.Tick(0.016) end
end

local function clickTab(key)
    for _, b in ipairs(_G[NAME].tabs) do
        if b.key == key then b:Click() return end
    end
end

local function commandPath(iface)
    local tag = iface == 11509 and "era" or "forever"
    local ns = midBuild(iface)
    check(ns ~= nil, tag .. ": the warm-up paused inside the Members window")
    if not ns then return end
    slash("members export")
    inspect(ns, "export", tag .. ", command mid-build")
    settle(ns)
    inspect(ns, "export", tag .. ", command mid-build, warm-up done")
    clickTab("log")
    inspect(ns, "log", tag .. ", then the Log tab")
    clickTab("export")
    inspect(ns, "export", tag .. ", back to Export")
    debugprofilestop = nil
    local log = TALODDB.errorLog or {}
    check(#log == 0, tag .. ": no error: " .. tostring(log[1] and log[1].message))
end

local function railPath(iface)
    local tag = iface == 11509 and "era" or "forever"
    local ns = midBuild(iface)
    check(ns ~= nil, tag .. ": the warm-up paused inside the Members window")
    if not ns then return end
    ns.Nav.Go("members")
    inspect(ns, "roster", tag .. ", page list mid-build")
    settle(ns)
    inspect(ns, "roster", tag .. ", page list, warm-up done")
    clickTab("export")
    inspect(ns, "export", tag .. ", then the Export tab")
    _G[NAME]:Hide()
    slash("members export")
    inspect(ns, "export", tag .. ", closed, then the command")
    debugprofilestop = nil
end

scenarios.members_export_command_mid_build = function() commandPath(16001) end
scenarios.members_export_command_mid_build_era = function() commandPath(11509) end
scenarios.members_rail_mid_build = function() railPath(16001) end
scenarios.members_rail_mid_build_era = function() railPath(11509) end

-- After the warm-up: the command, a tab switch, the page list.
scenarios.members_export_command_after_warmup = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    if ns.GuildActivity and ns.GuildActivity.Recheck then ns.GuildActivity.Recheck() end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 60 / 0.016 do MOCK.Tick(0.016) end
    settle(ns)
    slash("members export")
    inspect(ns, "export", "command after the warm-up")
    clickTab("promote")
    inspect(ns, "promote", "then Promotions")
    _G[NAME]:Hide()
    ns.Nav.Go("members", "export")
    inspect(ns, "export", "page list to Export")
end


---------------------------------------------------------------------------
-- Probes: another window open when the command runs; the page opened from
-- inside a background job.
---------------------------------------------------------------------------
local function officer(iface)
    MOCK.SetGuild()
    local ns = boot(iface)
    if ns.GuildActivity and ns.GuildActivity.Recheck then ns.GuildActivity.Recheck() end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 60 / 0.016 do MOCK.Tick(0.016) end
    settle(ns)
    return ns
end

local function recruitHidden(label)
    check(not TALODGuildWindow:IsShown(), label .. ": the Recruit window closed")
end

scenarios.members_export_over_recruit = function()
    local ns = officer(16001)
    ns.Nav.Go("recruit")
    check(TALODGuildWindow:IsShown(), "Recruit open")
    slash("members export")
    inspect(ns, "export", "Recruit open, then the command")
    recruitHidden("Recruit open, then the command")
    -- Recruit shown again by hand while Members is the page Nav knows.
    TALODGuildWindow:Show()
    slash("members export")
    inspect(ns, "export", "Recruit shown again, then the command")
end

scenarios.members_export_over_other_pages = function()
    local ns = officer(16001)
    for _, page in ipairs({ "home", "gold", "enemies", "settings" }) do
        if _G[NAME] then _G[NAME]:Hide() end
        ns.Nav.Go(page)
        slash("members export")
        inspect(ns, "export", page .. " open, then the command")
    end
    -- Members already open on Roster.
    clickTab("roster")
    inspect(ns, "roster", "Members on Roster")
    slash("members export")
    inspect(ns, "export", "Members on Roster, then the command")
end

-- Recruit shown while Nav's open window is another one (shown behind it):
-- the command's redraw went to Recruit and Members stayed undrawn.
scenarios.members_export_recruit_not_current = function()
    local ns = officer(16001)
    ns.Nav.Go("gold")
    TALODGuildWindow._shown = true   -- shown without its OnShow: not Nav's current
    slash("members export")
    inspect(ns, "export", "Recruit shown, not current, then the command")
    recruitHidden("Recruit shown, not current, then the command")
    -- Shown again behind Members: a tab click still redraws Members.
    TALODGuildWindow._shown = true
    clickTab("log")
    check(ns.GuildUI.state.view == "log" and _G[NAME].tabs.selected == "log", "Recruit behind, a tab click redraws Members: "
        .. tostring(ns.GuildUI.state.view))
end

-- The page opened from inside a background job, after the warm-up.
local function fromJob(ns)
    ns.Data.Background("probe:open", function() ns.Nav.Go("members", "export") end)
    for _ = 1, 20 do MOCK.Tick(0.016) end
end

scenarios.members_export_from_job = function()
    local ns = officer(16001)
    fromJob(ns)
    inspect(ns, "export", "opened from a job")
end


-- Nothing leaves a guild window shown unseen: through the login warm-up
-- (built hidden, never shown in passing), under the panel pages opening and
-- closing, alpha 1 and parented to UIParent.
scenarios.guild_windows_never_shown_unseen = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    if ns.GuildActivity and ns.GuildActivity.Recheck then ns.GuildActivity.Recheck() end
    local ms = 0
    debugprofilestop = function() ms = ms + 0.25 return ms end
    local shownAt = {}
    local function watch(w, name)
        if w and not w.probeHooked then
            w.probeHooked = true
            w:HookScript("OnShow", function() shownAt[#shownAt + 1] = name end)
        end
    end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.time = MOCK.time + 10
    for _ = 1, 6000 do
        watch(_G.TALODGuildWindow, "recruit")
        watch(_G[NAME], "members")
        for _, w in ipairs({ _G.TALODGuildWindow, _G[NAME] }) do
            check(not w or not w:IsShown(), "a guild window shown during the warm-up: " .. tostring(w and w._name))
        end
        if ns.GuildUI.membersFrame and not ns.Data.Busy() then break end
        MOCK.Tick(0.016)
    end
    debugprofilestop = nil
    check(ns.GuildUI.membersFrame ~= nil, "the warm-up built both windows")
    check(#shownAt == 0, "shown (OnShow) during the warm-up: " .. table.concat(shownAt, ","))
    for _, w in ipairs({ TALODGuildWindow, _G[NAME] }) do
        check(not w:IsShown() and (w:GetAlpha() or 1) == 1 and w:GetParent() == UIParent,
            w._name .. ": hidden, alpha " .. tostring(w:GetAlpha()) .. ", parent UIParent")
    end
    -- The other pages opening and closing leave both hidden.
    for _, page in ipairs({ "home", "gold", "enemies", "settings", "recruit", "members", "gold" }) do
        ns.Nav.Go(page)
    end
    check(not TALODGuildWindow:IsShown() and not _G[NAME]:IsShown(), "both hidden once another page is open")
end


-- Soon after login the game can say you are in a guild before it gives the
-- realm: no saved guild data yet (Guild.Data nil). The first guild page opened
-- then still draws (one tab marked, one view), and the questions to the guild
-- go out on a later open once the data is there.
-- (Since 0.38.10 Store.Realm finds the realm on record for this server: the
-- state here is a first login on a server with nothing on record yet.)
local function noRealm(ns)
    local realm, known = GetRealmName, ns.Store.Realm
    GetRealmName = function() return "" end
    ns.Store.Realm = function() return nil end
    ns.Guild.realmSeen = nil
    check(ns.Guild.Mine() ~= nil and ns.Guild.Key() == nil and ns.Guild.Data() == nil,
        "in a guild, no realm yet: no saved guild data")
    return function() GetRealmName, ns.Store.Realm = realm, known end
end

local function asked()
    local n = 0
    for _, m in ipairs(MOCK.addonMessages) do
        if m[3] == "GUILD" and (m[2] == "Q0" or m[2] == "Q2" or tostring(m[2]):find("^Q[02]")) then n = n + 1 end
    end
    return n
end

local function firstOpenNoRealm(open, want, label)
    local ns = officer(16001)
    local back = noRealm(ns)
    MOCK.addonMessages = {}
    open(ns)
    inspect(ns, want, label)
    local log = TALODDB.errorLog or {}
    check(#log == 0, label .. ": no error: " .. tostring(log[1] and log[1].message))
    back()
    _G[NAME]:Hide()
    for _ = 1, 5 do MOCK.Tick(1.3) end
    local before = asked()
    open(ns)
    for _ = 1, 5 do MOCK.Tick(1.3) end
    check(asked() > before, label .. ": the guild is asked once the data is there (" .. before .. " -> " .. asked() .. ")")
end

scenarios.members_first_open_no_realm_command = function()
    firstOpenNoRealm(function() slash("members export") end, "export", "command, no realm yet")
end

scenarios.members_first_open_no_realm_rail = function()
    firstOpenNoRealm(function(ns) ns.Nav.Go("members") end, "roster", "page list, no realm yet")
end


-- A helper the page calls as it opens fails: the page still draws, and the
-- error is kept for /talod errors.
scenarios.members_draws_when_helper_errors = function()
    local ns = officer(16001)
    local open = ns.GuildSync.OnWindowOpen
    ns.GuildSync.OnWindowOpen = function() error("probe: helper failed") end
    TALODDB.errorLog = {}
    slash("members export")
    inspect(ns, "export", "a helper failed as the page opened")
    local log = TALODDB.errorLog or {}
    check(#log >= 1 and tostring(log[1].message):find("probe: helper failed", 1, true), "the error is kept: "
        .. tostring(log[1] and log[1].message))
    ns.GuildSync.OnWindowOpen = open
    TALODDB.errorLog = {}   -- expected here (the harness fails on any kept error)
end
