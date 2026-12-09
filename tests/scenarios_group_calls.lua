-- Mana calls (Groups.lua): one group-chat line when you run out of mana and
-- when you sit down to eat or drink. Off unless switched on; only in a group;
-- hidden values never call "out of mana"; lines go through ns.Outbox.Group.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function Lines() return MOCK.groupLines or {} end

local function Setup(opts)
    local ns = boot(16001)
    local d = ns.DB()
    d.groupsAnnounce, d.groupsAnnounceOom, d.groupsAnnounceDrink, d.groupsAnnounceEat = true, true, true, true
    d.groupsAnnounceInstance = false
    for k, v in pairs(opts or {}) do d[k] = v end
    MOCK.inGroup = true
    local p = MOCK.units.player
    p.powerMax, p.power, p.healthMax, p.health = 1000, 1000, 1000, 1000
    MOCK.groupLines = {}
    return ns, p
end

local function Mana(ns, p, v)
    p.power = v
    MOCK.Tick(20)              -- past the line gap
    MOCK.FireEvent("UNIT_POWER_UPDATE", "player", "MANA")
end

scenarios.group_calls_oom_once_per_drop = function()
    local ns, p = Setup()
    Mana(ns, p, 500)
    check(#Lines() == 0, "50% mana: nothing said")
    Mana(ns, p, 80)
    check(#Lines() == 1 and Lines()[1].channel == "PARTY", "8% mana: one party line")
    check(Lines()[1].text:find("OUT OF MANA", 1, true) and Lines()[1].text:find("8%", 1, true), "the line says OOM and the %")
    check(not Lines()[1].text:find("|", 1, true), "no escape codes in chat")
    Mana(ns, p, 40)
    Mana(ns, p, 200)
    check(#Lines() == 1, "still low or barely back: no second line")
    Mana(ns, p, 400)
    Mana(ns, p, 50)
    check(#Lines() == 2, "back above threshold + rearm, then low again: a second line")
end

scenarios.group_calls_off_solo_hidden = function()
    local ns, p = Setup({ groupsAnnounceOom = false })
    Mana(ns, p, 10)
    check(#Lines() == 0, "setting off: nothing")
    ns.DB().groupsAnnounceOom = true
    MOCK.inGroup = false
    Mana(ns, p, 500)
    Mana(ns, p, 10)
    check(#Lines() == 0, "not in a group: nothing")
    MOCK.inGroup = true
    p.powerMax = 0
    Mana(ns, p, 0)
    check(#Lines() == 0, "no mana bar (warrior, rogue): nothing")
    p.powerMax = 1000
    p.dead = true
    Mana(ns, p, 0)
    check(#Lines() == 0, "dead: not called out of mana")
    p.dead = false
    MOCK.EnableSecrets()
    p.power = MOCK.Secret(0)
    MOCK.Tick(20)
    MOCK.FireEvent("UNIT_POWER_UPDATE", "player", "MANA")
    check(#Lines() == 0, "hidden mana: never called out of mana")
end

scenarios.group_calls_instance_and_raid = function()
    local ns, p = Setup({ groupsAnnounceInstance = true })
    Mana(ns, p, 500)
    Mana(ns, p, 10)
    check(#Lines() == 0, "instances only, in the open world: nothing")
    MOCK.instance = "party"
    Mana(ns, p, 500)
    Mana(ns, p, 10)
    check(#Lines() == 1 and Lines()[1].channel == "PARTY", "in a dungeon: party")
    MOCK.inRaid = true
    ns.DB().groupsAnnounceRaid = true
    Mana(ns, p, 500)
    Mana(ns, p, 10)
    check(#Lines() == 2 and Lines()[2].channel == "RAID", "raid with raid chat on: raid")
    ns.DB().groupsAnnounceRaid = false
    Mana(ns, p, 500)
    Mana(ns, p, 10)
    check(#Lines() == 2, "raid with raid chat off: nothing")
end

scenarios.group_calls_eat_drink = function()
    local ns, p = Setup()
    p.power, p.health = 230, 400
    p.buffs = { { spellId = 430, name = "Drink", expires = GetTime() + 18, duration = 18 } }
    MOCK.FireEvent("UNIT_AURA", "player")
    check(#Lines() == 1 and Lines()[1].text:find("DRINKING", 1, true), "sit down to drink: one line")
    check(Lines()[1].text:find("mana 23%", 1, true) and Lines()[1].text:find("~18s", 1, true), "mana % and seconds left")
    MOCK.FireEvent("UNIT_AURA", "player")
    check(#Lines() == 1, "same drink: no second line")
    p.buffs = {}
    MOCK.FireEvent("UNIT_AURA", "player")
    MOCK.Tick(20)
    p.buffs = { { spellId = 433, name = "Food", expires = GetTime() + 20, duration = 20 },
        { spellId = 430, name = "Drink", expires = GetTime() + 25, duration = 25 } }
    MOCK.FireEvent("UNIT_AURA", "player")
    check(#Lines() == 2 and Lines()[2].text:find("EATING + DRINKING", 1, true), "both: one combined line")
    check(Lines()[2].text:find("health 40%", 1, true) and Lines()[2].text:find("~25s", 1, true), "health and the longer wait: " .. tostring(Lines()[2].text))
    ns.DB().groupsAnnounceDrink, ns.DB().groupsAnnounceEat = false, false
    p.buffs = {}
    MOCK.FireEvent("UNIT_AURA", "player")
    MOCK.Tick(20)
    p.buffs = { { spellId = 430, name = "Drink", expires = GetTime() + 18, duration = 18 } }
    MOCK.FireEvent("UNIT_AURA", "player")
    check(#Lines() == 2, "switched off: nothing")
end

scenarios.group_calls_through_outbox = function()
    local ns, p = Setup()
    local sent = 0
    local real = ns.Outbox.Group
    ns.Outbox.Group = function(...) sent = sent + 1 return real(...) end
    Mana(ns, p, 500)
    Mana(ns, p, 10)
    check(sent == 1 and #Lines() == 1, "the line goes through Outbox.Group")
    check(ns.Outbox.Group("x", "WHISPER") == false and ns.Outbox.Group("x", "SAY") == false, "only group channels")
end

scenarios.group_calls_slash_and_defaults = function()
    local ns = boot(16001)
    local d = ns.DB()
    check(d.groupsAnnounce == false and d.groupsAnnounceOom == true and d.groupsAnnounceDrink == true
        and d.groupsAnnounceEat == false and d.groupsAnnounceInstance == true, "defaults: master off, OOM and drinking ready")
    SlashCmdList.TALOD("groups announce on")
    check(d.groupsAnnounce == true, "/talod groups announce on")
    SlashCmdList.TALOD("groups announce oom 50")
    check(d.groupsAnnounceOomPct == 30, "threshold capped at 30")
    SlashCmdList.TALOD("groups announce")   -- opens Settings > Groups; a Lua error fails the scenario
    SlashCmdList.TALOD("groups announce eat on")
    check(d.groupsAnnounceEat == true, "eat on")
    SlashCmdList.TALOD("groups announce off")
    check(d.groupsAnnounce == false, "announce off")
    ns.GroupsUI.Show()
    local f = ns.GroupsUI.Frame()
    check(f and f.announce, "the Groups title bar has the Announce switch")
    f.announce:Click()
    check(d.groupsAnnounce == true, "the switch turns it on")
end

scenarios.group_calls_master_and_gap = function()
    local ns, p = Setup({ groupsAnnounce = false })
    Mana(ns, p, 500)
    Mana(ns, p, 10)
    check(#Lines() == 0, "master switch off: nothing, whatever the parts say")
    ns.DB().groupsAnnounce = true
    Mana(ns, p, 500)
    Mana(ns, p, 10)
    check(#Lines() == 1, "master on: one line")
    -- up and down again inside the 15 s gap: no second line
    p.power = 500 MOCK.FireEvent("UNIT_POWER_UPDATE", "player", "MANA")
    p.power = 10 MOCK.FireEvent("UNIT_POWER_UPDATE", "player", "MANA")
    check(#Lines() == 1, "a second drop within 15 s: no line")
    MOCK.Tick(20)
    p.power = 500 MOCK.FireEvent("UNIT_POWER_UPDATE", "player", "MANA")
    p.power = 10 MOCK.FireEvent("UNIT_POWER_UPDATE", "player", "MANA")
    check(#Lines() == 2, "after the gap: a line")
end

scenarios.group_calls_hidden_mana_after_armed = function()
    local ns, p = Setup()
    Mana(ns, p, 500)                  -- armed, primed
    MOCK.secretMode = true
    MOCK.EnableSecrets()
    p.power = MOCK.Secret(0)
    MOCK.Tick(20)
    MOCK.FireEvent("UNIT_POWER_UPDATE", "player", "MANA")
    check(#Lines() == 0, "armed, then mana hidden (a secret 0): never called out of mana")
    check(ns.Groups.ManaPct() == nil, "hidden mana reads as unknown, not 0")
end

scenarios.group_calls_throttle_hold = function()
    local ns, p = Setup()
    Mana(ns, p, 500)
    local hold = ns.Outbox.Hold
    ns.Outbox.Hold = function() return 30 end
    Mana(ns, p, 10)
    check(#Lines() == 0, "during the chat throttle hold: nothing sent")
    ns.Outbox.Hold = hold
end

scenarios.group_calls_reload_already_low = function()
    local ns, p = Setup()
    Mana(ns, p, 5)
    check(#Lines() == 0, "first reading after a /reload is already low: no line")
    Mana(ns, p, 400)
    Mana(ns, p, 5)
    check(#Lines() == 1, "after recovering and dropping again: a line")
end

scenarios.group_calls_one_line_per_rest = function()
    local ns, p = Setup()
    p.power = 200
    for i = 1, 4 do           -- four waters back to back, 2 s apart
        p.buffs = { { spellId = 430, name = "Drink", expires = GetTime() + 24, duration = 24 } }
        MOCK.FireEvent("UNIT_AURA", "player")
        MOCK.Tick(24)
        p.buffs = {}
        MOCK.FireEvent("UNIT_AURA", "player")
        MOCK.Tick(2)
    end
    check(#Lines() == 1, "four waters in a row: one line (got " .. #Lines() .. ")")
    MOCK.Tick(60)
    p.buffs = { { spellId = 430, name = "Drink", expires = GetTime() + 24, duration = 24 } }
    MOCK.FireEvent("UNIT_AURA", "player")
    check(#Lines() == 2, "a new rest after a pull: a line")
end

scenarios.group_calls_refused_backs_off = function()
    local ns, p = Setup()
    local sends = 0
    local real = SendChatMessage
    SendChatMessage = function() sends = sends + 1 error("refused") end
    Mana(ns, p, 500)
    for _ = 1, 30 do
        p.power = 10
        MOCK.Tick(2)
        MOCK.FireEvent("UNIT_POWER_UPDATE", "player", "MANA")
    end
    check(sends == 1, "a refused line is not retried within a minute (tries: " .. sends .. ")")
    for _ = 1, 5 do MOCK.Tick(61) MOCK.FireEvent("UNIT_POWER_UPDATE", "player", "MANA") end
    check(sends == 3, "after three refusals it pauses (tries: " .. sends .. ")")
    check(ns.Groups.calls.paused.oom == true, "the out-of-mana line is paused until /reload")
    SendChatMessage = real
end

scenarios.group_calls_instance_raid_off = function()
    local ns, p = Setup()
    MOCK.inRaid = true
    local real = IsInGroup
    IsInGroup = function(cat) if cat == 1 then return false end return true end   -- an instance-only group
    Mana(ns, p, 500)
    Mana(ns, p, 10)
    check(#Lines() == 0, "an instance raid (battleground) with raid chat off: nothing")
    IsInGroup = real
end

-- Hidden mana (WoW Forever hides your own current mana; the maximum, spell
-- costs and "not enough mana" stay readable): out of mana is when your
-- cheapest own mana spell, of any kind, can no longer be paid for.
local OOM_HIDDEN = "{rt8} OOM {rt8} I'm OUT OF MANA - give me a moment to drink before the next pull!"

-- The spellbook as the client gives it. Each spell: { id, cost (nil: no mana
-- cost), noMana, usable, secretCost, secretNoMana }.
local function Spellbook(spells)
    local reads = { usable = 0 }
    local function Find(id) for _, s in ipairs(spells) do if s.id == id then return s end end end
    C_SpellBook = {
        GetNumSpellBookSkillLines = function() return 1 end,
        GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #spells } end,
        GetSpellBookItemInfo = function(index)
            local s = spells[index]
            return s and { spellID = s.id, itemType = 1, isPassive = false, isOffSpec = false } or nil
        end,
    }
    -- The client's own constants for its spellbook.
    Enum.SpellBookSpellBank = { Player = 0 }
    Enum.SpellBookItemType = { Spell = 1, FutureSpell = 2 }
    C_Spell = C_Spell or {}
    C_Spell.GetSpellPowerCost = function(id)
        local s = Find(id)
        if not (s and s.cost) then return {} end
        if s.secretCost then return { { type = 0, cost = MOCK.Secret(s.cost) } } end
        return { { type = 0, cost = s.cost, name = "MANA" } }
    end
    -- Not proven in the real client: never asked.
    reads.kind = 0
    C_Spell.IsSpellHarmful = function() reads.kind = reads.kind + 1 return true end
    C_Spell.IsSpellHelpful = function() reads.kind = reads.kind + 1 return true end
    IsHarmfulSpell = function() reads.kind = reads.kind + 1 return true end
    IsHelpfulSpell = function() reads.kind = reads.kind + 1 return true end
    C_Spell.IsSpellUsable = function(id)
        reads.usable = reads.usable + 1
        local s = Find(id)
        if not s then return false, false end
        if s.secretNoMana then return MOCK.Secret(false), MOCK.Secret(s.noMana) end
        local usable = s.usable
        if usable == nil then usable = not s.noMana end
        return usable, s.noMana
    end
    return reads
end

local function HiddenSetup(spells, opts)
    MOCK.secretMode = true
    local ns = boot(16001, { secrets = true })
    local d = ns.DB()
    d.groupsAnnounce, d.groupsAnnounceOom, d.groupsAnnounceDrink, d.groupsAnnounceEat = true, true, true, true
    d.groupsAnnounceInstance = false
    for k, v in pairs(opts or {}) do d[k] = v end
    MOCK.inGroup = true
    local p = MOCK.units.player
    p.powerMax, p.power, p.healthMax, p.health = 1000, MOCK.Secret(300), 1000, 1000
    MOCK.groupLines = {}
    local reads = Spellbook(spells)
    if ns.Groups.SyncCallEvents then ns.Groups.SyncCallEvents() end
    return ns, p, reads
end

local function Usable(spell, noMana, seconds)
    spell.noMana = noMana
    MOCK.Tick(seconds or 1)
    MOCK.FireEvent("SPELL_UPDATE_USABLE")
end

scenarios.group_calls_hidden_spell_oom = function()
    local bolt = { id = 100, cost = 50, noMana = false }
    local heal = { id = 101, cost = 30, noMana = false }
    local buff = { id = 102, cost = 5, noMana = false }              -- a buff: any kind counts
    local passive = { id = 103 }                                   -- no mana cost
    local ns, p, reads = HiddenSetup({ bolt, heal, buff, passive })
    check(ns.Groups.ManaPct() == nil, "hidden mana reads as unknown")
    check(ns.Groups.OomSpell() == 102, "the cheapest mana spell, of any kind: " .. tostring(ns.Groups.OomSpell()))
    check(reads.kind == 0, "no damage / heal check asked (not proven in the real client)")
    heal = buff                                                    -- the cheapest is the one read
    check(ns.Groups.OomState() == "spell", "the spell signal works here: " .. tostring(ns.Groups.OomState()))
    Usable(heal, false)
    check(#Lines() == 0, "castable: nothing")
    Usable(heal, true)
    check(#Lines() == 1, "the cheapest spell cannot be paid for: one line (got " .. #Lines() .. ")")
    check(Lines()[1] and Lines()[1].text == OOM_HIDDEN, "the hidden-mana line, no percent: "
        .. tostring(Lines()[1] and Lines()[1].text))
    check(Lines()[1] and not Lines()[1].text:find("%", 1, true), "no percent in it")
    Usable(heal, true, 20)
    Usable(heal, true, 20)
    check(#Lines() == 1, "still out: one line per drop")
    -- Re-armed only after it has been castable again for 5 s.
    Usable(heal, false, 1)
    Usable(heal, true, 4)                                          -- castable 4 s only
    check(#Lines() == 1, "castable again for 4 s, then out: no line")
    Usable(heal, false, 1)
    Usable(heal, true, 5)                                          -- castable 5 s
    check(#Lines() == 2, "castable again for 5 s, then out: a line (got " .. #Lines() .. ")")
    -- The 15 s gap between lines still holds.
    Usable(heal, false, 1)
    Usable(heal, true, 6)
    check(#Lines() == 2, "re-armed, out again within 15 s of the last line: none (got " .. #Lines() .. ")")
    -- Only the cheapest spell counts: a dearer one out of reach is not the signal.
    heal.noMana = false
    MOCK.Tick(30)
    MOCK.FireEvent("SPELL_UPDATE_USABLE")
    bolt.noMana = true
    MOCK.Tick(30)
    MOCK.FireEvent("SPELL_UPDATE_USABLE")
    check(#Lines() == 2, "a dearer spell out of reach, the cheapest castable: nothing (got " .. #Lines() .. ")")
    check(reads.kind == 0, "still no damage / heal check")
end

scenarios.group_calls_hidden_spell_login_and_throttle = function()
    local heal = { id = 101, cost = 20, helpful = true, noMana = true }
    local ns, p, reads = HiddenSetup({ heal })
    Usable(heal, true)
    check(#Lines() == 0, "already out at the first reading after login: no line")
    -- At most one read of the spell each 0.25 s, however many events come.
    local before = reads.usable
    for _ = 1, 20 do MOCK.FireEvent("SPELL_UPDATE_USABLE") end
    check(reads.usable - before <= 1, "twenty events at once: at most one read (" .. (reads.usable - before) .. ")")
    -- An event skipped by the gap is read on the next tick: a flip is not lost.
    Usable(heal, false, 1)
    MOCK.Tick(6)
    MOCK.Tick(0.3)
    heal.noMana = true
    MOCK.FireEvent("SPELL_UPDATE_USABLE")
    check(#Lines() == 1, "the drop after 6 s castable: a line (got " .. #Lines() .. ")")
    heal.noMana = false
    MOCK.Tick(1)
    MOCK.FireEvent("SPELL_UPDATE_USABLE")
    MOCK.Tick(6)
    MOCK.FireEvent("SPELL_UPDATE_USABLE")
    MOCK.Tick(20)
    heal.noMana = true
    MOCK.FireEvent("SPELL_UPDATE_USABLE")                          -- read
    heal.noMana = false
    MOCK.FireEvent("SPELL_UPDATE_USABLE")                          -- skipped by the gap
    check(ns.Groups.calls.pending == true, "an event inside the gap is kept for the next tick")
    MOCK.Tick(0.3)
    check(ns.Groups.calls.pending ~= true and ns.Groups.calls.usableSince ~= nil,
        "the tick reads it: castable again noted")
    -- Unknown: a value the game hides, or no answer, says nothing.
    local n = #Lines()
    MOCK.Tick(20)
    heal.secretNoMana = true
    Usable(heal, true, 1)
    check(#Lines() == n, "'not enough mana' hidden: nothing")
    heal.secretNoMana = nil
    heal.usable = false
    Usable(heal, nil, 1)
    check(#Lines() == n, "no 'not enough mana' answer: nothing")
end

scenarios.group_calls_hidden_unknown_says_why = function()
    local heal = { id = 101, cost = 20, helpful = true, noMana = false, secretCost = true }
    local ns, p = HiddenSetup({ heal })
    check(ns.Groups.OomSpell() == false, "a hidden cost: which spell is cheapest is not known")
    check(ns.Groups.OomState() == "hidden", "state: hidden")
    Usable(heal, false, 1)
    Usable(heal, true, 10)
    check(#Lines() == 0, "a hidden cost: never out of mana")
    -- The Out of mana row says why.
    ns.Options.Open()
    local cb = ns.Options.Row("groupsAnnounceOom").control
    local got
    local orig = ns.Tooltip.Text
    ns.Tooltip.Text = function(owner, l) got = l return orig(owner, l) end
    cb:Fire("OnEnter")
    ns.Tooltip.Text = orig
    local why = false
    for _, l in ipairs(got or {}) do if l:find("Not now: the game hides your mana here", 1, true) then why = true end end
    check(why, "the Out of mana row's tooltip says why: " .. table.concat(got or {}, " | "))
    -- No mana spell known at all: the same.
    heal.secretCost = nil
    C_SpellBook.GetNumSpellBookSkillLines = function() return 0 end
    ns.Groups.SpellsChanged()
    MOCK.Tick(2)
    check(ns.Groups.OomSpell() == false and ns.Groups.OomState() == "nospell", "no mana spell known: nothing said")
    ns.Tooltip.Text = function(owner, l) got = l return orig(owner, l) end
    cb:Fire("OnEnter")
    ns.Tooltip.Text = orig
    local said = false
    for _, l in ipairs(got or {}) do if l:find("Not now: you know no spell that costs mana.", 1, true) then said = true end end
    check(said, "and the row says so: " .. table.concat(got or {}, " | "))
    -- The threshold slider's own line.
    local s = ns.Options.Row("groupsAnnounceOomPct").control
    s:Refresh()
    local sTip
    ns.Tooltip.Text = function(owner, l) sTip = l return orig(owner, l) end
    s:Fire("OnEnter")
    ns.Tooltip.Text = orig
    local sline = table.concat(sTip or {}, " | ")
    check(sline:find("The game hides your mana here, so this percent isn't used: your cheapest spell decides instead.", 1, true) ~= nil
        and not sline:find("Not now", 1, true), "the slider: a note, not a 'Not now' (it still moves here): " .. sline)
    Usable(heal, false, 10)
    Usable(heal, true, 10)
    check(#Lines() == 0, "and no line")
end

scenarios.group_calls_hidden_spell_repick = function()
    local bolt = { id = 100, cost = 50, harmful = true, noMana = false }
    local spells = { bolt }
    local ns = HiddenSetup(spells)
    check(ns.Groups.OomSpell() == 100, "one spell known: it")
    local new = { id = 104, cost = 12, harmful = true, noMana = false }
    spells[2] = new
    MOCK.Tick(2)
    check(ns.Groups.OomSpell() == 100, "a spell learned, no SPELLS_CHANGED yet: the old pick")
    MOCK.FireEvent("SPELLS_CHANGED")
    MOCK.Tick(2)
    check(ns.Groups.OomSpell() == 104, "after SPELLS_CHANGED: the new cheapest (" .. tostring(ns.Groups.OomSpell()) .. ")")
    Usable(new, false, 1)
    Usable(new, true, 1)
    check(#Lines() == 1, "and it is the one read")
end

scenarios.group_calls_hidden_drink_line = function()
    local ns, p = HiddenSetup({ { id = 101, cost = 20, helpful = true, noMana = false } })
    p.buffs = { { spellId = 430, name = "Drink", expires = GetTime() + 18, duration = 18 } }
    MOCK.FireEvent("UNIT_AURA", "player")
    check(#Lines() == 1 and Lines()[1].text == "{rt6} DRINKING {rt6} wait ~18s before pulling!",
        "mana hidden: the drinking line without a percent: " .. tostring(Lines()[1] and Lines()[1].text))
end

-- A planted fault: a hidden percent leaks into the drinking line (on the newer
-- engine joining it gives a hidden string). It never reaches the chat send,
-- and the mock catches a hidden value that does.
scenarios.group_calls_secret_never_to_chat = function()
    local ns, p = HiddenSetup({ { id = 101, cost = 20, helpful = true, noMana = false } })
    MOCK.secretConcat = true
    ns.Groups.ManaPct = function() return MOCK.Secret(23) end      -- the planted fault
    MOCK.chatFaults = 0
    p.buffs = { { spellId = 430, name = "Drink", expires = GetTime() + 18, duration = 18 } }
    MOCK.FireEvent("UNIT_AURA", "player")
    check(MOCK.chatFaults == 0, "no hidden value reached the chat send (" .. tostring(MOCK.chatFaults) .. ")")
    check(#Lines() == 1 and not Lines()[1].text:find("mana", 1, true), "the line went without the hidden percent")
    SendChatMessage(MOCK.Secret("x"), "PARTY")
    check(MOCK.chatFaults == 1 and #Lines() == 1, "the mock catches a hidden value sent to chat")
    MOCK.secretConcat = false
end

-- OOM-2: Say's own guard, with secrets typed as the game's are (a number, or a
-- string built from one), not the mock's tables. Nothing hidden reaches
-- Outbox.Group, by the drinking line or by Say itself.
scenarios.group_calls_say_guard_number_secret = function()
    MOCK.secretMode = true
    MOCK.EnableSecrets()
    local SECRET = 23.25
    local baseAccess, baseSecret = canaccessvalue, issecretvalue
    local function Hidden(v)
        return v == SECRET or (type(v) == "string" and v:find("23.25", 1, true) ~= nil)
    end
    canaccessvalue = function(v) if Hidden(v) then return false end return baseAccess(v) end
    issecretvalue = function(v) if Hidden(v) then return true end return baseSecret(v) end
    local ns = boot(16001)
    local d = ns.DB()
    d.groupsAnnounce, d.groupsAnnounceOom, d.groupsAnnounceDrink = true, true, true
    d.groupsAnnounceInstance = false
    MOCK.inGroup = true
    local p = MOCK.units.player
    p.powerMax, p.power, p.healthMax, p.health = 1000, 500, 1000, 1000
    MOCK.groupLines = {}
    if ns.Groups.SyncCallEvents then ns.Groups.SyncCallEvents() end
    check(ns.Secret.IsReadable(SECRET) == false and type(SECRET) == "number", "a number-typed secret")
    local sent, leaked = 0, 0
    local real = ns.Outbox.Group
    ns.Outbox.Group = function(text, ...)
        sent = sent + 1
        if not ns.Secret.IsReadable(text) then leaked = leaked + 1 end
        return real(text, ...)
    end
    -- Say itself refuses a hidden line.
    check(ns.Groups.SayLine("food", "{rt6} DRINKING {rt6} mana " .. SECRET .. "% - wait!") == false,
        "Say refuses a hidden string")
    check(ns.Groups.SayLine("oom", SECRET) == false, "Say refuses a hidden number")
    check(sent == 0, "nothing hidden reached Outbox.Group (" .. sent .. ")")
    -- The drinking line's own guard: a hidden percent is left out.
    ns.Groups.ManaPct = function() return SECRET end                -- the planted fault
    p.buffs = { { spellId = 430, name = "Drink", expires = GetTime() + 18, duration = 18 } }
    MOCK.FireEvent("UNIT_AURA", "player")
    check(leaked == 0 and sent == 1, "the drinking line went, nothing hidden in it (sent " .. sent .. ", hidden " .. leaked .. ")")
    check(#Lines() == 1 and Lines()[1].text == "{rt6} DRINKING {rt6} wait ~18s before pulling!",
        "without the hidden percent: " .. tostring(Lines()[1] and Lines()[1].text))
    ns.Outbox.Group = real
end

-- OOM-3: one line per drop, whichever way mana is read when it drops.
scenarios.group_calls_one_line_hidden_and_readable = function()
    local cheap = { id = 101, cost = 20, noMana = false }
    local ns, p = HiddenSetup({ cheap })
    Usable(cheap, false, 1)                                        -- hidden: primed, armed
    Mana(ns, p, 500)                                               -- readable: primed, armed
    Mana(ns, p, 80)
    check(#Lines() == 1, "readable 8 %: the line")
    p.power = MOCK.Secret(0)                                       -- hidden mid-drop
    Usable(cheap, true, 20)
    check(#Lines() == 1, "then hidden, the spell out of reach: no second line (got " .. #Lines() .. ")")
    -- And the other way round.
    Mana(ns, p, 500)                                               -- readable again: re-armed
    p.power = MOCK.Secret(0)
    Usable(cheap, false, 6)
    MOCK.Tick(20)
    Usable(cheap, true, 1)
    check(#Lines() == 2, "hidden, out again after recovering: a line (got " .. #Lines() .. ")")
    Mana(ns, p, 50)
    check(#Lines() == 2, "then readable at 5 %: no second line (got " .. #Lines() .. ")")
end

-- OOM-6: switched off and on again while already out: no line for that drop.
scenarios.group_calls_hidden_reenable_already_out = function()
    local cheap = { id = 101, cost = 20, noMana = false }
    local ns = HiddenSetup({ cheap })
    Usable(cheap, false, 1)                                        -- primed, castable
    T.slash("groups announce oom off")
    Usable(cheap, true, 6)                                         -- out while off
    T.slash("groups announce oom on")
    Usable(cheap, true, 20)
    check(#Lines() == 0, "on again while already out: no line (got " .. #Lines() .. ")")
    Usable(cheap, false, 1)
    Usable(cheap, true, 6)
    check(#Lines() == 1, "the next drop: a line")
end

-- OOM-1: the spellbook only through the client's own constants.
scenarios.group_calls_hidden_spellbook_constants = function()
    local cheap = { id = 101, cost = 20, noMana = false }
    local ns = HiddenSetup({ cheap })
    check(ns.Groups.OomSpell() == 101, "with the client's constants: the spell")
    Enum.SpellBookSpellBank = nil
    BOOKTYPE_SPELL = nil
    ns.Groups.SpellsChanged()
    MOCK.Tick(2)
    check(ns.Groups.OomSpell() == false and ns.Groups.OomState() == "hidden",
        "no bank constant and no BOOKTYPE_SPELL: not known (" .. tostring(ns.Groups.OomState()) .. ")")
    Usable(cheap, false, 1)
    Usable(cheap, true, 6)
    check(#Lines() == 0, "and nothing said")
end

scenarios.group_calls_readable_ignores_spells = function()
    local ns, p = Setup()
    local heal = { id = 101, cost = 20, helpful = true, noMana = true }
    Spellbook({ heal })
    Mana(ns, p, 500)
    MOCK.FireEvent("SPELL_UPDATE_USABLE")
    check(#Lines() == 0, "mana readable at 50 %: the spell saying 'not enough mana' changes nothing")
    check(ns.Groups.OomState() == "shown", "state: shown")
    Mana(ns, p, 80)
    check(#Lines() == 1 and Lines()[1].text:find("(8%)", 1, true), "readable: the threshold line with its percent")
end
