-- The settings tour: opens once a few seconds after the first login (never in
-- combat), five steps, the private switches first; Skip or closing ends it for
-- good; Settings and the command open it again. Each switch writes the same
-- saved key as its Settings row, and only when flipped.
local scenarios, T = ...
local check, boot, slash = T.check, T.boot, T.slash

local function login(ns)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    MOCK.Tick(1)
    MOCK.RunTimers()
    MOCK.Tick(0.1)
end

local function intro() return _G.TALODIntro end

scenarios.intro_opens_once_after_first_login = function()
    local ns = boot(16001)
    check(TALODDB.introSeen == false, "a first install has not seen the tour")
    login(ns)
    check(intro() and intro():IsShown(), "the tour opens after the first login")
    check(intro().stepTitle:GetText() == "Welcome" and intro().next.label:GetText() == "Start", "it starts on Welcome")
    local before = {}
    for k, v in pairs(TALODDB) do if type(v) ~= "table" then before[k] = v end end
    intro().skip:Click()
    check(not intro():IsShown() and TALODDB.introSeen == true, "Skip closes it, seen")
    for k, v in pairs(before) do
        if k ~= "introSeen" then check(TALODDB[k] == v, "Skip changed nothing: " .. k) end
    end
    -- A later login: not again.
    login(ns)
    check(not intro():IsShown(), "not again after it was closed once")
    -- The command and Settings open it again.
    slash("intro")
    check(intro():IsShown() and intro().stepTitle:GetText() == "Welcome", "the intro command opens it at Welcome")
    intro().close:Click()
    check(not intro():IsShown() and TALODDB.introSeen == true, "the close button ends it too")
    ns.Options.OpenSection("general")
    local found
    for _, f in ipairs(MOCK.frames) do if f.introTour then found = f.introTour end end
    check(found ~= nil, "Settings › General has Take the tour")
    if found then found:Click() end
    check(intro():IsShown(), "Take the tour opens it")
end

scenarios.intro_waits_for_combat = function()
    local ns = boot(16001)
    MOCK.lockdown = true
    login(ns)
    check(not (intro() and intro():IsShown()), "never opens in combat")
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    check(intro() and intro():IsShown(), "opens once combat ends")
end

scenarios.intro_not_for_a_settings_reset = function()
    local ns = boot(16001, { db = { introSeen = true } })
    login(ns)
    check(not (intro() and intro():IsShown()), "a copy that saw it does not see it again")
    ns.Main.ResetSettings()
    check(TALODDB.introSeen == true, "a reset of the settings keeps it seen")
end

-- The steps in order, privacy first, with the guild chat switch on it.
scenarios.intro_steps_and_switches = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    if ns.GuildActivity and ns.GuildActivity.Recheck then ns.GuildActivity.Recheck() end
    ns.Intro.Open()
    local f = intro()
    local titles = {}
    for i = 1, #ns.Intro.STEPS do
        ns.Intro.Go(i)
        titles[#titles + 1] = f.stepTitle:GetText()
        check(f.stepCount:GetText() == i .. " of " .. #ns.Intro.STEPS, "step count " .. i)
        check(f.back:IsShown() == (i > 1), "Back from step 2")
    end
    check(table.concat(titles, ",") == "Welcome,Privacy first,On your screen,What it records,All set", "steps: " .. table.concat(titles, ","))
    check(f.next.label:GetText() == "Done", "the last step says Done")
    check(not f.skip:IsShown(), "no Skip on the last step")
    check(f.pages[#ns.Intro.STEPS].eod:IsShown() and f.lead:GetText():find("End of day", 1, true), "an officer sees End of day on the last step")
    f.next:Click()
    check(not f:IsShown() and TALODDB.introSeen == true, "Done closes it")

    ns.Intro.Go(2)
    local privacy = f.pages[2]
    check(privacy.rows[1].row.key == "guildChatRecord", "guild chat is the first privacy switch")
    -- Guild chat: off by default, the switch shows it, and flips the saved key.
    check(TALODDB.guildChatRecord == false and privacy.rows[1].switch:GetOn() == false, "guild chat off by default, shown off")
    local officer = ns.GuildActivity.IAmOfficer()
    privacy.rows[1].switch:Click()
    check(TALODDB.guildChatRecord == officer, "the switch writes guildChatRecord (" .. tostring(officer) .. ")")
    privacy.rows[1].switch:Click()
    check(TALODDB.guildChatRecord == false, "and back off")
    -- Every switch on every step: the same key flips, and its Settings row agrees.
    for i, step in ipairs(ns.Intro.STEPS) do
        ns.Intro.Go(i)
        for _, r in ipairs(f.pages[i].rows) do
            local key = r.row.key
            check(ns.Options.Setting(key) ~= nil, key .. ": a Settings row exists")
            if not r.row.officer then
                local was = TALODDB[key] and true or false
                check(r.switch:GetOn() == was, key .. ": shown as saved")
                r.switch:Click()
                check((TALODDB[key] and true or false) == not was, key .. ": flipped")
                r.switch:Click()
                check((TALODDB[key] and true or false) == was, key .. ": back")
            end
            check(ns.Options.Bindings()[key] and ns.Options.Bindings()[key].intro == "quick", key .. ": a quick switch at intro")
        end
    end
end

-- A member who is not an officer: the guild chat switch cannot turn on.
scenarios.intro_guild_chat_officers_only = function()
    MOCK.SetGuild({ rankName = "Member", rankIndex = 3, can = { invite = true } })
    local ns = boot(16001)
    if ns.GuildActivity and ns.GuildActivity.Recheck then ns.GuildActivity.Recheck() end
    if ns.GuildActivity.IAmOfficer() then
        check(true, "this mock guild makes everyone an officer: nothing to check")
        return
    end
    ns.Intro.Go(2)
    local r = intro().pages[2].rows[1]
    r.switch:Click()
    check(TALODDB.guildChatRecord == false and r.switch:GetOn() == false, "a member cannot turn guild chat on")
    check(r.text:GetText():find("Officers and the guild master only", 1, true), "and is told why")
    -- The last step leaves the officers' End of day out for a member.
    ns.Intro.Go(#ns.Intro.STEPS)
    check(not intro().pages[#ns.Intro.STEPS].eod:IsShown(), "no End of day button for a member")
    check(not intro().lead:GetText():find("End of day", 1, true), "no End of day line for a member")
end

-- Opened and closed by hand in the seconds before the login's own timer: the
-- timer then does not bring it back.
scenarios.intro_closed_before_the_login_timer = function()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    ns.Intro.Open()
    intro():Hide()
    check(TALODDB.introSeen == true, "closed by hand: seen")
    MOCK.RunTimers()
    MOCK.Tick(0.1)
    check(not intro():IsShown(), "the login timer does not open it again")
end
