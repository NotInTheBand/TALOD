-- The Overview (the Enemies panel grown up): tabs and their presets, the
-- tab strip's fold, columns hiding whole, the menus, settings and old saves,
-- the target buttons only out of combat, hidden values as "?", and the
-- Suggested highlight (off by default, never on a hidden input).
local scenarios, T = ...
local check, boot, slash = T.check, T.boot, T.slash
local plateAdd, plateRemove, setTarget = T.plateAdd, T.plateRemove, T.setTarget

local G = {
    grukk = "Player-4372-0000A001", lowbie = "Player-4372-0000A002", zenna = "Player-4372-0000A003",
    veiled = "Player-4372-0000A004", morth = "Player-4372-0000A005", faded = "Player-4372-0000A006",
    kobold = "Creature-0-4372-0-1-6-0000A007", buddy = "Player-4372-0000A008",
}

-- The game's raid markers (the mock has none): a unit's `marker` field.
local function markers()
    GetRaidTargetIndex = function(unit)
        local u = MOCK.units[unit]
        if not u then return nil end
        if MOCK.secretMode and u.secret and u.secret.marker then return MOCK.Secret(u.marker) end
        return u.marker
    end
end

local function start(iface, opts)
    opts = opts or {}
    markers()
    local ns = boot(iface, { secrets = iface == 16001, db = opts.db })
    if iface == 16001 then MOCK.secretMode = true end
    TALODDB.panelRows = 12
    return ns
end

local function group(targets)
    MOCK.SetGroup({ MOCK.Friend({ guid = "Player-1-0P01", name = "Ally", class = "WARRIOR", plate = false }),
        MOCK.Friend({ guid = "Player-1-0P02", name = "Bally", class = "MAGE", plate = false }) })
    MOCK.units.party1target = targets and targets[1] or nil
    MOCK.units.party2target = targets and targets[2] or nil
end

local function tick() MOCK.Tick(0.3) end

local function fight()
    MOCK.FireEvent("PLAYER_REGEN_DISABLED")
    MOCK.lockdown = true
    tick()
end

local function calm()
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    tick()
end

-- The rows on screen of a column tab, in order.
local function wideRows(ns)
    local out = {}
    for _, r in ipairs(ns.OverviewUI.rows) do
        if r:IsShown() and r.entry then out[#out + 1] = r end
    end
    table.sort(out, function(a, b)
        local _, _, _, _, ya = a:GetPoint(1)
        local _, _, _, _, yb = b:GetPoint(1)
        return (ya or 0) > (yb or 0)
    end)
    return out
end

local function rowOf(ns, name)
    for _, r in ipairs(wideRows(ns)) do
        if r.entry.name == name then return r end
    end
    return nil
end

local function tagsOf(r)
    local out = {}
    for _, t in ipairs(r.tags) do
        if t:IsShown() then out[#out + 1] = { text = t:GetText(), tone = t.tone } end
    end
    return out
end

local function hasTag(r, text)
    for _, t in ipairs(tagsOf(r)) do
        if tostring(t.text):find(text, 1, true) then return t end
    end
    return nil
end

local function secureShown()
    local out = {}
    for _, f in ipairs(MOCK.frames) do
        if f._template == "SecureActionButtonTemplate" and f:IsShown() then out[#out + 1] = f end
    end
    return out
end

-- Every Tooltip.Open's lines: { method, text, tone }.
local function recordTips(ns)
    local rec = { lines = {} }
    local open = ns.Tooltip.Open
    ns.Tooltip.Open = function(owner, ...)
        local t = open(owner, ...)
        rec.lines = {}
        local proxy
        proxy = setmetatable({}, { __index = function(_, k)
            local v = t[k]
            if type(v) ~= "function" then return v end
            return function(_, a, b, c)
                if k == "Title" or k == "Line" or k == "Note" or k == "Hint" or k == "Pair" then
                    rec.lines[#rec.lines + 1] = { k, a, b, c }
                end
                local r = v(t, a, b, c)
                if r == t then return proxy end
                return r
            end
        end })
        return proxy
    end
    function rec.has(text)
        for _, l in ipairs(rec.lines) do
            if tostring(l[2]):find(text, 1, true) or (l[1] == "Pair" and tostring(l[3]):find(text, 1, true)) then return l end
        end
        return nil
    end
    return rec
end

local function recordMenus(ns)
    local rec = {}
    local open = ns.Style.ContextMenu
    ns.Style.ContextMenu = function(owner, menu)
        rec.menu = menu
        return open(owner, menu)
    end
    function rec.item(label)
        for _, it in ipairs(rec.menu and rec.menu.items or {}) do
            if it.label == label then return it end
        end
        return nil
    end
    return rec
end

-- The fight: one row of each kind the board draws (the Combat tab).
local function fixture(ns, iface)
    local forever = iface == 16001
    TALODDB.overviewNPCs = true
    TALODDB.overviewSuggest = true
    group({ { exists = true, guid = G.grukk }, { exists = true, guid = G.grukk } })
    plateAdd("nameplate1", MOCK.Enemy({ guid = G.grukk, name = "Grukk", class = "WARRIOR", level = 24, combat = true,
        health = 760, healthMax = 2000, power = 60, powerMax = 100, distance = 25, targetsPlayer = true }))
    ns.Journal.SetList("Lowbie", "kos")
    plateAdd("nameplate2", MOCK.Enemy({ guid = G.lowbie, name = "Lowbie", class = "MAGE", level = 22, combat = true,
        marker = 8, distance = 35, health = 1800, healthMax = 2000 }))
    plateAdd("nameplate3", MOCK.Enemy({ guid = G.zenna, name = "Zenna", class = "PRIEST", level = 24, combat = true,
        casting = "Mind Blast", secret = forever and { casting = true } or nil, distance = 28 }))
    if forever then
        plateAdd("nameplate4", MOCK.Enemy({ guid = G.veiled, name = "Veiled", class = "ROGUE", level = 24, combat = true,
            secret = { enemy = true }, distance = 15 }))
        plateAdd("nameplate5", MOCK.Enemy({ guid = G.morth, name = "Morth", class = "WARLOCK", level = 24, combat = true,
            power = 500, powerMax = 1000, secret = { power = true, powerMax = true }, distance = 33 }))
        MOCK.units.nameplate5target = { exists = MOCK.Secret(true), guid = "Player-1-0P01", secret = { guid = true } }
    end
    plateAdd("nameplate6", MOCK.Hostile({ guid = G.kobold, name = "Kobold Vermin", combat = true, distance = 20,
        health = 50, healthMax = 100, secret = forever and { health = true, healthMax = true } or nil }))
    plateAdd("nameplate7", MOCK.Enemy({ guid = G.faded, name = "Faded", class = "HUNTER", level = 23, combat = true }))
    plateRemove("nameplate7")
    ns.Overview.Select("combat")
    tick()
end

---------------------------------------------------------------------------
-- Defaults and old saves
---------------------------------------------------------------------------
scenarios.overview_defaults = function()
    local ns = start(11509)
    check(TALODDB.overviewSuggest == false, "Suggest a target is off by default")
    check(TALODDB.overviewNPCs == false, "Show NPCs is off by default")
    check(TALODDB.overviewDropWindow == 3, "look-back 3 s by default")
    check(ns.Overview.Current().id == "enemies", "the Enemies tab first: " .. ns.Overview.Current().id)
    local ids = {}
    for _, t in ipairs(ns.Overview.Tabs()) do ids[#ids + 1] = t.id end
    check(table.concat(ids, ",") == "enemies,combat,group,friendly,all", "the five tabs: " .. table.concat(ids, ","))
    -- Settings › Enemies › Overview holds the new rows.
    ns.Options.Open()
    for _, key in ipairs({ "panelShown", "panelLocked", "panelClickTarget", "panelDetails", "overviewNPCs", "overviewSuggest",
        "overviewDropWindow" }) do
        check(ns.Options.Row(key) ~= nil, key .. ": a row in Settings")
    end
    check(ns.Options.Row("overviewSuggest").control.label:GetText() == "Suggest a target", "the Suggest label")
    check(ns.Options.Row("overviewNPCs").control.label:GetText() == "Show NPCs on the Overview", "the NPC label")
    local help = false
    for _, f in ipairs(MOCK.frames) do
        if f._kind == "FontString" and f:GetText() == "Marks one row, in and out of combat. It never targets; a unit with a hidden value is never suggested." then help = true end
    end
    check(help, "Suggest a target has its help line")
end

-- Forever's Suggest a target help says what it reads there; Era's stays as it was.
local function suggestHelp(iface)
    local ns = start(iface)
    ns.Options.Open()
    local base = "Marks one row, in and out of combat. It never targets; a unit with a hidden value is never suggested."
    local want = iface == 16001 and (base .. " On this realm: marked targets, or ones targeting you.") or base
    local help
    for _, f in ipairs(MOCK.frames) do
        if f._kind == "FontString" and type(f._text) == "string" and f._text:find("^Marks one row") then help = f._text end
    end
    check(help == want, "the help line: " .. tostring(help))
    -- Nothing marked, nothing hidden: the footer tooltip says what it looks for.
    TALODDB.overviewSuggest = true
    local tips = recordTips(ns)
    ns.Overview.NoneTooltip(TALODPanel)
    check(tips.has(iface == 16001 and "No hostile unit is marked or targeting you." or "No hostile unit is targeted by your group or marked."),
        "the none tooltip")
end
scenarios.overview_suggest_help_era = function() suggestHelp(11509) end
scenarios.overview_suggest_help_forever = function() suggestHelp(16001) end

-- Most targeted (tag and tooltip line) needs the group's targets: Era shows
-- it, Forever never does.
local function mostTargeted(iface)
    local ns = start(iface)
    local tips = recordTips(ns)
    group({ { exists = true, guid = G.grukk }, { exists = true, guid = G.grukk } })
    plateAdd("nameplate1", MOCK.Enemy({ guid = G.grukk, name = "Grukk", combat = true }))
    ns.Overview.Select("combat")
    tick()
    local r = rowOf(ns, "Grukk")
    check(r, "the row")
    r:Fire("OnEnter")
    local tag, line = hasTag(r, "Most targeted"), tips.has("Most targeted by your group:")
    if iface == 16001 then
        check(not tag and not line, "no Most targeted tag or line on Forever")
    else
        check(tag and line, "the Most targeted tag and line on Era")
    end
end
scenarios.overview_most_targeted_era = function() mostTargeted(11509) end
scenarios.overview_most_targeted_forever = function() mostTargeted(16001) end

scenarios.overview_suggest_off_by_default = function()
    local ns = start(16001)
    group({ { exists = true, guid = G.grukk }, { exists = true, guid = G.grukk } })
    plateAdd("nameplate1", MOCK.Enemy({ guid = G.grukk, name = "Grukk", combat = true, marker = 8 }))
    ns.Overview.Select("combat")
    tick()
    check(TALODDB.overviewSuggest == false, "off")
    check(ns.Overview.result.suggested == nil, "nothing suggested while off")
    local r = rowOf(ns, "Grukk")
    check(r, "the row")
    check(r.edgeTone ~= "suggested" and not hasTag(r, "Suggested"), "no Suggested edge or tag while off")
    check(not TALODPanel.sugHit:IsShown(), "no Suggested word in the footer while off")
    -- The facts still show (Forever: the marker; the group's targets can't be counted there).
    check(hasTag(r, "Marked") and hasTag(r, "Marked").tone == "plain", "the fact tag, neutral")
    check(not hasTag(r, "Most targeted"), "no Most targeted tag on Forever")
    -- On: the same unit is suggested.
    TALODDB.overviewSuggest = true
    tick()
    check(ns.Overview.result.suggested and ns.Overview.result.suggested.name == "Grukk", "suggested once on")
    check(r.edgeTone == "suggested" and hasTag(r, "Suggested").tone == "accent", "the Suggested edge and solid accent tag")
end

scenarios.overview_old_save = function()
    local old = { version = "0.34.10", panelShown = true, panelLocked = true, enabled = true,
        overviewTabs = "junk", overviewTab = 7 }
    local ns = start(11509, { db = old })
    check(TALODDB.overviewSuggest == false and TALODDB.overviewNPCs == false and TALODDB.overviewDropWindow == 3, "new keys filled")
    check(ns.Overview.Current().id == "enemies", "an old save opens on the Enemies tab")
    plateAdd("nameplate1", MOCK.Enemy({ level = 20 }))
    check(TALODPanel.rows[1]:IsShown() and TALODPanel.rows[1].entry.name == "Shadowfang", "today's panel row")
    check(TALODPanel.title:GetText() == "Overview", "title: " .. tostring(TALODPanel.title:GetText()))
    slash("panel combat")
    check(ns.Overview.Current().id == "combat", "a junk tab save still takes a tab")
    check(type(TALODDB.overviewTabs) == "table", "the junk replaced")
end

---------------------------------------------------------------------------
-- Tabs and presets
---------------------------------------------------------------------------
local function presets(iface)
    local ns = start(iface)
    TALODDB.overviewNPCs = true
    group({ { exists = true, guid = G.grukk }, nil })
    plateAdd("nameplate1", MOCK.Enemy({ guid = G.grukk, name = "Grukk", combat = true }))
    plateAdd("nameplate2", MOCK.Enemy({ guid = G.lowbie, name = "Lowbie", combat = false }))
    plateAdd("nameplate3", MOCK.Friend({ guid = G.buddy, name = "Buddy" }))
    plateAdd("nameplate4", MOCK.Hostile({ guid = G.kobold, name = "Kobold Vermin", combat = true }))
    local OV = ns.Overview
    local function names()
        local out = {}
        if OV.Current().layout == "enemies" then
            for _, r in ipairs(TALODPanel.rows) do if r:IsShown() and r.entry then out[#out + 1] = r.entry.name end end
        else
            for _, r in ipairs(wideRows(ns)) do out[#out + 1] = r.entry.name end
        end
        table.sort(out)
        return table.concat(out, ",")
    end
    local want = {
        enemies = "Grukk,Lowbie",
        combat = "Grukk,Kobold Vermin",
        group = "Grukk",
        friendly = "Ally,Bally,Buddy",
        all = "Ally,Bally,Buddy,Grukk,Kobold Vermin,Lowbie",
    }
    for _, id in ipairs({ "enemies", "combat", "group", "friendly", "all" }) do
        slash("panel " .. id)
        tick()
        check(OV.Current().id == id, id .. ": selected")
        check(names() == want[id], iface .. " " .. id .. ": " .. names())
        local head = TALODPanel.ovHead
        if id == "enemies" then
            check(not (head and head:IsShown()), "Enemies: today's rows, no column headers")
        else
            check(head and head:IsShown(), id .. ": column headers")
            local cols = {}
            for _, c in ipairs(ns.OverviewUI.layout.cols) do cols[#cols + 1] = c.id end
            local def = OV.Current()
            for _, c in ipairs(OV.COLUMNS) do
                local on = false
                for _, x in ipairs(cols) do if x == c.id then on = true end end
                -- Forever: Targeted by starts folded at the tab's own width.
                local want = (def.cols[c.id] or false) and not (c.id == "by" and iface == 16001)
                check(on == want, id .. ": column " .. c.id)
            end
        end
    end
    -- Show NPCs off: no NPC anywhere.
    TALODDB.overviewNPCs = false
    slash("panel all")
    tick()
    check(names() == "Ally,Bally,Buddy,Grukk,Lowbie", "NPCs off: " .. names())
    -- A typed name and the short word.
    slash("panel friendly")
    check(OV.Current().id == "friendly", "by id")
    slash("panel group targets")
    check(OV.Current().id == "group", "by name")
end

scenarios.overview_tabs_era = function() presets(11509) end
scenarios.overview_tabs_forever = function() presets(16001) end

scenarios.overview_tab_edits = function()
    local ns = start(11509)
    local OV, UI = ns.Overview, ns.OverviewUI
    local menus = recordMenus(ns)
    -- Your own tab: a copy of the current one, named.
    OV.Select("combat")
    local t = UI.AddTab()
    check(t and OV.Def(t.id).custom and OV.Current() == OV.Def(t.id), "added and selected")
    check(MOCK.popup ~= nil, "asks for a name")
    check(OV.Rename(OV.Def(t.id), "Arena"), "renamed")
    check(OV.Find("arena") and OV.Find("arena").id == t.id, "found by its name")
    -- Hide a built-in; Show it again from »; never the last one.
    OV.Hide(OV.Def("friendly"), true)
    local ids = {}
    for _, x in ipairs(OV.Tabs()) do ids[#ids + 1] = x.id end
    check(not table.concat(ids, ","):find("friendly"), "hidden: " .. table.concat(ids, ","))
    slash("panel friendly")
    check(OV.Current().id == "friendly", "typed: shown again")
    -- Move left / Move right: one place, never past the ends.
    local before = OV.Tabs(true)
    local pos
    for i, x in ipairs(before) do if x.id == t.id then pos = i end end
    check(OV.Move(OV.Def(t.id), -1), "moved")
    for i, x in ipairs(OV.Tabs(true)) do if x.id == t.id then check(i == pos - 1, "moved left") end end
    check(OV.Move(OV.Def(t.id), 1), "moved back")
    for i, x in ipairs(OV.Tabs(true)) do if x.id == t.id then check(i == pos, "moved right") end end
    local first = OV.Tabs(true)[1]
    check(OV.Move(first, -1) == false and OV.Tabs(true)[1].id == first.id, "the first tab stays first")
    local all = OV.Tabs(true)
    local last = all[#all]
    check(OV.Move(last, 1) == false and OV.Tabs(true)[#all].id == last.id, "the last tab stays last")
    -- Columns: Range and Name stay on.
    OV.Toggle(OV.Def(t.id), "cols", "range")
    check(OV.Def(t.id).cols.range and OV.Def(t.id).cols.name, "Range and Name always on")
    OV.Delete(OV.Def(t.id))
    check(OV.Def(t.id) == nil, "deleted")
    check(OV.Current().id ~= t.id, "back on a tab that exists")
    -- At most three of your own.
    for _ = 1, 4 do OV.Add() end
    local n = 0
    for _, x in ipairs(OV.Tabs(true)) do if x.custom then n = n + 1 end end
    check(n == OV.MAX_CUSTOM, "three of your own")
    check(menus, "menus")
end

---------------------------------------------------------------------------
-- The tab strip's fold and the narrow piece
---------------------------------------------------------------------------
scenarios.overview_strip_fold = function()
    local ns = start(11509)
    local UI = ns.OverviewUI
    local menus = recordMenus(ns)
    plateAdd("nameplate1", MOCK.Enemy({ level = 20 }))
    local strip = TALODPanel.ovStrip
    check(strip and strip:IsShown(), "the strip on the Enemies tab")
    -- The mock's text is 100 wide: two tabs fit 344, the rest fold into ».
    check(strip.shown == 2 and #strip.folded == 3, "folded: " .. strip.shown .. " / " .. #strip.folded)
    check(strip.more:IsShown() and not strip.add:IsShown(), "» instead of +")
    strip.more:Fire("OnClick")
    check(menus.item("Friendly") and menus.item("All") and menus.item("Group targets"), "the folded tabs in »")
    check(menus.item("Add a tab"), "Add a tab in »")
    menus.item("All").pick()
    check(ns.Overview.Current().id == "all", "picked from »")
    -- A wide tab: the strip is wider, more tabs fit.
    tick()
    check(#strip.folded < 3, "wider on a column tab: " .. #strip.folded)
    -- Right-click a tab: its menu.
    strip.tabs[1]:Fire("OnClick", "RightButton")
    check(menus.menu and menus.menu.title == strip.tabs[1].def.name, "a tab's menu")
    check(UI, "ui")
end

scenarios.overview_narrow = function()
    local ns = start(16001)
    local UI = ns.OverviewUI
    fixture(ns, 16001)
    TALODDB.overviewSuggest = false
    UI.maxWidth = 1200
    tick()
    -- Forever: Targeted by starts folded (its counts can't be read here).
    local shownBy = false
    for _, c in ipairs(UI.layout.cols) do if c.id == "by" then shownBy = true end end
    check(not UI.layout.narrow and UI.layout.folded == 1 and not shownBy, "wide: every column but Targeted by")
    check(TALODPanel.ovHead.more:IsShown() and TALODPanel.ovHead.more.text:GetText():find("+1 columns", 1, true),
        "Targeted by in +1 columns")
    -- Wide enough for it too: shown, it reads "?" in the unknown tone.
    TALODDB.overviewWidth = 1200
    ns.Refresh()
    tick()
    shownBy = false
    for _, c in ipairs(UI.layout.cols) do if c.id == "by" then shownBy = true end end
    check(shownBy and UI.layout.folded == 0, "1200 wide: Targeted by shown")
    check(rowOf(ns, "Grukk").by:GetText() == ns.ColorCode("unknown") .. "?|r", "Targeted by reads ?: " .. tostring(rowOf(ns, "Grukk").by:GetText()))
    TALODDB.overviewWidth = nil
    ns.Refresh()
    UI.maxWidth = 420
    tick()
    local L = UI.layout
    check(L.narrow and L.folded > 0, "narrow: " .. tostring(L.folded) .. " folded")
    check(L.width <= 420, "fits: " .. L.width)
    local head = TALODPanel.ovHead
    check(head.more:IsShown() and head.more.text:GetText():find("+" .. L.folded .. " columns", 1, true), "+N columns")
    local on = {}
    for _, c in ipairs(L.cols) do on[c.id] = true end
    check(on.range and on.name, "Range and Name never fold")
    -- A folded column is gone whole: no cell of it on any row.
    for _, r in ipairs(wideRows(ns)) do
        if not on.casting then check(not r.casting:IsShown(), "casting hidden whole") end
        if not on.target then check(not r.target:IsShown(), "target hidden whole") end
        if not on.by then check(not r.by:IsShown(), "by hidden whole") end
        if not on.power then check(not r.power:IsShown(), "power hidden whole") end
        if not on.health then check(not r.health:IsShown(), "health hidden whole") end
    end
    -- Suggest on keeps Tags (the suggestion lives there).
    TALODDB.overviewSuggest = true
    UI.maxWidth = 300
    tick()
    on = {}
    for _, c in ipairs(UI.layout.cols) do on[c.id] = true end
    check(on.tags, "Tags kept while suggestions are on")
    UI.maxWidth = nil
end

---------------------------------------------------------------------------
-- Menus
---------------------------------------------------------------------------
scenarios.overview_menus = function()
    local ns = start(11509)
    local OV, UI = ns.Overview, ns.OverviewUI
    local menus = recordMenus(ns)
    TALODDB.overviewNPCs = false
    UI.TabMenu(TALODPanel, OV.Def("combat"))
    local m = menus.menu
    check(m.title == "Combat" and m.sub == "built-in tab", "title and sub")
    local checks = 0
    for _, it in ipairs(m.items) do if it.check ~= nil then checks = checks + 1 end end
    check(checks == #OV.KINDS + #OV.ONLY, "check rows: " .. checks)
    local npc = menus.item("Hostile NPCs")
    check(npc.disabled and npc.why == "NPCs are off in Settings", "Hostile NPCs disabled with its reason")
    check(menus.item("Rename").disabled and menus.item("Hide this tab"), "a built-in: Rename off, Hide")
    check(not menus.item("Delete"), "a built-in is never deleted")
    menus.item("Only in combat").pick()
    check(not OV.Def("combat").only.combat, "a check row toggles")
    TALODDB.overviewNPCs = true
    UI.TabMenu(TALODPanel, OV.Def("combat"))
    check(not menus.item("Hostile NPCs").disabled, "NPCs on: the row works")
    -- An added tab: Rename / Move / Delete.
    local t = OV.Add()
    UI.TabMenu(TALODPanel, OV.Def(t.id))
    check(menus.menu.sub == "your tab", "your tab")
    for _, label in ipairs({ "Rename", "Move left", "Delete" }) do
        check(menus.item(label) and not menus.item(label).disabled and menus.item(label).pick, label .. " on an added tab")
    end
    check(menus.item("Move") == nil, "no plain Move row")
    -- The added tab is the last: Move right is off, with its reason.
    local right = menus.item("Move right")
    check(right and right.disabled and right.why == "already last", "Move right: already last")
    -- Moved to the front: Move left is off.
    while OV.Move(OV.Def(t.id), -1) do end
    UI.TabMenu(TALODPanel, OV.Def(t.id))
    local left = menus.item("Move left")
    check(left and left.disabled and left.why == "already first", "Move left: already first")
    check(menus.item("Move right") and not menus.item("Move right").disabled, "Move right on")
    -- The column menu: Range and Name always on; Tags locked while suggestions are on.
    UI.ColumnMenu(TALODPanel, OV.Def("combat"))
    check(menus.item("Range").check and menus.item("Range").disabled, "Range always on")
    check(menus.item("Name").check and menus.item("Name").disabled, "Name always on")
    check(not menus.item("Tags").disabled, "Tags free while suggestions are off")
    TALODDB.overviewSuggest = true
    UI.ColumnMenu(TALODPanel, OV.Def("combat"))
    local tags = menus.item("Tags")
    check(tags.disabled and tags.check and tags.why == "kept while Suggest a target is on", "Tags locked while suggestions are on")
end

---------------------------------------------------------------------------
-- The target buttons: placed only out of combat; queued in combat.
---------------------------------------------------------------------------
local function secureRun(iface)
    local ns = start(iface)
    group(nil)
    plateAdd("nameplate1", MOCK.Enemy({ guid = G.grukk, name = "Grukk", combat = true }))
    ns.Overview.Select("combat")
    tick()
    local live = secureShown()
    check(#live == 1 and live[1]:GetAttribute("unit") == "nameplate1", "one target button out of combat")
    -- Every secure button records what is done to it in combat.
    local touched = {}
    local function watch(b)
        if b._watched then return end
        b._watched = true
        for _, m in ipairs({ "SetAttribute", "Show", "SetAllPoints", "SetPoint" }) do
            local orig = b[m]
            b[m] = function(self, ...)
                if MOCK.lockdown then touched[#touched + 1] = m end
                return orig(self, ...)
            end
        end
    end
    for _, f in ipairs(MOCK.frames) do if f._template == "SecureActionButtonTemplate" then watch(f) end end
    local made = #MOCK.frames
    fight()
    check(#secureShown() == 0, "hidden in combat")
    -- Rows change in combat: a second unit, the first one's plate goes.
    plateAdd("nameplate2", MOCK.Enemy({ guid = G.lowbie, name = "Lowbie", combat = true }))
    plateRemove("nameplate1")
    plateAdd("nameplate1", MOCK.Enemy({ guid = G.zenna, name = "Zenna", combat = true }))
    tick()
    check(#wideRows(ns) >= 2, "listed in combat")
    for i = made + 1, #MOCK.frames do
        check(MOCK.frames[i]._template ~= "SecureActionButtonTemplate", "no target button made in combat")
    end
    check(#touched == 0, "no target button touched in combat: " .. table.concat(touched, ","))
    check(#secureShown() == 0, "still hidden")
    check(ns.Panel.pendingClicks == true, "queued for the end of combat")
    -- Hover in combat: no "Click: target".
    local tips = recordTips(ns)
    local r = wideRows(ns)[1]
    r:Fire("OnEnter")
    check(not tips.has("Click: target"), "no click hint in combat")
    local hint = tips.has("In combat: click the nameplate to target.")
    check(hint and hint[1] == "Hint", "says how to target in combat, as a hint")
    check(not tips.has("Click the nameplate to target in combat"), "the old wording is gone")
    r:Fire("OnLeave")
    calm()
    check(ns.Panel.pendingClicks == false, "the queue ran")
    live = secureShown()
    local inView = 0
    for _, row in ipairs(wideRows(ns)) do if row.entry.unit then inView = inView + 1 end end
    check(#live == inView and inView == 2, "a button per row in view after combat: " .. #live .. " / " .. inView)
    local units = {}
    for _, b in ipairs(live) do units[b:GetAttribute("unit")] = b.entry and b.entry.name end
    check(units.nameplate1 == "Zenna" and units.nameplate2 == "Lowbie", "each on its row's unit")
    live[1]:Fire("OnEnter")
    check(tips.has("Click: target"), "out of combat: Click: target")
end

-- Forever hides enemy plates' health and power even out of combat (real
-- client reading): the bar takes the hidden value as it is and fills; the
-- text stays "? HP" / "?". Only a widget that refuses it leaves the hatch.
scenarios.overview_hidden_bars = function()
    MOCK.barsTakeSecrets = true
    local ns = start(16001)
    fixture(ns, 16001)
    fight()
    local kobold = rowOf(ns, "Kobold Vermin")
    local bar = kobold.health.bar
    check(bar:IsShown(), "hidden health: the bar shows")
    local lo, hi = bar:GetMinMaxValues()
    check(lo == 0 and hi == 100 and bar:GetValue() == 50, "hidden health: the bar holds 50 of 100, got "
        .. tostring(bar:GetValue()) .. " of " .. tostring(hi))
    check(not kobold.health.hatch:IsShown(), "hidden health: no hatch over a drawn bar")
    local t4 = ns.SecretDisplay.NEUTRAL
    local bc = bar._barColor or {}
    local cr, cg, cb = bc[1], bc[2], bc[3]
    check(cr == t4[1] and cg == t4[2] and cb == t4[3], "hidden health in a fight: the neutral fill (t4), never a band")
    local unknown = ns.ColorCode("unknown")
    check(kobold.health.text:GetText() == unknown .. "? HP|r", "hidden health: the text stays ? HP")
    local morth = rowOf(ns, "Morth")
    check(morth.power.bar:IsShown() and morth.power.bar:GetValue() == 500, "hidden power: the bar holds 500")
    check(not morth.power.hatch:IsShown(), "hidden power: no hatch over a drawn bar")
    check(morth.power.text:GetText() == unknown .. "?|r", "hidden power: the text stays ?")
    -- Readable again: the bar goes back to fractions.
    MOCK.units.nameplate6.secret = nil
    tick()
    lo, hi = bar:GetMinMaxValues()
    check(hi == 1 and math.abs(bar:GetValue() - 0.5) < 1e-6, "readable again: fraction 0.5 of 1")
    check(kobold.health.text:GetText() == "50 / 100", "readable again: 50 / 100, got " .. tostring(kobold.health.text:GetText()))
end

scenarios.overview_secure_era = function() secureRun(11509) end
scenarios.overview_secure_forever = function() secureRun(16001) end

---------------------------------------------------------------------------
-- Hidden values: "?" in the unknown tone; never suggested.
---------------------------------------------------------------------------
scenarios.overview_hidden = function()
    local ns = start(16001)
    fixture(ns, 16001)
    fight()
    local unknown = ns.ColorCode("unknown")
    local zenna = rowOf(ns, "Zenna")
    check(zenna.casting:GetText() == ns.Style.HEX.white .. "Casting|r " .. unknown .. "?|r", "hidden cast: Casting ?, got " .. tostring(zenna.casting:GetText()))
    local kobold = rowOf(ns, "Kobold Vermin")
    check(kobold.health.text:GetText() == unknown .. "? HP|r" and kobold.health.hatch:IsShown(), "hidden health: ? HP, hatched")
    check(hasTag(kobold, "NPC"), "the NPC tag")
    local morth = rowOf(ns, "Morth")
    check(morth.power.text:GetText() == unknown .. "?|r", "hidden power: ?")
    check(morth.target:GetText() == unknown .. "?|r", "hidden target: ?")
    local veiled = rowOf(ns, "Veiled")
    check(veiled.edgeTone == "unknown", "hidden hostility: the unknown edge")
    check(hasTag(veiled, "enemy?") and hasTag(veiled, "enemy?").tone == "unknown", "the enemy? tag")
    -- Forever: the suggestion reads raid markers and "Targeting you" only.
    -- Lowbie's skull wins; Veiled (hostility hidden) is the one left out.
    local res = ns.Overview.result
    check(res.suggested and res.suggested.name == "Lowbie", "the skull suggested: " .. tostring(res.suggested and res.suggested.name))
    check(res.hidden == 1, "only the hidden hostility left out: " .. res.hidden)
    -- A member's target hidden: no group input on Forever, nothing changes.
    MOCK.units.party2target = { exists = true, guid = G.grukk, secret = { guid = true } }
    tick()
    check(res.suggested and res.suggested.name == "Lowbie", "a hidden member target: still the skull")
    check(res.hidden == 1, "a hidden member target leaves nobody out: " .. res.hidden)
    check(ns.Overview.ByText(rowOf(ns, "Grukk").entry) == unknown .. "?|r", "Targeted by: ? in the unknown tone")
    -- The skull's marker hidden: left out; Grukk, plainly targeting you, is next.
    MOCK.units.party2target = { exists = true, guid = G.grukk }
    MOCK.units.nameplate2.secret = { marker = true }
    tick()
    check(res.suggested and res.suggested.name == "Grukk", "a hidden marker: Grukk (targeting you) instead")
    check(res.hidden == 2, "the hidden marker counted: " .. res.hidden)
    check(hasTag(rowOf(ns, "Lowbie"), "marker") and hasTag(rowOf(ns, "Lowbie"), "marker").tone == "unknown", "the marker tag says ?")
    -- Grukk's own target hidden: never read as "you", never left out for it.
    MOCK.units.nameplate1target = { exists = MOCK.Secret(true), guid = "Player-1-0P01", secret = { guid = true } }
    tick()
    check(res.suggested == nil, "a hidden target: not suggested as targeting you")
    check(res.hidden == 2, "a hidden target leaves nobody out: " .. res.hidden)
    -- Hostility hidden but the whole group on it: not suggested.
    MOCK.units.nameplate1target = nil
    MOCK.units.party1target = { exists = true, guid = G.veiled }
    MOCK.units.party2target = { exists = true, guid = G.veiled }
    tick()
    check(res.suggested == nil or res.suggested.name ~= "Veiled", "hidden hostility: not suggested")
end

---------------------------------------------------------------------------
-- Traces (both clients): what each row, footer and menu shows, its tones,
-- and the checks on every trace. TALOD_OV_TRACE names a file to write.
---------------------------------------------------------------------------
local TRACE_CHAR = 5.5   -- GameFontHighlightSmall, an average letter's width in UI units

local MARKER_WORD = { "star", "circle", "diamond", "triangle", "moon", "square", "cross", "skull" }
local function iconWord(path)
    local n = path:match("UI%-RaidTargetingIcon_(%d)")
    if n then return "[" .. MARKER_WORD[tonumber(n)] .. " icon]" end
    if path:find("Arrow%-Up") then return "[sort arrow up]" end
    if path:find("Arrow%-Down") then return "[sort arrow down]" end
    return "[icon]"
end

local function visibleText(s)
    s = tostring(s or "")
    s = s:gsub("|T([^|]*)|t", iconWord):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return s
end

-- An icon is 12 units wide; a letter TRACE_CHAR.
local function estWidth(s, char)
    s = tostring(s or "")
    local icons = select(2, s:gsub("|T[^|]*|t", ""))
    local plain = s:gsub("|T[^|]*|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local chars = #(plain:gsub("[\128-\191]", ""))
    return chars * (char or TRACE_CHAR) + icons * 12
end
local TRACE_CHAR_SMALL = 4.6   -- the 9 pt detail-line font

-- Text widths from the letters (the mock's are all 100): the strip folds
-- and tags wrap as in the game, near enough.
local function realisticWidths()
    local fs = TALODPanel:CreateFontString()
    local index = getmetatable(fs).__index
    for i = 1, 20 do
        local name, value = debug.getupvalue(index, i)
        if name == "Widget" then
            value.GetStringWidth = function(self) return estWidth(self._text) end
            return true
        end
        if not name then break end
    end
    return false
end

-- A bar's fill colour as #rrggbb (the health bands).
local function barHex(bar)
    local c = bar._barColor or { 1, 1, 1 }
    return string.format("#%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

local function tracer(ns, iface)
    local tr = { out = {}, problems = {} }
    local names = {}
    local function name(hex, label) if hex and not names[hex:lower()] then names[hex:lower()] = label end end
    name(ns.ColorCode("safe"), "GAIN-GREEN")
    name(ns.ColorCode("unknown"), "unknown")
    name(ns.ColorCode("danger"), "danger")
    name(ns.ColorCode("threshold"), "threshold")
    name(ns.Style.HEX.muted, "muted")
    name(ns.Style.HEX.white, "white")
    name(ns.Style.ToneHex("accent"), "accent")
    name(ns.Style.ToneHex("t3"), "t3")
    name(ns.Hex(ns.COLORS.dim), "dim")
    function tr.toned(text, base)
        text = tostring(text or "")
        text = text:gsub("|T[^|]*UI%-RaidTargetingIcon_(%d)[^|]*|t", "[marker %1]"):gsub("|T[^|]*|t", "[icon]")
        local res, i, tone = {}, 1, base or "plain"
        local cur = tone
        while i <= #text do
            local a, b = text:find("|c%x%x%x%x%x%x%x%x", i)
            local r1 = text:find("|r", i, true)
            local nxt = math.min(a or math.huge, r1 or math.huge)
            local piece = nxt == math.huge and text:sub(i) or text:sub(i, nxt - 1)
            if piece:find("%S") then res[#res + 1] = "<" .. cur .. ">" .. piece end
            if nxt == math.huge then break end
            if a == nxt then
                local hex = text:sub(a, b):lower()
                cur = names[hex] or ("#" .. hex:sub(5))
                i = b + 1
            else
                cur, i = tone, r1 + 2
            end
        end
        return table.concat(res, "")
    end
    function tr.line(s) tr.out[#tr.out + 1] = s end
    function tr.problem(s) tr.problems[#tr.problems + 1] = s tr.line("  !! " .. s) end
    -- One cell: its text with tones, flagged when it may not fit.
    -- note: an annotation such as "[hatched]", left out of the width estimate.
    function tr.cell(label, text, width, base, note, char)
        local s = "  " .. label .. ": " .. tr.toned(text, base) .. (note or "")
        local need = estWidth(text, char)
        if width and need > width then s = s .. string.format("   [CUT? needs ~%d of %d, estimate]", need, width) end
        if tostring(text):lower():find(ns.ColorCode("safe"):lower(), 1, true) then tr.problem(label .. ": gain green") end
        tr.line(s)
    end
    function tr.tags(r)
        local parts = {}
        for _, t in ipairs(tagsOf(r)) do
            local text = visibleText(t.text)
            local tone = t.tone == "plain" and "fact,white" or t.tone
            parts[#parts + 1] = "[" .. tone .. ": " .. text .. "]"
        end
        if r.tagMore:IsShown() then parts[#parts + 1] = tr.toned(r.tagMore:GetText()) end
        return table.concat(parts, " ")
    end
    function tr.row(r, L, i)
        local e = r.entry
        tr.line(string.format(" row %d  edge=%s%s  alpha=%.2f%s", i, tostring(r.edgeTone or "none"),
            r.edgeTone and (" (width " .. r.accent:GetWidth() .. ")") or "", r:GetAlpha(),
            r.outline[1]:IsShown() and "  [white outline: your target]" or ""))
        for _, c in ipairs(L.cols) do
            if c.id == "range" then tr.cell("Range", r.range:GetText(), c.w)
            elseif c.id == "name" then
                tr.cell("Name", ((r.name and r.name:GetText()) or e.name or "?") .. " " .. visibleText(r.level:GetText()), c.w - 16, e.classFile and ("class " .. e.classFile) or "plain")
            elseif c.id == "health" then
                tr.cell("Health", r.health.text:GetText(), c.w, nil, (r.health.hatch:IsShown() and "  [hatched]" or "")
                    .. (r.health.bar:IsShown() and ("  [bar " .. barHex(r.health.bar) .. "]") or ""))
            elseif c.id == "power" then
                tr.cell("Power", r.power.text:GetText(), c.w, nil, r.power.hatch:IsShown() and "  [hatched]" or "")
            elseif c.id == "casting" then tr.cell("Casting", r.casting:GetText(), c.w)
            elseif c.id == "target" then tr.cell("Target", r.target:GetText(), c.w)
            elseif c.id == "by" then tr.cell("Targeted by", r.by:GetText(), c.w)
            elseif c.id == "tags" then tr.line("  Tags: " .. tr.tags(r))
            elseif c.id == "auras" then tr.line("  Auras: (icons)")
            end
        end
    end
    -- The checks on every trace.
    function tr.checkRows(rows, opts)
        local sugRows = 0
        for _, r in ipairs(rows) do
            local e = r.entry
            local list = ns.ListOf(e.key)
            local want = (ns.Overview.IsSuggested(e) and "suggested") or ((list == "kos" or e.vanished) and "danger")
                or (list == "avoid" and "threshold") or (e.hostile == nil and "unknown")
                or ((ns.Overview.result.most == e or ns.Overview.result.losing == e or ns.Overview.result.marked == e) and "fact") or nil
            if r.edgeTone ~= want then tr.problem(e.name .. ": edge " .. tostring(r.edgeTone) .. ", by priority " .. tostring(want)) end
            for _, t in ipairs(tagsOf(r)) do
                local text = visibleText(t.text)
                if text:find("Suggested") then
                    sugRows = sugRows + 1
                    if t.tone ~= "accent" then tr.problem("Suggested tag not solid accent") end
                    if r.edgeTone ~= "suggested" then tr.problem("Suggested tag without its edge") end
                elseif text:find("Most targeted") or text:find("Losing HP") or text:find("Marked") then
                    if t.tone ~= "plain" then tr.problem("fact tag " .. text .. " in " .. tostring(t.tone)) end
                end
            end
            if r.edgeTone == "suggested" and not hasTag(r, "Suggested") then tr.problem("Suggested edge without its tag") end
        end
        if opts.suggestOff and sugRows > 0 then tr.problem("a Suggested tag with the setting off") end
        if sugRows > 1 then tr.problem("more than one Suggested row") end
        if opts.combat and #secureShown() > 0 then tr.problem("a target button shown in combat") end
        return sugRows
    end
    function tr.footer()
        local f = TALODPanel
        if f.combatTag:IsShown() then tr.line("  footer tag: [danger: " .. tostring(f.combatTag:GetText()) .. "]  (danger tint 0.10 behind the footer)") end
        if not f.footer:IsShown() then tr.line("  footer: none (out of combat with no target, as on today's panel)") end
        if f.footer:IsShown() then tr.cell("footer left", f.footer:GetText(), f:GetWidth() - 18 - (f.combatTag:IsShown() and 70 or 0) - estWidth(f.footerRight:GetText())) end
        if f.footerRight:IsShown() and f.footerRight:GetText() ~= "" then tr.cell("footer right", f.footerRight:GetText()) end
        if f.sugHit:IsShown() then tr.cell("suggested line", f.sug:GetText(), f:GetWidth() - 18) end
    end
    function tr.tooltip(rec, title)
        tr.line("  tooltip" .. (title and (" (" .. title .. ")") or "") .. ":")
        for _, l in ipairs(rec.lines) do
            if l[1] == "Pair" then tr.line("    " .. l[2] .. ": " .. tr.toned(l[3]))
            else tr.line("    " .. l[1]:lower() .. " <" .. tostring(l[3] or (l[1] == "Note" and "muted") or (l[1] == "Hint" and "hint") or "text") .. "> " .. tr.toned(l[2])) end
        end
    end
    function tr.wide(title, opts)
        local L = ns.OverviewUI.layout
        tr.line("")
        tr.line(title)
        tr.line(string.format("  piece %d wide, %s, %d column(s) folded; tab %s", TALODPanel:GetWidth(), L.narrow and "narrow" or "wide",
            L.folded, ns.Overview.Current().name))
        tr.strip()
        local heads = {}
        for i, c in ipairs(L.cols) do
            local b = TALODPanel.ovHead.cells[i]
            local t = visibleText(b.text:GetText())
            heads[#heads + 1] = t .. ((estWidth(b.text:GetText()) > c.w) and " [CUT?]" or "")
        end
        if TALODPanel.ovHead.more:IsShown() then heads[#heads + 1] = tr.toned(TALODPanel.ovHead.more.text:GetText()) end
        tr.line("  headers: " .. table.concat(heads, " | "))
        tr.line("  count: " .. tr.toned(TALODPanel.count:GetText()))
        local rows = wideRows(ns)
        for i, r in ipairs(rows) do tr.row(r, L, i) end
        tr.footer()
        tr.checkRows(rows, opts or {})
        return rows
    end
    function tr.strip()
        local s = TALODPanel.ovStrip
        local parts = {}
        for _, b in ipairs(s.tabs) do if b:IsShown() then parts[#parts + 1] = tr.toned(b.text:GetText()) .. (b.line:IsShown() and " (current, accent underline)" or "") end end
        if s.add:IsShown() then parts[#parts + 1] = "+" end
        if s.more:IsShown() then
            local f = {}
            for _, t in ipairs(s.folded) do f[#f + 1] = t.name end
            parts[#parts + 1] = "» (" .. table.concat(f, ", ") .. ")"
        end
        tr.line("  strip: " .. table.concat(parts, "  "))
    end
    function tr.write(path)
        local fh = io.open(path, "wb")
        if not fh then return false end
        fh:write(table.concat(tr.out, "\n"), "\n")
        fh:close()
        return true
    end
    tr.line("==== Client " .. iface .. (iface == 16001 and " (Forever: the game hides values)" or " (Classic Era: nothing hidden)") .. " ====")
    tr.line("Tones: <tone>text. fact,white = the neutral fact tag. [CUT? ...] = the letters may not fit (estimated "
        .. TRACE_CHAR .. " per letter, " .. TRACE_CHAR_SMALL .. " on the 9 pt detail line; an estimate, so a flag is a prompt to look in game, not a proven cut); none means it fits.")
    return tr
end

local function menuTrace(tr, menu)
    tr.line("  menu: " .. tostring(menu.title) .. (menu.sub and ("  (" .. menu.sub .. ")") or ""))
    for _, it in ipairs(menu.items) do
        if it.header then tr.line("    -- " .. it.header .. " --")
        else
            local s = "    "
            if it.check ~= nil then s = s .. (it.check and "[x] " or "[ ] ") end
            s = s .. tostring(it.label)
            if it.selected then s = s .. "  (selected)" end
            if it.disabled then s = s .. "  (disabled" .. (it.why and (": " .. it.why) or "") .. ")" end
            for _, n in ipairs(it.notes or {}) do s = s .. "  <" .. tostring(n[2]) .. ">" .. n[1] end
            if it.tone then s = s .. "  <" .. it.tone .. ">" end
            tr.line(s)
        end
    end
end

local function traces(iface)
    local ns = start(iface)
    local forever = iface == 16001
    realisticWidths()
    local tips, menus = recordTips(ns), recordMenus(ns)
    local tr = tracer(ns, iface)
    fixture(ns, iface)
    setTarget(MOCK.units.nameplate2)

    -- 1. The Combat tab in a fight.
    fight()
    local rows = tr.wide("1. Combat tab in a fight (Suggest a target on)", { combat = true })
    tr.line("  pinged: not drawn. No ping can be read for a unit (see the spec gaps); no row claims one.")
    if not forever then tr.line("  hostility hidden / power and target hidden / NPC health ?: the Era client hides none of these; the rows show the values.") end
    check(#rows >= (forever and 7 or 5), "rows in the fight: " .. #rows)
    -- One footer string in a fight: with a target its line replaces the hint (Design, 0.36.10).
    check(tostring(TALODPanel.footer:GetText()):find("Target") ~= nil and not TALODPanel.footerRight:IsShown(),
        "the combat footer: the target line alone")
    check(TALODPanel.combatTag:IsShown() and TALODPanel.footerBg:IsShown(), "the In combat tag and the danger tint")
    rowOf(ns, "Grukk"):Fire("OnEnter")
    tr.tooltip(tips, forever and "hover Grukk, in combat" or "hover Grukk, the Suggested row, in combat")
    -- Most targeted (tag and line) is Era's; Forever can't count the group's targets.
    if forever then
        check(not hasTag(rowOf(ns, "Grukk"), "Most targeted") and not tips.has("Most targeted by your group"), "no Most targeted on Forever")
    else
        check(hasTag(rowOf(ns, "Grukk"), "Most targeted"), "Most targeted tag on Era")
    end
    check(not tips.has("Click: target"), "no click hint in combat")
    rowOf(ns, "Lowbie"):Fire("OnEnter")
    tr.tooltip(tips, forever and "hover Lowbie, the Suggested row (skull), in combat" or "hover Lowbie, in combat")
    check(not tips.has("Click: target"), "no click hint in combat (2)")
    if #secureShown() > 0 then tr.problem("a target button in combat") end

    -- 2. Out of combat.
    calm()
    rows = tr.wide("2. Same tab out of combat", {})
    local btn
    for _, b in ipairs(secureShown()) do if b.entry and b.entry.name == "Lowbie" then btn = b end end
    check(btn, "a target button on Lowbie's row")
    btn:Fire("OnEnter")
    tr.tooltip(tips, "hover Lowbie's row out of combat (the target button)")
    check(tips.has("Click: target"), "Click: target")
    check(TALODPanel.footerRight:GetText():find("click a name to target", 1, true), "the footer's click a name to target")

    -- 3. No suggestion.
    if forever then
        -- Forever reads markers and "Targeting you" only: hide both.
        MOCK.units.nameplate2.secret = { marker = true }
        MOCK.units.nameplate1target = { exists = MOCK.Secret(true), guid = "Player-1-0P01", secret = { guid = true } }
    else
        MOCK.units.party1target, MOCK.units.party2target = nil, nil
        MOCK.units.nameplate2.marker = nil
        setTarget(nil)
    end
    tick()
    tr.wide("3a. No suggestion (Suggest a target on)", {})
    check(TALODPanel.sugHit:IsShown(), "Suggested none")
    TALODPanel.sugHit:Fire("OnEnter")
    tr.tooltip(tips, "hover Suggested none")
    TALODPanel.sugHit:Fire("OnLeave")
    if forever then
        check(TALODPanel.sug:GetText():find("units left out", 1, true), "N units left out")
        MOCK.units.nameplate2.secret = nil
        MOCK.units.nameplate1target = nil
    else
        group({ { exists = true, guid = G.grukk }, { exists = true, guid = G.grukk } })
        MOCK.units.nameplate2.marker = 8
        setTarget(MOCK.units.nameplate2)
    end
    TALODDB.overviewSuggest = false
    tick()
    local off = tr.wide("3b. Suggest a target off (the default)", { suggestOff = true })
    check(not TALODPanel.sugHit:IsShown(), "no Suggested word while off")
    for _, r in ipairs(off) do check(r.edgeTone ~= "suggested" and not hasTag(r, "Suggested"), "no Suggested while off") end
    TALODDB.overviewSuggest = true

    -- 4. The Enemies tab.
    ns.Overview.Select("enemies")
    tick()
    tr.line("")
    tr.line("4. Enemies tab (today's panel; the board draws 336 wide, the piece stays " .. TALODPanel:GetWidth() .. ")")
    tr.strip()
    tr.line("  title: " .. tostring(TALODPanel.title:GetText()) .. "   count: " .. tr.toned(TALODPanel.count:GetText()))
    for i, r in ipairs(TALODPanel.rows) do
        if r:IsShown() and r.entry then
            local e = r.entry
            tr.line(string.format(" row %d  edge=%s%s  alpha=%.2f", i, tostring(r.edgeTone or "none"),
                r.edgeTone and (" (width " .. r.accent:GetWidth() .. ")") or "", r:GetAlpha()))
            tr.cell("Name", e.name .. " " .. visibleText(r.level:GetText()), 98, "class")
            tr.cell("Info", r.info:GetText(), r.info:GetWidth())
            tr.cell("Range", r.dist:GetText(), r.dist:GetWidth())
            tr.cell("Seen", r.age:GetText(), r.age:GetWidth())
            -- Range: its 62 minimum, and its words never cut.
            check(r.dist:GetWidth() >= 62, "Enemies Range at least 62: " .. r.dist:GetWidth())
            check(estWidth(r.dist:GetText()) <= r.dist:GetWidth(), "Enemies Range fits: " .. visibleText(r.dist:GetText()))
            if r.detail:IsShown() then
                tr.cell("Detail health", r.detail.hpText:GetText(), 90, nil, r.detail.hatch:IsShown() and "  [hatched]" or "", TRACE_CHAR_SMALL)
                tr.cell("Detail tags", r.detail.tags:GetText(), r.detail.tags:GetWidth(), nil, nil, TRACE_CHAR_SMALL)
            end
            if ns.Overview.IsSuggested(e) then
                check(r.detail.tags:GetText():find("Suggested", 1, true) and r.edgeTone == "suggested", "Suggested in the detail line")
            end
        end
    end
    tr.footer()
    -- The strip at this width with two tabs of your own: the rest fold under ».
    local enemiesDef = ns.Overview.Current()
    local added = { ns.Overview.Add(enemiesDef), ns.Overview.Add(enemiesDef) }
    ns.Overview.Select(enemiesDef.id)
    tick()
    tr.line("  (with two tabs of your own added:)")
    tr.strip()
    check(TALODPanel.ovStrip.more:IsShown(), "» at the Enemies width with added tabs")
    for _, t in ipairs(added) do ns.Overview.Delete(ns.Overview.Def(t.id)) end
    ns.Overview.Select(enemiesDef.id)
    tick()

    -- 5. The narrow Combat tab.
    ns.Overview.Select("combat")
    ns.OverviewUI.maxWidth = 430
    TALODDB.overviewSuggest = false
    tick()
    tr.wide("5a. Narrow Combat tab (430 wide on screen, Suggest a target off)", {})
    check(ns.OverviewUI.layout.folded > 0 and TALODPanel.ovHead.more:IsShown(), "+N columns")
    TALODDB.overviewSuggest = true
    tick()
    tr.wide("5b. Narrow Combat tab (Suggest a target on: Tags stays)", {})
    ns.OverviewUI.maxWidth = nil
    tick()

    -- 6. Menus.
    tr.line("")
    tr.line("6. Menus")
    TALODDB.overviewNPCs = false
    TALODPanel.ovStrip.tabs[2]:Fire("OnClick", "RightButton")
    menuTrace(tr, menus.menu)
    check(menus.item("Hostile NPCs").disabled, "NPCs off: disabled")
    TALODDB.overviewNPCs = true
    local t = ns.Overview.Add()
    ns.OverviewUI.TabMenu(TALODPanel, ns.Overview.Def(t.id))
    menuTrace(tr, menus.menu)
    ns.Overview.Delete(ns.Overview.Def(t.id))
    ns.Overview.Select("combat")
    tick()
    TALODPanel.ovHead.cells[1]:Fire("OnClick", "RightButton")
    menuTrace(tr, menus.menu)
    TALODDB.overviewSuggest = false
    TALODPanel.ovHead.cells[1]:Fire("OnClick", "RightButton")
    tr.line("  (Suggest a target off:)")
    menuTrace(tr, menus.menu)

    -- 7. Settings › Enemies › Overview.
    tr.line("")
    tr.line("7. Settings › Enemies › Overview")
    TALODDB.overviewNPCs, TALODDB.overviewSuggest = false, false
    ns.Options.Open()
    for _, key in ipairs({ "panelShown", "panelLocked", "panelHideEmpty", "panelClickTarget", "panelScale", "panelDetails",
        "overviewNPCs", "overviewSuggest", "panelRows", "overviewDropWindow", "panelFadeSeconds", "panelMaxAuras" }) do
        local label = "?"
        for _, item in ipairs(ns.Options.SETTINGS) do if item.key == key then label = item.label break end end
        local value = key == "overviewNPCs" and false or key == "overviewSuggest" and false or TALODDB[key]
        tr.line(string.format("  %-60s %s", label, tostring(value)))
        if key == "overviewSuggest" then
            local help = "?"
            for _, f in ipairs(MOCK.frames) do
                if f._kind == "FontString" and type(f._text) == "string" and f._text:find("^Marks one row") then help = f._text break end
            end
            tr.line("    help: " .. tr.toned(help, "muted"))
            check(help ~= "?", "Suggest a target has its help line")
        end
        if key == "overviewDropWindow" then tr.line("    choices: 2 s / 3 s / 5 s (default 3 s)") end
    end

    tr.line("")
    tr.line(#tr.problems == 0 and "Checks on every trace: pass (one edge per row by priority; fact tags neutral; Suggested solid accent only; unknowns \"?\" in the unknown tone; no target button in combat; no gain green)."
        or ("Checks: " .. #tr.problems .. " problem(s) above."))
    local path = os.getenv and os.getenv("TALOD_OV_TRACE")
    if path and path ~= "" then tr.write(path:gsub("%%IFACE%%", tostring(iface))) end
    check(#tr.problems == 0, "trace problems: " .. table.concat(tr.problems, "; "))
end

scenarios.overview_traces_era = function() traces(11509) end
scenarios.overview_traces_forever = function() traces(16001) end

-- The resize, the names and the hidden bars as text, for the design review
-- (TALOD_OV_TRACE names the file; %IFACE% becomes the client).
local function sizeTrace(tr, ns)
    local f, UI = TALODPanel, ns.OverviewUI
    local s = f.sizers or {}
    local shown = {}
    for i, label in ipairs({ "right edge", "bottom edge", "corner grip" }) do
        if s[i] and s[i]:IsShown() then shown[#shown + 1] = label end
    end
    local lines = 0
    for _, b in ipairs(f.ovHead.lines or {}) do if b:IsShown() then lines = lines + 1 end end
    local reset = f.floatBar and f.floatBar.between
    tr.line("  resize: " .. (#shown > 0 and table.concat(shown, ", ") or "no edges, no grip") .. "; column lines " .. lines
        .. "; title-bar reset (" .. (reset and reset:IsShown() and "shown" or "hidden") .. ")")
    tr.line("  rows " .. tostring(TALODDB.panelRows) .. ", width saved " .. tostring(TALODDB.overviewWidth or "none (the tab's own)"))
    local _ = UI
end

local function lineState(b)
    local g = b.frame and b.frame.ovGuide
    local gc = g and g._colorTex or {}
    return string.format("line %s|%s: %d px%s, guide %s", b.left, b.right, b.line:GetWidth() or 0,
        (b.line:GetWidth() == 2) and " accent" or " lineStrong",
        (g and g:IsShown()) and string.format("shown (accent, alpha %.1f)", gc[4] or 0) or "hidden")
end

local function traces351(iface)
    local ns = start(iface)
    local forever = iface == 16001
    local UI, P, OV = ns.OverviewUI, ns.Panel, ns.Overview
    realisticWidths()
    local tips, menus = recordTips(ns), recordMenus(ns)
    local tr = tracer(ns, iface)
    fixture(ns, iface)
    TALODDB.overviewSuggest = false
    TALODDB.panelLocked = false
    UI.maxWidth = 1600
    calm()
    ns.Refresh()
    tick()

    -- R. The resize.
    tr.line("")
    tr.line("R. Resize")
    tr.wide("R1. Unlocked at rest (out of combat, the tab's own width)", {})
    sizeTrace(tr, ns)
    local lines = {}
    for _, b in ipairs(TALODPanel.ovHead.lines or {}) do if b:IsShown() then lines[#lines + 1] = b end end
    for _, b in ipairs(lines) do tr.line("  " .. lineState(b)) end
    local hb
    for _, b in ipairs(lines) do if b.left == "health" then hb = b end end
    check(hb, "the Health line")
    hb:Fire("OnEnter")
    tr.line("")
    tr.line("R2. Hovering the Health | Power line")
    tr.line("  " .. lineState(hb))
    tr.tooltip(tips, "the line")
    hb:Fire("OnLeave")
    tr.line("  after leaving: " .. lineState(hb))

    tr.line("")
    tr.line("R3. Dragging a line to the other column's minimum")
    MOCK.cursorX = 500
    hb:Fire("OnMouseDown", "LeftButton")
    MOCK.cursorX = 500 + 2000
    hb:Fire("OnUpdate", 0.02)
    tr.line("  " .. lineState(hb))
    tr.cell("readout", TALODPanel.ovReadout.text:GetText())
    MOCK.cursorX = 500 - 2000
    hb:Fire("OnUpdate", 0.02)
    tr.cell("readout (the other way)", TALODPanel.ovReadout.text:GetText())
    MOCK.cursorX = 500 + 5
    hb:Fire("OnUpdate", 0.02)
    tr.cell("readout (5 px right, both above their minimum)", TALODPanel.ovReadout.text:GetText())
    MOCK.cursorX = 500
    hb:Fire("OnUpdate", 0.02)
    hb:Fire("OnMouseUp", "LeftButton")
    tick()

    TALODDB.overviewWidth = 300
    ns.Refresh()
    tick()
    tr.wide("R4. The piece at 300 wide", {})
    sizeTrace(tr, ns)
    check(UI.layout.folded > 0, "300: columns fold")
    -- Every column at its minimum before another folds; the name keeps 90 after its icon.
    for _, c in ipairs(UI.layout.cols) do check(c.w >= UI.MIN[c.id], "300: " .. c.id .. " " .. c.w .. " at least its minimum") end
    local nc = UI.layout.nameCol
    check(nc and nc.w - 16 >= 90, "300: the name has 90 after its icon: " .. tostring(nc and (nc.w - 16)))
    TALODDB.overviewWidth = 1200
    ns.Refresh()
    tick()
    tr.wide("R5. The piece at 1200 wide", {})
    sizeTrace(tr, ns)

    -- The header menu with both resets: default, then both available.
    TALODDB.overviewWidth = nil
    ns.Refresh()
    tick()
    tr.line("")
    tr.line("R6. The header menu (right-click a header)")
    TALODPanel.ovHead.cells[1]:Fire("OnClick", "RightButton")
    tr.line("  (nothing dragged:)")
    menuTrace(tr, menus.menu)
    TALODDB.overviewWidth, TALODDB.panelRows = 500, 10
    MOCK.cursorX = 500
    hb:Fire("OnMouseDown", "LeftButton")
    MOCK.cursorX = 504
    hb:Fire("OnUpdate", 0.02)
    hb:Fire("OnMouseUp", "LeftButton")
    ns.Refresh()
    tick()
    TALODPanel.ovHead.cells[1]:Fire("OnClick", "RightButton")
    tr.line("  (a line dragged, the piece sized:)")
    menuTrace(tr, menus.menu)
    TALODPanel.floatBar.between:Fire("OnEnter")
    tr.tooltip(tips, "the title bar's reset button")
    TALODPanel.floatBar.between:Fire("OnLeave")
    fight()
    TALODPanel.ovHead.cells[1]:Fire("OnClick", "RightButton")
    tr.line("  (in a fight:)")
    menuTrace(tr, menus.menu)
    tr.line("  in a fight:")
    sizeTrace(tr, ns)
    TALODPanel.floatBar.between:Fire("OnEnter")
    tr.tooltip(tips, "the title bar's reset button, in a fight")
    local last = tips.lines[#tips.lines]
    check(last and tostring(last[2]):find("Resize after combat", 1, true) and tostring(last[2]):find(ns.Style.HEX.muted, 1, true),
        "in a fight the reset's tooltip ends in the muted Resize after combat")
    TALODPanel.floatBar.between:Fire("OnLeave")
    TALODPanel.floatBar.between:Click()
    check(UI.Shared(OV.Current()), "in a fight the reset does nothing")
    calm()
    UI.ResetShares(OV.Current())
    P.ResetSize(true, true)
    tick()

    TALODDB.panelLocked = true
    ns.Refresh()
    tick()
    tr.line("")
    tr.line("R7. Locked")
    sizeTrace(tr, ns)
    local grip = 0
    for _, b in ipairs(TALODPanel.sizers or {}) do if b:IsShown() then grip = grip + 1 end end
    for _, b in ipairs(TALODPanel.ovHead.lines or {}) do if b:IsShown() then grip = grip + 1 end end
    if TALODPanel.floatBar.between:IsShown() then grip = grip + 1 end
    if grip > 0 then tr.problem("locked: a grip, a line or the reset shows") end
    TALODDB.panelLocked = false
    ns.Refresh()
    tick()

    -- N. Names.
    tr.line("")
    tr.line("N. Names")
    local Gd = ns.Guild
    local split = Gd.SplitNames
    Gd.SplitNames = function() return forever end
    plateAdd("nameplate8", MOCK.Enemy({ guid = "Player-4372-0000B001", name = "Lyrah", realm = forever and "Shadeleaf" or nil,
        class = "MAGE", level = 24, combat = true, distance = 21, health = 1500, healthMax = 2000 }))
    plateAdd("nameplate9", MOCK.Enemy({ guid = "Player-4372-0000B002", name = "Brann", class = "WARRIOR", level = 24,
        combat = true, distance = 23, health = 900, healthMax = 2000 }))
    ns.Refresh()
    tick()
    tr.wide("N1. Out of combat, " .. (forever and "Lyrah with a known surname, Brann without" or "Era: first names as today"), {})
    local btn
    for _, b in ipairs(secureShown()) do if b.entry and b.entry.name == "Lyrah" then btn = b end end
    check(btn, "a button on Lyrah's name")
    btn:Fire("OnEnter")
    local r = btn.row
    tr.line("")
    tr.line("N2. Hovering Lyrah's name (out of combat)")
    tr.line(string.format("  name cell: box %s, underline %s%s, row lightens %s; button %d wide on a %d name column",
        r.nameBox and r.nameBox:IsShown() and "shown" or "hidden", r.underline and r.underline:IsShown() and "shown" or "hidden",
        r.underline and r.underline:IsShown() and (" (" .. math.floor(r.underline:GetWidth() + 0.5) .. " px, class colour)") or "",
        r.hover:IsShown() and "yes" or "no", btn:GetWidth(), (function() for _, c in ipairs(UI.layout.cols) do if c.id == "name" then return c.w end end end)()))
    tr.tooltip(tips, "on the name")
    local note
    for _, l in ipairs(tips.lines) do if l[1] == "Note" and tostring(l[2]):find("Mage", 1, true) then note = tostring(l[2]) end end
    check(note and note:find(forever and "^Lyrah Shadeleaf: 24 Mage" or "^Lyrah: 24 Mage"),
        "the note opens with the row's name: " .. tostring(note))
    btn:Fire("OnLeave")
    r:Fire("OnEnter")
    tr.line("")
    tr.line("N3. Hovering elsewhere on Lyrah's row (out of combat)")
    tr.line(string.format("  name cell: box %s, underline %s, row lightens %s",
        r.nameBox and r.nameBox:IsShown() and "shown" or "hidden", r.underline and r.underline:IsShown() and "shown" or "hidden",
        r.hover:IsShown() and "yes" or "no"))
    tr.tooltip(tips, "elsewhere on the row")
    r:Fire("OnLeave")
    TALODDB.panelClickTarget = true
    setTarget(MOCK.units.nameplate2)
    tick()
    tr.line("  footer, with a target:")
    tr.footer()
    fight()
    r = rowOf(ns, "Lyrah")
    r:Fire("OnEnter")
    tr.line("")
    tr.line("N4. In a fight, hovering Lyrah's name")
    tr.line(string.format("  name cell: box %s, underline %s; target buttons shown %d",
        r.nameBox and r.nameBox:IsShown() and "shown" or "hidden", r.underline and r.underline:IsShown() and "shown" or "hidden", #secureShown()))
    tr.tooltip(tips, "in a fight")
    r:Fire("OnLeave")
    tr.footer()
    calm()
    TALODDB.overviewWidth = 300
    ns.Refresh()
    tick()
    tr.wide("N5. A cut name at 300 wide", {})
    TALODDB.overviewWidth = nil
    plateRemove("nameplate8")
    plateRemove("nameplate9")
    Gd.SplitNames = split
    ns.Refresh()
    tick()

    -- B. Health and power bars.
    tr.line("")
    tr.line("B. Health and power bars")
    local function bars(title, name)
        local row = rowOf(ns, name)
        if not row then tr.line("  " .. title .. ": no row for " .. name) return end
        local hw, pw
        for _, c in ipairs(UI.layout.cols) do
            if c.id == "health" then hw = c.w elseif c.id == "power" then pw = c.w end
        end
        local h, p = row.health, row.power
        -- From 120 px the text is two pieces, left and right of the bar ("38%" | "1327 / 3500").
        local function shown(holder)
            local l, r = holder.left and holder.left:GetText() or "", holder.right and holder.right:GetText() or ""
            if l ~= "" or r ~= "" then return tr.toned(l) .. " | " .. tr.toned(r) end
            return tr.toned(holder.text:GetText())
        end
        tr.line(string.format("  %s (%s): Health %s%s%s on %s px; Power %s%s%s on %s px", title, name,
            shown(h), h.bar:IsShown() and ("  [bar " .. barHex(h.bar) .. string.format(" %.2f of %s]", h.bar:GetValue() or 0, tostring(select(2, h.bar:GetMinMaxValues())))) or "  [no bar]",
            h.hatch:IsShown() and " [hatched]" or "", tostring(hw),
            shown(p), p.bar:IsShown() and ("  [bar " .. barHex(p.bar) .. "]") or "  [no bar]",
            p.hatch:IsShown() and " [hatched]" or "", tostring(pw)))
    end
    -- The bands on a readable unit, at the Health column's two widths.
    local u = MOCK.units.nameplate1
    for _, width in ipairs({ 84, 140 }) do
        local def = OV.Current()
        TALODDB.overviewWidth = nil
        ns.Refresh()
        tick()
        local L = UI.layout
        local hc
        for _, c in ipairs(L.cols) do if c.id == "health" then hc = c end end
        -- widen the piece until Health is near the width asked for
        local base = TALODPanel:GetWidth()
        TALODDB.overviewWidth = math.max(300, math.min(1200, base + (width - hc.w) * #L.cols))
        ns.Refresh()
        tick()
        for _, c in ipairs(UI.layout.cols) do if c.id == "health" then hc = c end end
        if hc.w < width then
            -- the Name | Health line dragged left until Health has the width asked for
            local nb
            for _, b in ipairs(TALODPanel.ovHead.lines or {}) do if b:IsShown() and b.right == "health" then nb = b end end
            MOCK.cursorX = 500
            nb:Fire("OnMouseDown", "LeftButton")
            MOCK.cursorX = 500 - (width - hc.w)
            nb:Fire("OnUpdate", 0.02)
            nb:Fire("OnMouseUp", "LeftButton")
            tick()
            for _, c in ipairs(UI.layout.cols) do if c.id == "health" then hc = c end end
        end
        tr.line(string.format("  -- the piece %d wide, Health column %d px (asked ~%d) --", TALODPanel:GetWidth(), hc.w, width))
        for _, band in ipairs({ { 1900, "above half" }, { 760, "above a quarter" }, { 300, "below a quarter" } }) do
            u.health = band[1]
            tick()
            bars(band[2], "Grukk")
        end
        local _ = def
    end
    u.health = 760
    UI.ResetShares(OV.Current())
    TALODDB.overviewWidth = nil
    ns.Refresh()
    tick()
    tr.line("  -- the fallbacks --")
    if forever then
        MOCK.barsTakeSecrets = true
        tick()
        bars("hidden, the widget takes it (the bar from the hidden value, neutral fill)", "Kobold Vermin")
        bars("hidden power, the widget takes it", "Morth")
        MOCK.barsTakeSecrets = false
        ns.OverviewUI.Forget()
        tick()
        bars("hidden, the widget refuses it (hatch)", "Kobold Vermin")
        bars("hidden power, the widget refuses it (hatch)", "Morth")
    else
        tr.line("  hidden values: the Era client hides none; no fallback is reached (the bars above are the real ones).")
    end
    bars("power with percent (mana)", "Grukk")
    u.powerType = 1
    tick()
    bars("power without percent (rage, the number)", "Grukk")
    u.powerType = nil
    tick()
    local deadAt = MOCK.units.nameplate2
    deadAt.dead = true
    tick()
    bars("dead", "Lowbie")
    deadAt.dead = nil
    tick()
    -- The Enemies panel's bar (its detail line).
    OV.Select("enemies")
    tick()
    for _, row in ipairs(TALODPanel.rows) do
        if row:IsShown() and row.entry and row.detail and row.detail:IsShown() then
            tr.cell("Enemies detail " .. row.entry.name, row.detail.hpText:GetText(), 90,
                nil, row.detail.hatch:IsShown() and "  [hatched]" or "", TRACE_CHAR_SMALL)
        end
    end
    OV.Select("combat")
    tick()

    tr.line("")
    tr.line(#tr.problems == 0 and "Checks on every trace: pass." or ("Checks: " .. #tr.problems .. " problem(s) above."))
    local path = os.getenv and os.getenv("TALOD_OV_TRACE")
    if path and path ~= "" then tr.write((path:gsub("%%IFACE%%", "351_" .. tostring(iface)))) end
    check(#tr.problems == 0, "trace problems: " .. table.concat(tr.problems, "; "))
end
scenarios.overview_traces351_era = function() traces351(11509) end
scenarios.overview_traces351_forever = function() traces351(16001) end

---------------------------------------------------------------------------
-- Work, allocation and frame-time gates (Forever and Era): a fight with 20
-- enemy players and 4 NPCs in view, a group of 4 targeting, the Combat tab
-- open, Suggest a target on. Ceilings in tests/work_overview.lua (counts of
-- 100 Lua instructions run in the addon's own files, per frame) and
-- tests/alloc_overview.lua (bytes made per frame, collector stopped).
---------------------------------------------------------------------------
local cpuMs = TALOD_CPU_MS or function() return os.clock() * 1000 end
local FRAME_LIMIT = 4.07   -- the frame rule: 4 ms target, 4.07 accepted
local GATE_DIR = TESTS_DIR or ((ADDON_DIR or ".") .. "/tests")

local function gateWorld(ns)
    TALODDB.overviewNPCs = true
    TALODDB.overviewSuggest = true
    local classes = { "WARRIOR", "MAGE", "PRIEST", "ROGUE", "WARLOCK", "HUNTER", "DRUID", "PALADIN" }
    local members = {}
    for i = 1, 4 do
        members[i] = MOCK.Friend({ guid = string.format("Player-1-0G%04d", i), name = "Mate" .. i, class = classes[i], plate = false })
    end
    MOCK.SetGroup(members)
    for i = 1, 24 do
        local guid, u
        if i <= 20 then
            guid = string.format("Player-4372-0B%06d", i)
            u = MOCK.Enemy({ guid = guid, name = "Foe" .. i, class = classes[(i - 1) % 8 + 1], level = 24, combat = true,
                health = 2000 - i * 50, healthMax = 2000, power = 50, powerMax = 100, distance = 8 + i * 2,
                marker = (i <= 3) and i or nil, targetsPlayer = (i % 5 == 0) })
        else
            guid = string.format("Creature-0-4372-0-1-6-0B%06d", i)
            u = MOCK.Hostile({ guid = guid, name = "Gnoll " .. i, level = 20, combat = true, health = 900, healthMax = 1000, distance = 12 + i })
        end
        plateAdd("nameplate" .. i, u)
    end
    for i = 1, 4 do MOCK.units["party" .. i .. "target"] = MOCK.units["nameplate" .. ((i % 2) + 1)] end
    ns.Journal.SetList("Foe7", "kos")
    local probe = os.getenv and os.getenv("TALOD_OV_GATE_PROBE")
    if probe == "" then probe = nil end
    if probe == "hidden" then TALODDB.panelShown = false ns.Panel.Update() elseif probe then ns.Overview.Select(probe) else ns.Overview.Select("combat") end
end

-- Each frame (16 ms) of a 6 s fight; health moves on every unit each 0.25 s.
-- Two passes over the same fight: one counts instructions (a hook every 100,
-- by the file running: the Overview's two files, and every addon file); one,
-- with no hook, counts the bytes made (collector stopped) and the CPU time
-- over the mock's own idle frame (its frame loop is not the addon's).
-- The mock's widget calls make tables (a point, a colour) where the game's
-- make none: for the byte count they reuse their tables, so the figure is
-- the addon's garbage, not the mock's. Returns a function that undoes it.
local function mockWidget()
    local fs = TALODPanel:CreateFontString()
    local index = getmetatable(fs).__index
    for i = 1, 20 do
        local name, value = debug.getupvalue(index, i)
        if name == "Widget" then return value end
        if not name then break end
    end
end

-- The widget calls that change what is drawn. The gate counts the ones the
-- addon makes in a frame: each is work in the client that no Lua count sees.
local WRITES = { "SetPoint", "ClearAllPoints", "SetWidth", "SetHeight", "SetSize", "SetText",
    "SetFormattedText", "SetVertexColor", "SetColorTexture", "SetTexture", "SetValue",
    "SetMinMaxValues", "Show", "Hide" }
local function countWrites(onWrite)
    local W = mockWidget()
    if not W then return function() end end
    local getinfo, saved = debug.getinfo, {}
    for _, name in ipairs(WRITES) do
        local fn = W[name]
        if fn then
            saved[name] = fn
            W[name] = function(...)
                local info = getinfo(2, "S")
                local src = info and info.source or ""
                if src:sub(1, 1) == "@" and not src:find("[/\\]tests[/\\]") then onWrite() end
                return fn(...)
            end
        end
    end
    return function() for name, fn in pairs(saved) do W[name] = fn end end
end

local function quietWidgets()
    local W = mockWidget()
    if not W then return function() end end
    local saved = {}
    local function put(name, fn) saved[name] = W[name] W[name] = fn end
    put("SetPoint", function(self, ...)
        local pts = self._points
        local n = #pts + 1
        local pool = self._pool
        local t = pool and pool[n] or {}
        for k = 1, 6 do t[k] = (select(k, ...)) end
        pts[n] = t
    end)
    put("ClearAllPoints", function(self)
        local pts = self._points
        local pool = self._pool or {}
        self._pool = pool
        for k = #pts, 1, -1 do pool[k] = pts[k] pts[k] = nil end
    end)
    local function colour(field)
        return function(self, ...)
            local c = rawget(self, field) or {}
            for k = 1, 4 do c[k] = (select(k, ...)) end
            if field == "_colorTex" then c[4] = c[4] or 1 self._texture = nil
            elseif field ~= "_color" and field ~= "_texCoord" then c[4] = c[4] or 1 end
            self[field] = c
        end
    end
    put("SetTextColor", colour("_color"))
    put("SetColorTexture", colour("_colorTex"))
    put("SetVertexColor", colour("_vertex"))
    put("SetStatusBarColor", colour("_barColor"))
    put("SetTexCoord", colour("_texCoord"))
    return function() for name, fn in pairs(saved) do W[name] = fn end end
end

-- Each gate run boots its own copy of the addon. The copies before it are
-- stopped first (their frames, events and timers dropped), so every run
-- measures one copy, as in the game.
local gateBase
local function StopEarlierCopies()
    if not gateBase then gateBase = #MOCK.frames return end
    local keep = {}
    for i = 1, gateBase do keep[MOCK.frames[i]] = true end
    for i = #MOCK.frames, gateBase + 1, -1 do MOCK.frames[i] = nil end
    for frame in pairs(MOCK.events) do
        if not keep[frame] then MOCK.events[frame] = nil end
    end
    MOCK.timers = {}
end

local function gateRun(iface, counting)
    local profile = counting and os.getenv and os.getenv("TALOD_OV_PROFILE") and {} or nil
    StopEarlierCopies()
    local ns = start(iface)
    collectgarbage("collect")
    local idle = {}
    for i = 1, 31 do local b = cpuMs() MOCK.Tick(0.016) idle[i] = cpuMs() - b end
    table.sort(idle)
    gateWorld(ns)
    fight()
    for _ = 1, 20 do MOCK.Tick(0.05) end   -- warm: rows pooled, columns laid out
    -- Counted one instruction at a time: the same run gives the same count,
    -- and only a change in the work moves it. "overview" is the addon's work
    -- inside the Overview's and the panel's ticks (the scope, not the file).
    local addon, overview, writes, scope = 0, 0, 0, 0
    local getinfo = debug.getinfo
    local hook = function()
        local info = getinfo(2, "S")
        local src = info and info.source or ""
        if src:sub(1, 1) == "@" and not src:find("[/\]tests[/\]") then
            addon = addon + 1
            if scope > 0 then overview = overview + 1 end
            if profile then local f = (src:match("[^/\]+$") or "?") .. ":" .. tostring(info.linedefined) profile[f] = (profile[f] or 0) + 1 end
        end
    end
    local resume = coroutine.resume
    if counting then
        coroutine.resume = function(co, ...)
            debug.sethook(co, hook, "", 1)
            return resume(co, ...)
        end
    end
    local undo = (not counting) and quietWidgets() or countWrites(function() writes = writes + 1 end)
    local worst = { addon = 0, overview = 0, writes = 0, calmWrites = 0, bytes = 0, ms = 0, own = 0, all = 0, floor = 0 }
    -- The Overview's own time in a frame (its tick and the panel's draw), and
    -- every module's tick together (the Spotter's first, as Main.Tick runs it).
    local own, all = 0, 0
    local ticks, mine = {}, { Overview = true, Panel = true }
    for _, m in ipairs(ns.modules) do
        local fn = m.tick
        if fn then
            ticks[m] = fn
            if mine[m.name] then
                m.tick = function(...) scope = scope + 1 local a = cpuMs() fn(...) local d = cpuMs() - a own = own + d all = all + d scope = scope - 1 end
            else
                m.tick = function(...) local a = cpuMs() fn(...) all = all + cpuMs() - a end
            end
        end
    end
    local spot = ns.Spotter.Tick
    ns.Spotter.Tick = function(...) local a = cpuMs() spot(...) all = all + cpuMs() - a end
    -- The floor: the same frames with every tick a no-op (the mock's frame
    -- loop and the addon's other OnUpdate scripts, not the module ticks).
    if not counting then
        for m in pairs(ticks) do m.tick = function() end end
        local was = ns.Spotter.Tick
        ns.Spotter.Tick = function() end
        local fl = {}
        for i = 1, 31 do local b = cpuMs() MOCK.Tick(0.016) fl[i] = cpuMs() - b end
        table.sort(fl)
        worst.floor = fl[16] - idle[16]
        ns.Spotter.Tick = was
        for m, fn in pairs(ticks) do
            if mine[m.name] then
                m.tick = function(...) scope = scope + 1 local a = cpuMs() fn(...) local d = cpuMs() - a own = own + d all = all + d scope = scope - 1 end
            else
                m.tick = function(...) local a = cpuMs() fn(...) all = all + cpuMs() - a end
            end
        end
    end
    local hpStep = 0
    for frame = 1, 375 do
        if frame % 16 == 0 then
            hpStep = hpStep + 1
            for i = 1, 20 do local u = MOCK.units["nameplate" .. i] if u then u.health = math.max(1, u.health - ((i + hpStep) % 4) * 15) end end
        end
        if counting then
            addon, overview, writes = 0, 0, 0
            debug.sethook(hook, "", 1)
            MOCK.Tick(0.016)
            debug.sethook()
            if addon > worst.addon then worst.addon, worst.frame = addon, frame end
            if overview > worst.overview then worst.overview = overview end
            if writes > worst.writes then worst.writes = writes end
        else
            collectgarbage("collect")
            collectgarbage("stop")
            local k0 = collectgarbage("count")
            own, all = 0, 0
            local t0 = cpuMs()
            MOCK.Tick(0.016)
            local ms = cpuMs() - t0
            local bytes = math.floor((collectgarbage("count") - k0) * 1024 + 0.5)
            collectgarbage("restart")
            if bytes > worst.bytes then worst.bytes = bytes end
            if ms - idle[16] > worst.ms then worst.ms = ms - idle[16] end
            if own > worst.own then worst.own = own end
            if all > worst.all then worst.all = all end
        end
    end
    -- Out of the fight: the full range ladder (item and interact checks) runs
    -- only here, so its busiest frame is counted and timed as the fight's is.
    calm()
    for _ = 1, 20 do MOCK.Tick(0.05) end
    worst.calmAddon, worst.calmOverview, worst.calmOwn, worst.calmMs = 0, 0, 0, 0
    for frame = 1, 60 do
        if counting then
            addon, overview, writes = 0, 0, 0
            debug.sethook(hook, "", 1)
            MOCK.Tick(0.016)
            debug.sethook()
            if addon > worst.calmAddon then worst.calmAddon, worst.calmFrame = addon, frame end
            if overview > worst.calmOverview then worst.calmOverview = overview end
            if writes > worst.calmWrites then worst.calmWrites = writes end
        else
            collectgarbage("collect")
            collectgarbage("stop")
            own, all = 0, 0
            local t0 = cpuMs()
            MOCK.Tick(0.016)
            local ms = cpuMs() - t0
            collectgarbage("restart")
            if ms - idle[16] > worst.calmMs then worst.calmMs = ms - idle[16] end
            if own > worst.calmOwn then worst.calmOwn = own end
        end
    end
    -- The steady state out of the fight: about 10 s after it, once every row
    -- has its bracket again (the frames above are the catch-up). Counted only.
    -- TALOD_STEADY_PROFILE: the busiest steady frame's instructions per function.
    worst.steadyAddon, worst.steadyOverview = 0, 0
    if counting then
        local wasProfile, steadyProfile = profile, os.getenv and os.getenv("TALOD_STEADY_PROFILE")
        for _ = 1, 160 do MOCK.Tick(0.05) end
        for frame = 1, 60 do
            addon, overview = 0, 0
            if steadyProfile then profile = {} end
            debug.sethook(hook, "", 1)
            MOCK.Tick(0.016)
            debug.sethook()
            if addon > worst.steadyAddon then worst.steadyAddon, worst.steadyFrame, worst.steadyProfile = addon, frame, profile end
            if overview > worst.steadyOverview then worst.steadyOverview = overview end
        end
        profile = wasProfile
        if steadyProfile and worst.steadyProfile then
            local list = {}
            for f, n in pairs(worst.steadyProfile) do list[#list + 1] = { f, n } end
            table.sort(list, function(a, b) return a[2] > b[2] end)
            print("steady frame " .. worst.steadyFrame .. ": " .. worst.steadyAddon)
            for i = 1, math.min(40, #list) do print(string.format("  steady %6d  %s", list[i][2], list[i][1])) end
        end
        worst.steadyProfile = nil
    end
    coroutine.resume = resume
    undo()
    for m, fn in pairs(ticks) do m.tick = fn end
    ns.Spotter.Tick = spot
    if profile then
        local list = {}
        for f, n in pairs(profile) do list[#list + 1] = { f, n } end
        table.sort(list, function(a, b) return a[2] > b[2] end)
        for i = 1, math.min(20, #list) do print(string.format("  %6d  %s", list[i][2], list[i][1])) end
        print("worst frame " .. tostring(worst.frame))
    end
    local log = TALODDB.errorLog or {}
    check(#log == 0, "no errors in the gate run: " .. tostring(log[1] and log[1].message))
    return worst
end

local function gate(iface)
    local work = dofile(GATE_DIR .. "/work_overview.lua")
    local alloc = dofile(GATE_DIR .. "/alloc_overview.lua")
    local key = iface == 16001 and "forever" or "era"
    -- Counted figures: one exact run (the count does not vary). The frame time is a clock: the best of three runs.
    local c = gateRun(iface, true)
    local b, ms, own, all, floor = 0, math.huge, math.huge, math.huge, math.huge
    local calmOwn, calmMs = math.huge, math.huge
    for _ = 1, 3 do
        local r = gateRun(iface, false)
        if r.bytes > b then b = r.bytes end
        if r.ms < ms then ms = r.ms end
        if r.own < own then own = r.own end
        if r.all < all then all = r.all end
        if r.floor < floor then floor = r.floor end
        if r.calmOwn < calmOwn then calmOwn = r.calmOwn end
        if r.calmMs < calmMs then calmMs = r.calmMs end
    end
    local wk, ak = work[key] or {}, alloc[key]
    print(string.format("overview gate %s: instructions addon %d (ceiling %s), overview scope %d (ceiling %s); widget writes %d in the fight (ceiling %s), %d out of it (ceiling %s); bytes %d (ceiling %s); overview tick + draw %.3f ms, every module's tick %.3f ms, whole frame %.3f ms, floor with no ticks %.3f ms (limit %.2f)",
        key, c.addon, tostring(wk.addon), c.overview, tostring(wk.overview), c.writes, tostring(wk.writes),
        c.calmWrites, tostring(wk.calmWrites), b, tostring(ak), own, all, ms, floor, FRAME_LIMIT))
    print(string.format("overview gate %s out of the fight: instructions addon %d (ceiling %s), overview scope %d (ceiling %s); overview tick + draw %.3f ms, whole frame %.3f ms (limit %.2f)",
        key, c.calmAddon, tostring(wk.calmAddon), c.calmOverview, tostring(wk.calmOverview), calmOwn, calmMs, FRAME_LIMIT))
    print(string.format("overview gate %s steady out of the fight (10 s after it): instructions addon %d (ceiling %s), overview scope %d (ceiling %s)",
        key, c.steadyAddon, tostring(wk.steadyAddon), c.steadyOverview, tostring(wk.steadyOverview)))
    check(wk.calmAddon and c.calmAddon <= wk.calmAddon * 1.005 + 200, "instructions out of the fight " .. c.calmAddon .. " over the ceiling " .. tostring(wk.calmAddon))
    check(wk.calmOverview and c.calmOverview <= wk.calmOverview * 1.005 + 200, "overview instructions out of the fight " .. c.calmOverview .. " over the ceiling " .. tostring(wk.calmOverview))
    check(calmOwn <= FRAME_LIMIT, string.format("overview out of the fight %.3f ms over %.2f", calmOwn, FRAME_LIMIT))
    check(wk.steadyAddon and c.steadyAddon <= wk.steadyAddon * 1.005 + 200, "instructions 10 s after the fight " .. c.steadyAddon .. " over the ceiling " .. tostring(wk.steadyAddon))
    check(wk.steadyOverview and c.steadyOverview <= wk.steadyOverview * 1.005 + 200, "overview instructions 10 s after the fight " .. c.steadyOverview .. " over the ceiling " .. tostring(wk.steadyOverview))
    check(wk.addon and c.addon <= wk.addon * 1.005 + 200, "instructions " .. c.addon .. " over the ceiling " .. tostring(wk.addon))
    check(wk.overview and c.overview <= wk.overview * 1.005 + 200, "overview instructions " .. c.overview .. " over the ceiling " .. tostring(wk.overview))
    check(wk.writes and c.writes <= wk.writes, "widget writes in the fight " .. c.writes .. " over the ceiling " .. tostring(wk.writes))
    check(wk.calmWrites and c.calmWrites <= wk.calmWrites, "widget writes out of the fight " .. c.calmWrites .. " over the ceiling " .. tostring(wk.calmWrites))
    check(ak and b <= ak, "bytes " .. b .. " over the ceiling " .. tostring(ak))
    -- The rule is on the Overview's own work in a frame; the whole frame (every
    -- module's tick on the same frame, with the mock's unit calls) is reported.
    check(own <= FRAME_LIMIT, string.format("overview %.3f ms over %.2f", own, FRAME_LIMIT))
end

scenarios.overview_gate_era = function() gate(11509) end
scenarios.overview_gate_forever = function() gate(16001) end

---------------------------------------------------------------------------
-- The board's wordings and tones (sign-off round 1): who was left out of a
-- suggestion, the combat hint, "none" muted, the health bands, the Range
-- width, the last header beside "+N columns", the Journal's "just now".
---------------------------------------------------------------------------
local function lineOf(tips, text)
    for i, l in ipairs(tips.lines) do
        if l[2] == text then return l, i end
    end
    return nil
end

local function wordings(iface)
    local forever = iface == 16001
    local ns = start(iface)
    local tips = recordTips(ns)
    local OV, muted, unknown = ns.Overview, ns.Style.HEX.muted, ns.ColorCode("unknown")
    fixture(ns, iface)
    fight()
    local res = OV.result
    -- Forever: markers and "Targeting you" only, so Lowbie's skull; Era: the group's Grukk.
    local sugName = forever and "Lowbie" or "Grukk"
    check(res.suggested and res.suggested.name == sugName, sugName .. " suggested")
    rowOf(ns, sugName):Fire("OnEnter")
    -- "Most of your group targets it: N of M." then, only when some were left out, who.
    local mostLine, mostAt
    for i, l in ipairs(tips.lines) do
        if tostring(l[2]):find("Most of your group targets it", 1, true) then mostLine, mostAt = l, i end
        if forever and l[1] == "Line" and l[2] == "Suggested" then mostAt = i end
    end
    if forever then
        check(mostLine == nil, "Forever: no group line (no group counts there)")
        check(lineOf(tips, "Marked: " .. OV.MarkerName(8)), "Forever: the marker it was suggested for")
    else
        check(mostLine and tostring(mostLine[2]):match("^Most of your group targets it: %d+ of %d+%.$"),
            "the group line: " .. tostring(mostLine and mostLine[2]))
    end
    check(not tips.has("(+"), "no (+N of M) wording")
    if forever then
        check(res.hidden == 1, "hidden ones on Forever (Veiled's hostility): " .. res.hidden)
        local left, at = lineOf(tips, "1 unit left out: the game hides a value the suggestion needs.")
        check(left and left[1] == "Line" and left[3] == "unknown", "who was left out, in the unknown tone")
        check(at == mostAt + 1, "right after the Suggested line")
    else
        check(res.hidden == 0, "nothing hidden on Era")
        check(not tips.has("left out:"), "nobody left out: no line")
    end
    local hint = lineOf(tips, "In combat: click the nameplate to target.")
    check(hint and hint[1] == "Hint", "the combat hint in the hint tone")
    for _, l in ipairs(tips.lines) do
        check(not (l[1] == "Note" and tostring(l[2]):find("click the nameplate", 1, true)), "never a muted note")
    end
    -- The Suggested row ends like every other row in a fight: the seen note, the hint, the names note.
    local n = #tips.lines
    local names = "Names can't target in a fight: the game doesn't let the panel move its buttons then."
    check(n >= 3 and tips.lines[n][2] == names and tips.lines[n - 1][2] == "In combat: click the nameplate to target."
        and tips.lines[n - 2][1] == "Note" and tostring(tips.lines[n - 2][2]):find(" seen ", 1, true),
        "the Suggested row ends: seen note, hint, names note")
    local hints = 0
    for _, l in ipairs(tips.lines) do
        if l[2] == "In combat: click the nameplate to target." then hints = hints + 1 end
    end
    check(hints == 1, "the combat hint once: " .. hints)
    -- Buffs and Debuffs: "none" muted, inside the line's tone.
    rowOf(ns, "Lowbie"):Fire("OnEnter")
    local buffs, debuffs = lineOf(tips, "Buffs: " .. muted .. "none|r"), lineOf(tips, "Debuffs: " .. muted .. "none|r")
    check(buffs and buffs[3] == "good", "Buffs: none, muted")
    check(debuffs and debuffs[3] == "bad", "Debuffs: none, muted")
    -- The health bands: green above half, yellow above a quarter, red below.
    local function band(name)
        local c = rowOf(ns, name).health.bar._barColor
        return string.format("%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
    end
    check(band("Lowbie") == "33ff33", "90%: the safe tone " .. band("Lowbie"))
    check(band("Grukk") == "ffd126", "38%: the threshold tone " .. band("Grukk"))
    MOCK.units.nameplate1.health = 400
    tick()
    check(band("Grukk") == "ff3333", "20%: the danger tone " .. band("Grukk"))
    MOCK.units.nameplate1.health = 1000
    tick()
    check(band("Grukk") == "ffd126", "50% exactly: the threshold tone")
    -- No suggestion: "Suggested none" muted; the count only where some are hidden.
    if forever then
        MOCK.units.nameplate2.secret = { marker = true }
        MOCK.units.nameplate1target = { exists = MOCK.Secret(true), guid = "Player-1-0P01", secret = { guid = true } }
    else
        MOCK.units.party1target, MOCK.units.party2target = nil, nil
        MOCK.units.nameplate2.marker = nil
    end
    tick()
    check(res.suggested == nil, "no suggestion")
    if forever then
        check(TALODPanel.sug:GetText() == muted .. "Suggested none|r" .. unknown .. " · " .. res.hidden .. " units left out|r",
            "the footer: " .. TALODPanel.sug:GetText())
        -- The footer's tooltip counts the same units, in the same words.
        TALODPanel.sugHit:Fire("OnEnter")
        local none = lineOf(tips, res.hidden .. " units left out: the game hides a value the suggestion needs.")
        check(none and none[3] == "unknown", "Suggested none tooltip: the same count")
        check(tips.has(OV.LEFT_OUT_NOTE_MARKERS) and not tips.has(OV.LEFT_OUT_NOTE), "what leaves a unit out on Forever")
        TALODPanel.sugHit:Fire("OnLeave")
        -- Targeted by: "?" in the unknown tone, never a count or "?+".
        check(OV.ByText(rowOf(ns, "Grukk").entry) == unknown .. "?|r", "Targeted by: ?")
    else
        check(TALODPanel.sug:GetText() == muted .. "Suggested none|r", "Era: Suggested none, muted, no count: " .. TALODPanel.sug:GetText())
    end
end
scenarios.overview_wordings_era = function() wordings(11509) end
scenarios.overview_wordings_forever = function() wordings(16001) end

-- Out of the fight no row's tooltip carries the combat hint or the fight note,
-- the Suggested row included.
local function calmHints(iface)
    local ns = start(iface)
    local tips = recordTips(ns)
    fixture(ns, iface)
    fight()
    calm()
    local hovered, suggested = 0, false
    for _, row in ipairs(wideRows(ns)) do
        if row.entry and row.entry.unit then
            row:Fire("OnEnter")
            hovered = hovered + 1
            if ns.Overview.IsSuggested(row.entry) then suggested = true end
            check(not tips.has("In combat: click the nameplate to target."), "no combat hint out of the fight: " .. tostring(row.entry.name))
            check(not tips.has("Names can't target in a fight"), "no fight note out of the fight: " .. tostring(row.entry.name))
            row:Fire("OnLeave")
        end
    end
    check(hovered >= 2, "rows hovered: " .. hovered)
    check(suggested, "the Suggested row among them")
end
scenarios.overview_calm_hints_era = function() calmHints(11509) end
scenarios.overview_calm_hints_forever = function() calmHints(16001) end

scenarios.overview_range_width = function()
    local ns = start(16001)
    local OV, UI = ns.Overview, ns.OverviewUI
    check(OV.COLUMN.range.wide >= 62 and OV.COLUMN.range.narrow >= 62, "Range at least 62 px, wide and narrow")
    fixture(ns, 16001)
    realisticWidths()
    TALODDB.overviewSuggest = true
    UI.maxWidth = 1200
    tick()
    for _, c in ipairs(UI.layout.cols) do
        if c.id == "range" then check(c.w >= 62, "wide layout: Range " .. c.w) end
    end
    -- Narrow: every column's header has its label; the last one fits left of "+N columns".
    UI.maxWidth = 300
    tick()
    local L, head = UI.layout, TALODPanel.ovHead
    check(L.narrow and L.folded > 0 and head.more:IsShown(), "narrow, folded")
    for _, c in ipairs(L.cols) do
        if c.id == "range" then check(c.w >= 62, "narrow layout: Range " .. c.w) end
    end
    local c = L.cols[#L.cols]
    local col = OV.COLUMN[c.id]
    local cell = head.cells[#L.cols]
    local label = col.short or col.label
    check(cell.text:GetText() ~= "" and tostring(cell.text:GetText()):find(label, 1, true), "the last header reads " .. label .. ": " .. tostring(cell.text:GetText()))
    if c.id == "tags" then check(label == "Tags", "the Tags header") end
    local w = cell.text:GetWidth()
    check(w >= 1 and w <= c.w, "the header cell width: " .. tostring(w))
    -- 6 px is the panel's right padding (OverviewUI.lua PAD_R).
    check(c.x + w <= L.width - 6 - head.more:GetWidth(), "left of +N columns: " .. (c.x + w))
    UI.maxWidth = nil
    -- The Enemies layout: the range text 62 px.
    slash("panel enemies")
    tick()
    local r
    for _, x in ipairs(TALODPanel.rows) do if x:IsShown() and x.entry then r = x break end end
    check(r and r.dist:GetWidth() >= 62, "Enemies: range " .. tostring(r and r.dist:GetWidth()))
end

scenarios.overview_journal_just_now = function()
    local ns = start(11509)
    plateAdd("nameplate1", MOCK.Enemy({ guid = G.grukk, name = "Grukk", class = "WARRIOR", level = 24, combat = true }))
    tick()
    local key
    for k in pairs(ns.DB().players or {}) do if k:find("Grukk", 1, true) then key = k end end
    check(key, "Grukk recorded")
    local text = ns.Journal.Describe(key)
    check(text:find("seen 1×, last just now", 1, true) and not text:find("now ago", 1, true), "just now: " .. text)
    ns.PlayerRecord(key).lastSeen = time() - 300
    text = ns.Journal.Describe(key)
    check(text:find("seen 1×, last 5m ago", 1, true), "older times keep their age: " .. text)
end

-- What "N units left out" counts on Forever: units the suggestion would rank
-- whose hostility, raid marker or death the game hides. Its own target and
-- your group's targets are no input there (no group counts on that client),
-- nor are a hidden cast, health or power. Footer and tooltip say the same N.
scenarios.overview_left_out_count = function()
    local ns = start(16001)
    local OV = ns.Overview
    local tips = recordTips(ns)
    fixture(ns, 16001)
    fight()
    local res = OV.result
    check(res.hidden == 1, "Veiled (hostility) left out, Morth (target) not: " .. res.hidden)
    check(res.suggested and res.suggested.name == "Lowbie", "Lowbie (skull) suggested")
    rowOf(ns, "Lowbie"):Fire("OnEnter")
    check(lineOf(tips, "1 unit left out: the game hides a value the suggestion needs."), "the tooltip says 1")
    check(OV.LeftOutLine(2) == "2 units left out: the game hides a value the suggestion needs.", "two units")
    -- Only the cast, health and power hidden: nobody left out.
    MOCK.units.nameplate4.secret = nil
    tick()
    check(res.hidden == 0, "cast, health, power and a target hidden: nobody left out: " .. res.hidden)
    rowOf(ns, "Lowbie"):Fire("OnEnter")
    check(not tips.has("left out:"), "no left-out line")
    -- Your group's targets hidden: no group input on Forever, nobody left out.
    MOCK.units.party2target = { exists = true, guid = G.grukk, secret = { guid = true } }
    tick()
    check(res.hidden == 0 and res.suggested and res.suggested.name == "Lowbie", "group hidden: still the skull, none left out: " .. res.hidden)
    -- A hidden marker leaves its unit out, footer and tooltip alike.
    MOCK.units.nameplate2.secret = { marker = true }
    MOCK.units.nameplate1target = { exists = MOCK.Secret(true), guid = "Player-1-0P01", secret = { guid = true } }
    tick()
    check(res.suggested == nil and res.hidden == 1, "the skull's marker hidden: left out: " .. res.hidden)
    check(TALODPanel.sug:GetText():find(" · 1 unit left out|r", 1, true), "footer count: " .. TALODPanel.sug:GetText())
    TALODPanel.sugHit:Fire("OnEnter")
    check(lineOf(tips, OV.LeftOutLine(res.hidden)), "the tooltip, the same count")
end

-- "Marked: Skull": the game's marker names, a capitalised fallback.
scenarios.overview_marker_name = function()
    local ns = start(11509)
    local tips = recordTips(ns)
    fixture(ns, 11509)
    rowOf(ns, "Lowbie"):Fire("OnEnter")
    check(tips.has("Marked: Skull"), "Marked: Skull")
    check(not tips.has("Marked: skull"), "never lower case")
    RAID_TARGET_8 = "Totenkopf"
    rowOf(ns, "Lowbie"):Fire("OnEnter")
    check(tips.has("Marked: Totenkopf"), "the game's own name")
    RAID_TARGET_8 = nil
    check(ns.Overview.MarkerName(1) == "Star" and ns.Overview.MarkerName(8) == "Skull", "Star .. Skull")
end

-- The Journal card's "First, last": "just now", never "now ago".
scenarios.overview_journal_card_age = function()
    local ns = boot(11509)
    plateAdd("nameplate1", MOCK.Enemy({ level = 24, guild = "Gankers" }))
    local UI = ns.EnemiesUI
    UI.ShowPage("journal")
    local card = UI.views.people.card
    card:ShowPlayer("Shadowfang")
    local function shown()
        return (tostring(card.pairs["First, last"].shown):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    end
    check(shown():find(", just now$") and not shown():find("now ago", 1, true), "first, last: " .. shown())
    ns.PlayerRecord("Shadowfang").lastSeen = time() - 300
    card:ShowPlayer("Shadowfang")
    check(shown():find(", 5m ago$"), "older: " .. shown())
end

-- Era's footer out of combat: today's target line and "click a row to
-- target" with a target; no footer without one; the combat hint in a fight.
scenarios.overview_era_footer = function()
    local ns = start(11509)
    TALODDB.panelClickTarget = true
    fixture(ns, 11509)
    local f = TALODPanel
    setTarget(MOCK.units.nameplate2)
    check(f.footer:IsShown() and tostring(f.footer:GetText()):find("Target|r", 1, true)
        and tostring(f.footer:GetText()):find("Lowbie", 1, true), "Era footer left: " .. tostring(f.footer:GetText()))
    check(f.footerRight:IsShown() and tostring(f.footerRight:GetText()):find("click a name to target", 1, true),
        "Era footer right: " .. tostring(f.footerRight:GetText()))
    setTarget(nil)
    check(not f.footer:IsShown() and not f.footerRight:IsShown(), "no target out of combat: no footer")
    fight()
    check(f.footer:IsShown() and f.footer:GetText() == "Rows only show. Click the nameplate to target.", "in combat: the hint")
    check(f.combatTag:IsShown(), "in combat: the tag")
end

-- The filter reads "Hide pets"; no label mentions critters.
scenarios.overview_pets_label = function()
    local ns = start(11509)
    local found
    for _, o in ipairs(ns.Overview.ONLY) do
        check(not tostring(o[2]):lower():find("critter", 1, true), "no critters: " .. tostring(o[2]))
        if o[1] == "noCritters" then found = o[2] end
    end
    check(found == "Hide pets", "Hide pets: " .. tostring(found))
end

---------------------------------------------------------------------------
-- What Suggest a target ranks on (your group's targets, then raid markers)
-- and what it never suggests: a friendly unit, a tie, a dead unit, anything
-- with a hidden input. Health is not an input.
---------------------------------------------------------------------------
local SUG = { a = "Player-4372-0000C001", b = "Player-4372-0000C002", pal = "Creature-0-4372-0-1-6-0000C003",
    corpse = "Creature-0-4372-0-1-6-0000C004" }

local function suggestStart(iface)
    local ns = start(iface)
    TALODDB.overviewNPCs = true
    TALODDB.overviewSuggest = true
    return ns, ns.Overview.result
end

local function two()
    plateAdd("nameplate1", MOCK.Enemy({ guid = SUG.a, name = "Arn", class = "WARRIOR", combat = true, distance = 20,
        health = 2000, healthMax = 2000 }))
    plateAdd("nameplate2", MOCK.Enemy({ guid = SUG.b, name = "Bex", class = "MAGE", combat = true, distance = 25,
        health = 2000, healthMax = 2000 }))
end

scenarios.overview_suggest_never_friendly = function()
    local ns, res = suggestStart(11509)
    -- The whole group on a friendly NPC; no hostile unit targeted or marked.
    plateAdd("nameplate1", MOCK.Hostile({ guid = SUG.pal, name = "Town Guard", reaction = 5, canAttack = false, enemy = false,
        combat = true, distance = 12 }))
    plateAdd("nameplate2", MOCK.Enemy({ guid = SUG.b, name = "Bex", class = "MAGE", combat = true, distance = 25 }))
    group({ { exists = true, guid = SUG.pal }, { exists = true, guid = SUG.pal } })
    ns.Overview.Select("all")
    tick() tick()
    local listed = false
    for _, e in ipairs(ns.Overview.Collect(ns.Overview.Current(), {})) do if e.guid == SUG.pal then listed = true end end
    check(listed, "the friendly NPC is on the All tab")
    check(res.suggested == nil, "a friendly unit is never suggested: " .. tostring(res.suggested and res.suggested.name))
    check(TALODPanel.sugHit:IsShown(), "Suggested none")
end

scenarios.overview_suggest_not_health = function()
    local ns, res = suggestStart(11509)
    two()
    -- One member on Arn; Bex loses most of its health and nobody targets it.
    group({ { exists = true, guid = SUG.a } })
    ns.Overview.Select("combat")
    fight()
    for _ = 1, 4 do
        MOCK.units.nameplate2.health = MOCK.units.nameplate2.health - 300
        tick()
    end
    check(res.losing and res.losing.guid == SUG.b, "Bex is losing health fastest")
    check(res.suggested and res.suggested.guid == SUG.a,
        "the group's target is suggested, not the one losing health: " .. tostring(res.suggested and res.suggested.name))
end

scenarios.overview_suggest_tie = function()
    local ns, res = suggestStart(11509)
    two()
    -- One member on each: a tie suggests nobody.
    group({ { exists = true, guid = SUG.a }, { exists = true, guid = SUG.b } })
    ns.Overview.Select("combat")
    tick()
    check(res.suggested == nil, "a tie: no suggestion: " .. tostring(res.suggested and res.suggested.name))
    check(TALODPanel.sugHit:IsShown(), "Suggested none")
    -- The same with markers: two units on the same marker do not happen, so the tie
    -- breaks on a marker: the higher one is suggested.
    MOCK.units.nameplate2.marker = 8
    tick()
    check(res.suggested and res.suggested.guid == SUG.b, "the marker breaks the tie")
end

-- The group rule (Era's): the group's targets are an input, so your own
-- hidden target leaves every unit out. Run with hidden values (the Forever
-- mock), the group rule forced on.
scenarios.overview_suggest_your_target_hidden = function()
    local ns, res = suggestStart(16001)
    ns.Overview.MarkersOnly = function() return false end
    two()
    group({ { exists = true, guid = SUG.a }, { exists = true, guid = SUG.a } })
    ns.Overview.Select("combat")
    tick()
    check(res.suggested and res.suggested.guid == SUG.a, "readable: Arn suggested")
    -- Your own target becomes a hidden value: nobody is suggested.
    MOCK.units.target = { exists = true, guid = SUG.b, secret = { guid = true } }
    tick()
    check(ns.Overview.group.youHidden == true, "your target is hidden")
    check(res.suggested == nil, "your hidden target: no suggestion: " .. tostring(res.suggested and res.suggested.name))
    check(res.hidden >= 2, "both counted as left out: " .. res.hidden)
end

-- Forever: no group input, so your hidden target changes nothing; the marker decides.
scenarios.overview_suggest_your_target_hidden_forever = function()
    local ns, res = suggestStart(16001)
    two()
    MOCK.units.nameplate1.marker = 8
    group({ { exists = true, guid = SUG.b }, { exists = true, guid = SUG.b } })
    ns.Overview.Select("combat")
    tick()
    check(res.suggested and res.suggested.guid == SUG.a, "the skull, not the group's Bex: " .. tostring(res.suggested and res.suggested.name))
    MOCK.units.target = { exists = true, guid = SUG.b, secret = { guid = true } }
    tick()
    check(ns.Overview.group.youHidden == true, "your target is hidden")
    check(res.suggested and res.suggested.guid == SUG.a and res.hidden == 0, "your hidden target: still the skull, none left out: " .. res.hidden)
end

scenarios.overview_suggest_not_dead = function()
    local ns, res = suggestStart(11509)
    plateAdd("nameplate1", MOCK.Hostile({ guid = SUG.corpse, name = "Gnoll Corpse", combat = true, distance = 10 }))
    group({ { exists = true, guid = SUG.corpse }, { exists = true, guid = SUG.corpse } })
    ns.Overview.Select("combat")
    tick()
    check(res.suggested and res.suggested.guid == SUG.corpse, "alive: suggested")
    MOCK.units.nameplate1.dead = true
    tick()
    check(res.suggested == nil, "dead: never suggested")
    check(rowOf(ns, "Gnoll Corpse") and rowOf(ns, "Gnoll Corpse").range:GetText() == ns.Style.HEX.muted .. "Dead|r", "the row says Dead")
end

scenarios.overview_member_hidden_existence = function()
    local ns, res = suggestStart(16001)
    -- The group rule (Era's), with hidden values.
    ns.Overview.MarkersOnly = function() return false end
    two()
    group({ { exists = true, guid = SUG.a }, { exists = true, guid = SUG.a } })
    ns.Overview.Select("combat")
    tick()
    check(res.suggested and res.suggested.guid == SUG.a, "readable: Arn suggested")
    -- Whether a member exists is a hidden value: its target may be anything.
    MOCK.units.party2.exists = MOCK.Secret(true)
    tick()
    check(ns.Overview.group.hidden == true, "the group's targets count as hidden")
    check(res.suggested == nil, "no suggestion")
end

---------------------------------------------------------------------------
-- Range: never a number the game did not give; a reused entry starts over.
---------------------------------------------------------------------------
scenarios.overview_range_unknown = function()
    local ns = start(16001)
    local OV = ns.Overview
    local unknown = ns.ColorCode("unknown") .. "? yd|r"
    check(OV.RangeText({ unit = "nameplate1", rangeOK = false }) == unknown, "range check failed: ? yd")
    check(OV.RangeText({ unit = "nameplate1" }) == unknown, "range not read yet: ? yd")
    check(OV.RangeText({ unit = "nameplate1", rangeOK = false }, true) == unknown, "narrow: ? yd")
    check(OV.RangeText({ unit = "nameplate1", rangeOK = false, lo = 0, hi = 0 }) == unknown, "no 0 yd from a failed check")
    -- On a row: a unit whose range the game will not give (every range check answers nothing).
    TALODDB.overviewNPCs = true
    MOCK.rangeRestricted = true
    plateAdd("nameplate1", MOCK.Hostile({ guid = SUG.pal, name = "Far Gnoll", combat = true, distance = 20 }))
    OV.Select("combat")
    fight()
    for _ = 1, 4 do tick() end
    local r = rowOf(ns, "Far Gnoll")
    local text = r and r.range:GetText()
    MOCK.rangeRestricted = nil
    check(text == unknown, "the row: ? yd: " .. tostring(text))
end

scenarios.overview_range_reused_entry = function()
    local ns = start(11509)
    TALODDB.overviewNPCs = true
    plateAdd("nameplate1", MOCK.Hostile({ guid = SUG.pal, name = "Near Gnoll", combat = true, distance = 8 }))
    ns.Overview.Select("combat")
    for _ = 1, 4 do tick() end
    local e
    for _, x in ipairs(ns.Overview.Collect(ns.Overview.Current(), {})) do if x.guid == SUG.pal then e = x end end
    check(e and e.rangeOK, "the first unit's range read")
    -- The token goes to another unit: the old range is gone until it is read.
    plateRemove("nameplate1")
    check(e.lo == nil and e.hi == nil and e.rangeOK == nil, "removed: range cleared")
    plateAdd("nameplate1", MOCK.Hostile({ guid = SUG.corpse, name = "Far Gnoll", combat = true, distance = 38 }))
    MOCK.Tick(0.3)
    local again
    for _, x in ipairs(ns.Overview.Collect(ns.Overview.Current(), {})) do if x.guid == SUG.corpse then again = x end end
    check(again and (again.rangeOK == nil or (again.hi or 0) > 30), "the new unit never shows the old range")
end

---------------------------------------------------------------------------
-- A /reload after the update, before a game restart: the two new files are
-- not loaded. The panel is the Enemies list, with no error a tick.
---------------------------------------------------------------------------
local function withoutOverview(iface)
    local ns = boot(iface, { secrets = iface == 16001, without = { "Overview.lua", "OverviewUI.lua" } })
    check(ns.Overview == nil and ns.OverviewUI == nil, "the new files are not loaded")
    TALODDB.panelShown = true
    TALODDB.overviewSuggest = true
    plateAdd("nameplate1", MOCK.Enemy({ guid = SUG.a, name = "Arn", class = "WARRIOR", combat = true, distance = 20 }))
    for _ = 1, 8 do MOCK.Tick(0.3) end
    ns.Panel.Update()
    check(TALODPanel:IsShown(), "the panel opens")
    check(not TALODPanel.empty:IsShown() and TALODPanel.empty:GetText() == "No enemy players seen.", "the Enemies list, a row in it")
    check(not TALODPanel.sugHit:IsShown(), "no Suggested line without the Overview")
    fight()
    for _ = 1, 8 do MOCK.Tick(0.3) end
    calm()
    slash("panel")
    for _ = 1, 4 do MOCK.Tick(0.3) end
    local log = TALODDB.errorLog or {}
    check(#log == 0, "no errors: " .. tostring(log[1] and log[1].message))
end
scenarios.overview_missing_files_era = function() withoutOverview(11509) end
scenarios.overview_missing_files_forever = function() withoutOverview(16001) end

-- The sort reads this tick's facts: computed first, then sorted.
scenarios.overview_sort_fresh_facts = function()
    local ns = start(11509)
    local OV = ns.Overview
    two()
    group({ { exists = true, guid = SUG.a }, { exists = true, guid = SUG.a } })
    OV.Select("combat")
    OV.SetSort(OV.Current(), "by")
    tick()
    local rows = wideRows(ns)
    check(rows[1] and rows[1].entry.guid == SUG.a, "Arn first: " .. tostring(rows[1] and rows[1].entry.name))
    group({ { exists = true, guid = SUG.b }, { exists = true, guid = SUG.b } })
    tick()
    rows = wideRows(ns)
    check(rows[1] and rows[1].entry.guid == SUG.b, "the same frame's targets: Bex first: " .. tostring(rows[1] and rows[1].entry.name))
end

-- A unit whose death the game hides is never suggested: it is left out and counted.
scenarios.overview_suggest_dead_hidden = function()
    local ns, res = suggestStart(16001)
    -- Forever: a marked unit (the suggestion reads markers there).
    plateAdd("nameplate1", MOCK.Hostile({ guid = SUG.corpse, name = "Gnoll Corpse", combat = true, distance = 10, marker = 8 }))
    group({ { exists = true, guid = SUG.corpse }, { exists = true, guid = SUG.corpse } })
    ns.Overview.Select("combat")
    tick()
    check(res.suggested and res.suggested.guid == SUG.corpse and res.hidden == 0, "alive and readable: suggested")
    MOCK.units.nameplate1.dead = false   -- alive, but the game hides it
    MOCK.units.nameplate1.secret = { dead = true }
    tick()
    check(res.suggested == nil, "death hidden: never suggested")
    check(res.hidden == 1 and res.candidates == 1, "death hidden: left out and counted: " .. res.hidden)
    check(TALODPanel.sug:GetText():find(" · 1 unit left out|r", 1, true), "the footer: " .. tostring(TALODPanel.sug:GetText()))
    check(rowOf(ns, "Gnoll Corpse"), "the row stays")
    MOCK.units.nameplate1.secret = nil
    tick()
    check(res.suggested and res.suggested.guid == SUG.corpse and res.hidden == 0, "readable again: suggested")
end

-- Hide pets: a player-controlled unit is hidden with the filter on and shown
-- with it off; a hidden flag keeps it shown (the safe side).
scenarios.overview_hide_pets = function()
    local ns = start(16001)
    local OV = ns.Overview
    TALODDB.overviewNPCs = true
    plateAdd("nameplate1", MOCK.Hostile({ guid = SUG.pal, name = "Grim Wolf", combat = true, distance = 12, playerControlled = true }))
    plateAdd("nameplate2", MOCK.Hostile({ guid = SUG.corpse, name = "Kobold Vermin", combat = true, distance = 14 }))
    OV.Select("combat")
    fight()
    check(OV.Current().only.noCritters, "Combat: Hide pets on")
    check(not rowOf(ns, "Grim Wolf"), "a pet: hidden")
    check(rowOf(ns, "Kobold Vermin"), "not a pet: shown")
    MOCK.units.nameplate1.secret = { playerControlled = true }
    tick()
    check(rowOf(ns, "Grim Wolf"), "pet flag hidden: shown")
    MOCK.units.nameplate1.secret = nil
    tick()
    check(not rowOf(ns, "Grim Wolf"), "readable again: hidden")
    OV.Toggle(OV.Current(), "only", "noCritters")
    tick()
    check(not OV.Current().only.noCritters, "Hide pets off")
    check(rowOf(ns, "Grim Wolf") and rowOf(ns, "Kobold Vermin"), "filter off: the pet shown")
end

---------------------------------------------------------------------------
-- Resize the piece and its columns; full names; click a name to target
---------------------------------------------------------------------------
local function resizeRun(iface)
    local ns = start(iface)
    local UI, P, OV = ns.OverviewUI, ns.Panel, ns.Overview
    fixture(ns, iface)
    TALODDB.overviewSuggest = false
    TALODDB.panelLocked = false
    UI.maxWidth = 1600
    ns.Refresh()
    tick()
    -- Until a width is dragged each tab keeps its own width.
    local natural = UI.Natural(OV.Current())
    check(TALODPanel:GetWidth() == natural, "the combat tab at its own width: " .. TALODPanel:GetWidth() .. " / " .. natural)
    OV.Select("enemies")
    tick()
    check(TALODPanel:GetWidth() == 344, "Enemies at 344: " .. TALODPanel:GetWidth())
    OV.Select("combat")
    tick()
    local s = TALODPanel.sizers
    check(s and s[1]:IsShown() and s[2]:IsShown() and s[3]:IsShown(), "unlocked: the edges and the corner")
    check(TALODPanel.floatBar.between and TALODPanel.floatBar.between:IsShown(), "unlocked: the reset button")

    -- The right edge: an outline and a readout while dragging, one layout on release.
    MOCK.cursorX, MOCK.cursorY = 1000, 500
    s[1]:Fire("OnMouseDown", "LeftButton")
    check(P.Resizing(), "dragging")
    MOCK.cursorX = 1000 - natural
    s[1]:Fire("OnUpdate", 0.02)
    local o = TALODPanel.sizeOutline
    check(o and o:IsShown() and o:GetWidth() == 300, "the outline stops at 300: " .. tostring(o and o:GetWidth()))
    check(tostring(o.readout.text:GetText()):find("300 \195\151 12 rows", 1, true), "readout: " .. tostring(o.readout.text:GetText()))
    check(TALODPanel:GetWidth() == natural, "no layout while dragging")
    s[1]:Fire("OnMouseUp", "LeftButton")
    tick()
    check(not P.Resizing() and not o:IsShown(), "released")
    check(TALODDB.overviewWidth == 300 and TALODPanel:GetWidth() == 300, "saved and laid out at 300")
    local L = UI.layout
    check(L.narrow and L.folded > 0, "300 wide: columns folded (" .. L.folded .. ")")
    for _, c in ipairs(L.cols) do check(c.w >= UI.MIN[c.id], c.id .. " at least its minimum: " .. c.w) end
    local last = L.cols[#L.cols]
    check(last.x + last.w <= 300, "the columns fit: " .. (last.x + last.w))
    -- One size for every tab once dragged.
    OV.Select("enemies")
    tick()
    check(TALODPanel:GetWidth() == 300, "Enemies uses it too")
    OV.Select("combat")
    tick()
    -- Wider than allowed: the most it gets.
    TALODDB.overviewWidth = 5000
    ns.Refresh()
    tick()
    check(TALODPanel:GetWidth() == 1200, "at most 1200: " .. TALODPanel:GetWidth())
    check(UI.layout.folded == 0, "1200 wide: no column folded")
    UI.maxWidth = 700
    ns.Refresh()
    tick()
    check(TALODPanel:GetWidth() == 700, "at most the screen: " .. TALODPanel:GetWidth())
    UI.maxWidth = 1600
    TALODDB.overviewWidth = 300
    ns.Refresh()
    tick()

    -- The bottom edge: whole rows, 3 to 30.
    MOCK.cursorY = 500
    s[2]:Fire("OnMouseDown", "LeftButton")
    MOCK.cursorY = 500 + 100000
    s[2]:Fire("OnUpdate", 0.02)
    s[2]:Fire("OnMouseUp", "LeftButton")
    check(TALODDB.panelRows == 3, "the rows stop at 3: " .. tostring(TALODDB.panelRows))
    check(TALODDB.overviewWidth == 300, "the bottom edge leaves the width")
    MOCK.cursorY = 500
    s[2]:Fire("OnMouseDown", "LeftButton")
    MOCK.cursorY = 500 - 100000
    s[2]:Fire("OnUpdate", 0.02)
    s[2]:Fire("OnMouseUp", "LeftButton")
    check(TALODDB.panelRows <= 30 and TALODDB.panelRows > 3, "more rows, at most 30: " .. tostring(TALODDB.panelRows))
    check(math.floor(TALODDB.panelRows) == TALODDB.panelRows, "whole rows")

    -- Reset size (the header menu): the tab's own width and 8 rows.
    check(P.Sized(), "sized")
    check(P.ResetSize(true, true), "Reset size")
    tick()
    check(TALODDB.overviewWidth == nil and TALODDB.panelRows == 8 and not P.Sized(), "back to default")
    check(TALODPanel:GetWidth() == natural, "back to the tab's own width")

    -- Double-click: the right edge the width, the bottom edge the rows, the corner both.
    TALODDB.overviewWidth, TALODDB.panelRows = 400, 15
    ns.Refresh()
    tick()
    s[1]:Fire("OnDoubleClick", "LeftButton")
    check(TALODDB.overviewWidth == nil and TALODDB.panelRows == 15, "the right edge: the width only")
    s[2]:Fire("OnDoubleClick", "LeftButton")
    check(TALODDB.panelRows == 8, "the bottom edge: the rows")
    TALODDB.overviewWidth, TALODDB.panelRows = 400, 15
    s[3]:Fire("OnDoubleClick", "LeftButton")
    check(TALODDB.overviewWidth == nil and TALODDB.panelRows == 8, "the corner: both")
    tick()

    -- The corner changes the width too.
    MOCK.cursorX, MOCK.cursorY = 1000, 500
    s[3]:Fire("OnMouseDown", "LeftButton")
    MOCK.cursorX = 1000 - (natural - 500)
    s[3]:Fire("OnUpdate", 0.02)
    s[3]:Fire("OnMouseUp", "LeftButton")
    check(TALODDB.overviewWidth == 500, "the corner sets the width: " .. tostring(TALODDB.overviewWidth))
    P.ResetSize(true, true)
    tick()

    -- Combat during a drag: back to where it began; nothing to drag in a fight.
    MOCK.cursorX = 1000
    s[1]:Fire("OnMouseDown", "LeftButton")
    MOCK.cursorX = 900
    s[1]:Fire("OnUpdate", 0.02)
    fight()
    check(not P.Resizing() and TALODDB.overviewWidth == nil, "combat: the drag goes back")
    check(not s[1]:IsShown() and not s[2]:IsShown() and not s[3]:IsShown(), "no edges in a fight")
    check(not P.ResetSize(true, true), "no Reset size in a fight")
    calm()
    check(s[1]:IsShown(), "the edges come back after the fight")

    -- More units than rows: the wheel scrolls; the count counts every unit.
    TALODDB.panelRows = 3
    ns.Refresh()
    tick()
    local first = wideRows(ns)[1].entry.name
    check(#wideRows(ns) == 3, "3 rows: " .. #wideRows(ns))
    TALODPanel:Fire("OnMouseWheel", -1)
    check(P.scroll == 1 and wideRows(ns)[1].entry.name ~= first, "the wheel scrolls")
    TALODPanel:Fire("OnMouseWheel", 1)
    check(P.scroll == 0 and wideRows(ns)[1].entry.name == first, "and back")
    TALODPanel:Fire("OnMouseWheel", 1)
    check(P.scroll == 0, "not past the top")
    P.ResetSize(true, true)
    tick()

    -- Locked: no edges, no column lines, no reset button.
    TALODDB.panelLocked = true
    ns.Refresh()
    tick()
    check(not s[1]:IsShown() and not s[2]:IsShown() and not s[3]:IsShown(), "locked: no edges")
    check(not TALODPanel.floatBar.between:IsShown(), "locked: no reset button")
    for _, b in ipairs(TALODPanel.ovHead.lines or {}) do check(not b:IsShown(), "locked: no column lines") end
end
scenarios.overview_resize_era = function() resizeRun(11509) end
scenarios.overview_resize_forever = function() resizeRun(16001) end

local function linesRun(iface)
    local ns = start(iface)
    local UI, OV = ns.OverviewUI, ns.Overview
    fixture(ns, iface)
    TALODDB.overviewSuggest = false
    TALODDB.panelLocked = false
    UI.maxWidth = 1600
    ns.Refresh()
    tick()
    local def, L = OV.Current(), UI.layout
    local head = TALODPanel.ovHead
    local lines = {}
    for _, b in ipairs(head.lines or {}) do if b:IsShown() then lines[#lines + 1] = b end end
    check(#lines == #L.cols - 1, "a line between each pair: " .. #lines .. " for " .. #L.cols)
    local tips = recordTips(ns)
    local b, ci
    for i, c in ipairs(L.cols) do if c.id == "health" then b, ci = lines[i], i end end
    check(b and b.left == "health", "the Health line")
    local w1, w2, width = L.cols[ci].w, L.cols[ci + 1].w, TALODPanel:GetWidth()
    b:Fire("OnEnter")
    check(tips.has("Drag to make one wider and the other narrower."), "the line's tooltip")
    b:Fire("OnLeave")
    MOCK.cursorX = 500
    b:Fire("OnMouseDown", "LeftButton")
    check(UI.LineDragging(), "dragging a line")
    -- A move that leaves the other column above its minimum (Power has 6 px to give).
    local dx = math.max(1, math.min(20, w2 - UI.MIN[L.cols[ci + 1].id] - 2))
    MOCK.cursorX = 500 + dx
    b:Fire("OnUpdate", 0.02)
    local r = TALODPanel.ovReadout
    local text = tostring(r and r.text:GetText())
    check(r and r:IsShown() and (text:find("HP " .. (w1 + dx), 1, true) or text:find("Health " .. (w1 + dx), 1, true)),
        "the readout: " .. text)
    -- At the other column's minimum the line stops.
    MOCK.cursorX = 500 + w2
    b:Fire("OnUpdate", 0.02)
    check(tostring(r.text:GetText()):find("narrowest", 1, true), "at a minimum: " .. tostring(r.text:GetText()))
    MOCK.cursorX = 520
    b:Fire("OnUpdate", 0.02)
    b:Fire("OnMouseUp", "LeftButton")
    tick()
    L = UI.layout
    check(not UI.LineDragging() and not r:IsShown(), "released")
    check(type(OV.Current().cols.health) == "number", "a share saved with the tab")
    -- The release point is past the other column's minimum: it gives what it has.
    local give = math.min(20, w2 - UI.MIN[L.cols[ci + 1].id])
    check(math.abs(L.cols[ci].w - (w1 + give)) <= 1 and math.abs(L.cols[ci + 1].w - (w2 - give)) <= 1,
        "only the two columns change: " .. L.cols[ci].w .. " " .. L.cols[ci + 1].w)
    check(TALODPanel:GetWidth() == width, "the piece keeps its width")
    check(UI.Shared(OV.Current()), "the tab has a dragged line")
    -- A dragged line keeps its share through a resize.
    -- (Forever: past the tab's own width Targeted by unfolds first and takes its share.)
    TALODDB.overviewWidth = width + 200 + (iface == 16001 and (UI.Share(def, "by") + 6) or 0)
    ns.Refresh()
    tick()
    check(UI.layout.cols[ci].w > w1 + 20, "a wider piece: Health grows with its share")
    TALODDB.overviewWidth = nil
    ns.Refresh()
    tick()
    -- Double-click: these two back to default.
    b:Fire("OnDoubleClick", "LeftButton")
    tick()
    check(OV.Current().cols.health == true and not UI.Shared(OV.Current()), "the pair back to default")
    -- The title bar's reset: every line of the tab.
    MOCK.cursorX = 500
    lines[1]:Fire("OnMouseDown", "LeftButton")
    MOCK.cursorX = 510
    lines[1]:Fire("OnUpdate", 0.02)
    lines[1]:Fire("OnMouseUp", "LeftButton")
    tick()
    check(UI.Shared(OV.Current()), "dragged again")
    TALODPanel.floatBar.between:Click()
    tick()
    check(not UI.Shared(OV.Current()), "Reset column widths: every line back")
    check(TALODPanel:GetWidth() == width, "the piece keeps its size")
    -- In a fight: no lines; a drag goes back.
    MOCK.cursorX = 500
    lines[1]:Fire("OnMouseDown", "LeftButton")
    MOCK.cursorX = 530
    lines[1]:Fire("OnUpdate", 0.02)
    fight()
    check(not UI.LineDragging() and not UI.Shared(OV.Current()), "combat: the line goes back")
    for _, l in ipairs(head.lines) do check(not l:IsShown(), "no lines in a fight") end
    calm()
end
scenarios.overview_lines_era = function() linesRun(11509) end
scenarios.overview_lines_forever = function() linesRun(16001) end

-- A header too wide for its column uses its short form; the whole name is
-- in the header's tooltip. (The mock's strings are all 100 wide.)
scenarios.overview_short_headers = function()
    local ns = start(11509)
    fixture(ns, 11509)
    TALODDB.overviewSuggest = false
    ns.OverviewUI.maxWidth = 1600
    tick()
    local seen = {}
    for _, b in ipairs(TALODPanel.ovHead.cells or {}) do
        if b:IsShown() then seen[b.col] = { text = b.text:GetText(), full = b.full } end
    end
    check(seen.health and seen.health.text == "HP" and seen.health.full == "Health",
        "Health shortens to HP: " .. tostring(seen.health and seen.health.text))
    check(seen.range and seen.range.full == nil, "Range has no short form")
end

-- Names: Forever's first name and surname; the first name alone when the
-- surname is unknown; Era as today; NPCs as the game names them.
local function namesRun(iface)
    local ns = start(iface)
    local forever = iface == 16001
    local P, G = ns.Panel, ns.Guild
    local split = G.SplitNames
    G.SplitNames = function() return forever end
    local full = P.DisplayName({ name = "Lyrah", realm = "Shadeleaf" })
    check(full == (forever and "Lyrah Shadeleaf" or "Lyrah"), "a known surname: " .. tostring(full))
    check(P.DisplayName({ name = "Lyrah" }) == "Lyrah", "no surname: the first name alone")
    check(P.DisplayName({ name = "Lyrah", realm = "" }) == "Lyrah", "an empty surname: the first name alone")
    check(P.DisplayName({ name = "Kobold Vermin" }) == "Kobold Vermin", "an NPC: as is")
    check(P.DisplayName({}) == nil, "no name: nil")
    plateAdd("nameplate1", MOCK.Enemy({ guid = "Player-4372-0000B001", name = "Lyrah", realm = forever and "Shadeleaf" or nil,
        class = "MAGE", level = 24, combat = true, distance = 20 }))
    plateAdd("nameplate2", MOCK.Enemy({ guid = "Player-4372-0000B002", name = "Brann", class = "WARRIOR", level = 24,
        combat = true, distance = 22 }))
    ns.Overview.Select("combat")
    tick()
    local r = rowOf(ns, "Lyrah")
    check(r and r.name:GetText() == (forever and "Lyrah Shadeleaf" or "Lyrah"), "the row: " .. tostring(r and r.name:GetText()))
    local r2 = rowOf(ns, "Brann")
    check(r2 and r2.name:GetText() == "Brann", "no surname known: " .. tostring(r2 and r2.name:GetText()))
    G.SplitNames = split
end
scenarios.overview_names_era = function() namesRun(11509) end
scenarios.overview_names_forever = function() namesRun(16001) end

-- Click a name to target: the button is the name cell only; hovering it
-- shows the box, the underline and "Click: target"; elsewhere on the row the
-- tooltip has no hint; in a fight no button and no box.
local function nameClickRun(iface)
    local ns = start(iface)
    local UI = ns.OverviewUI
    fixture(ns, iface)
    TALODDB.overviewSuggest = false
    UI.maxWidth = 1600
    tick()
    local tips = recordTips(ns)
    local nameCol
    for _, c in ipairs(UI.layout.cols) do if c.id == "name" then nameCol = c end end
    local btn
    for _, b in ipairs(secureShown()) do if b.entry and b.entry.name == "Lowbie" then btn = b end end
    check(btn, "a target button on Lowbie")
    check(btn:GetWidth() == nameCol.w and btn:GetWidth() < TALODPanel:GetWidth() - 20,
        "the button is the name cell: " .. btn:GetWidth() .. " of " .. TALODPanel:GetWidth())
    -- Inside its cell: from the cell's left edge, never into the next column (Health).
    local nextCol
    for i, c in ipairs(UI.layout.cols) do if c.id == "name" then nextCol = UI.layout.cols[i + 1] end end
    -- On its own holder, placed by the row's screen edge (never anchored to the row).
    local _, _, _, px = btn:GetPoint(1)
    local bx = px - btn.row:GetLeft()
    check(bx == nameCol.x and nextCol and bx + btn:GetWidth() <= nextCol.x and nextCol.id == "health",
        "the button stays in the name cell: " .. tostring(bx) .. "+" .. btn:GetWidth() .. " before " .. tostring(nextCol and nextCol.x))
    btn:Fire("OnEnter")
    local r = btn.row
    check(tips.has("Click: target"), "on the name: Click: target")
    check(r.nameBox and r.nameBox:IsShown(), "the name cell's box")
    check(r.underline and r.underline:IsShown(), "the name's underline")
    check(r.hover:IsShown(), "the row lightens")
    btn:Fire("OnLeave")
    check(not r.nameBox:IsShown() and not r.underline:IsShown(), "box and underline go")
    r:Fire("OnEnter")
    check(not tips.has("Click: target"), "elsewhere on the row: no hint")
    r:Fire("OnLeave")
    -- The footer's hint shows with a target line.
    TALODDB.panelClickTarget = true
    setTarget(MOCK.units.nameplate2)
    check(tostring(TALODPanel.footerRight:GetText()):find("click a name to target", 1, true),
        "footer: click a name to target: " .. tostring(TALODPanel.footerRight:GetText()))
    -- The Enemies tab: the name cell, not the row.
    ns.Overview.Select("enemies")
    tick()
    btn = nil
    for _, b in ipairs(secureShown()) do if b.entry then btn = b end end
    check(btn and btn:GetWidth() < 344 / 2, "Enemies: the name cell only: " .. tostring(btn and btn:GetWidth()))
    ns.Overview.Select("combat")
    tick()
    -- In a fight: no buttons, no box; the row's tooltip says why.
    fight()
    check(#secureShown() == 0, "no buttons in a fight")
    r = rowOf(ns, "Lowbie")
    r:Fire("OnEnter")
    check(tips.has("Names can't target in a fight: the game doesn't let the panel move its buttons then."), "the combat note")
    check(not (r.nameBox and r.nameBox:IsShown()), "no box in a fight")
    r:Fire("OnLeave")
    calm()
    check(#secureShown() > 0, "the buttons come back after the fight")
    -- Each one is placed again over its row (by the row's screen edge, on the
    -- holder), not shown with no anchor.
    for _, b in ipairs(secureShown()) do
        check(b.row and #b._points == 1 and b._points[1][2] == TALODPanelClicks and b._points[1][5] == b.row:GetTop(),
            "after the fight the button is placed over its row: " .. #b._points .. " points")
    end
end
scenarios.overview_name_click_era = function() nameClickRun(11509) end
scenarios.overview_name_click_forever = function() nameClickRun(16001) end

---------------------------------------------------------------------------
-- Range in a fight: the game refuses the item and interact range checks
-- in combat (Forever: ADDON_ACTION_BLOCKED "UNKNOWN()", while pcall says ok;
-- the mock records each in MOCK.blocked and the scenario fails). Every
-- caller of the range ladder asks only the class spells then: a spell
-- bracket where one answers, else "? yd" in the unknown tone. No bracket read
-- before the fight stays on screen; Range sorts bracketed rows first, then
-- the "? yd" rows in their order before the fight, then out of view. A "? yd"
-- enemy still alerts (spotted, loud, KoS) with no distance named, keeps its
-- edge and tags and is not dimmed; no distance alert (vanish) fires from it.
-- TALOD_RANGE_TRACE=<path with %IFACE%>: the in-fight Range trace.
---------------------------------------------------------------------------
local function rangeFight(iface)
    local ns = start(iface)
    local OV = ns.Overview
    local unknown = ns.ColorCode("unknown") .. "? yd|r"
    TALODDB.panelRows = 30
    TALODDB.overviewNPCs = true
    TALODDB.vanishAlert = true
    TALODDB.censusEnabled = true
    -- A mage who knows Frostbolt (30 yd). Its check answers in a fight, except
    -- on a unit marked noSpell (the game gives no answer for it).
    MOCK.class = "MAGE"
    local spells = { [116] = { 0, 30, "Frostbolt" } }
    IsPlayerSpell = function(id) return spells[id] ~= nil end
    C_Spell = C_Spell or {}
    C_Spell.GetSpellInfo = function(id)
        local s = spells[id]
        if s then return { minRange = s[1], maxRange = s[2], name = s[3] } end
    end
    C_Spell.IsSpellInRange = function(id, unit)
        local s, u = spells[id], MOCK.units[unit]
        if not s or not u or not u.exists or u.noSpell then return nil end
        return u.distance >= s[1] and u.distance <= s[2]
    end
    MOCK.FireEvent("SPELLS_CHANGED")
    OV.Select("combat")

    local tr = tracer(ns, iface)
    local function E(i, name, fields)
        local u = { guid = string.format("Player-4372-0R%06d", i), name = name, class = "WARRIOR", level = 20, combat = true }
        for k, v in pairs(fields) do u[k] = v end
        return MOCK.Enemy(u)
    end
    -- Before the fight: item brackets. Far1's key sorts before Far2's, so only
    -- the order before the fight puts Far2 (nearer) first among "? yd".
    plateAdd("nameplate1", E(10, "Near", { distance = 12 }))
    plateAdd("nameplate2", E(1, "Far1", { distance = 38, noSpell = true }))
    plateAdd("nameplate3", E(2, "Far2", { distance = 18, noSpell = true }))
    plateAdd("nameplate4", E(3, "Sneak", { class = "ROGUE", distance = 14, noSpell = true }))
    -- Hostile NPCs, more than the Overview range-checks in one tick.
    for i = 1, 14 do
        plateAdd("nameplate" .. (10 + i), MOCK.Hostile({ guid = string.format("Creature-0-4372-0-1-6-0R%06d", i),
            name = "Gnoll " .. i, combat = true, distance = 6 + i, noSpell = true }))
    end
    for _ = 1, 8 do tick() end
    local pre = {}
    for _, e in ipairs(OV.Collect(OV.Current(), {})) do
        check(e.rangeOK, "before the fight " .. tostring(e.name) .. " has an item bracket")
        pre[e] = ns.FormatRange(e.lo, e.hi)
    end
    local calls = { item = MOCK.rangeCalls.item, interact = MOCK.rangeCalls.interact }
    check(calls.item > 0, "out of combat the item checks run")

    fight()
    -- The first tick in the fight: no bracket from before it on any row.
    for _, e in ipairs(OV.Collect(OV.Current(), {})) do
        local text = OV.RangeText(e)
        check(not e.rangeOK or e.lo == 30 or e.hi == 30, tostring(e.name) .. ": a bracket from before the fight kept: "
            .. ns.FormatRange(e.lo, e.hi) .. " (was " .. tostring(pre[e]) .. ")")
        if e.name ~= "Near" then check(text == unknown, tostring(e.name) .. ": ? yd in the fight: " .. text) end
    end
    for _, e in pairs(ns.Spotter.nearby) do
        check(not e.rangeOK or e.lo == 30 or e.hi == 30, "Spotter " .. tostring(e.name) .. ": a bracket from before the fight kept")
    end
    for _ = 1, 4 do tick() end
    -- Every other caller of the ladder, in the fight.
    setTarget(MOCK.units.nameplate3)
    local farText = ns.Plates.TargetText(false)
    check(farText and farText:find(unknown, 1, true), "target readout, no spell answers: ? yd: " .. tostring(farText))
    setTarget(MOCK.units.nameplate1)
    local nearText = ns.Plates.TargetText(false)
    check(nearText and nearText:find("< 30 yd", 1, true), "target readout, Frostbolt answers: < 30 yd: " .. tostring(nearText))
    ns.Probe.Run()
    tick()

    -- Spotted in the fight with no range: plain, loud (5 levels up), KoS.
    ns.Journal.SetList("Grim", "kos")
    T.resetOutput()
    MOCK.sounds = {}
    local spotted = {}
    local function spot(token, u)
        plateAdd(token, u)
        spotted[#spotted + 1] = { name = u.name, center = T.alertText(), sounds = #MOCK.sounds }
    end
    spot("nameplate5", E(4, "Plain", { distance = 20, noSpell = true, marker = 1 }))
    spot("nameplate6", E(5, "Loudy", { distance = 22, noSpell = true, level = 25, marker = 2 }))
    spot("nameplate7", E(6, "Grim", { distance = 24, noSpell = true }))
    -- Sneak (a rogue, "? yd") loses its plate: no vanish alert without a distance.
    plateRemove("nameplate4")
    tick()

    check(#MOCK.blocked == 0, "no refused range check: " .. table.concat(MOCK.blocked, ", "))
    check(MOCK.rangeCalls.item == calls.item and MOCK.rangeCalls.interact == calls.interact,
        string.format("no item or interact check in the fight (item %d -> %d, interact %d -> %d)", calls.item,
            MOCK.rangeCalls.item, calls.interact, MOCK.rangeCalls.interact))

    -- The alerts: each fires, none names a distance.
    local function chatLine(name)
        for _, line in ipairs(MOCK.prints) do
            if line:find(name, 1, true) and line:lower():find("enemy", 1, true) then return line end
        end
    end
    for i, s in ipairs(spotted) do
        local line = chatLine(s.name)
        check(s.center and s.center:find(s.name, 1, true), s.name .. ": the spotted alert (centre text): " .. tostring(s.center))
        check(line, s.name .. ": the spotted alert (chat)")
        check(not s.center:find("yd", 1, true) and not line:find("yd", 1, true), s.name .. ": no distance named: " .. line)
        local loud = s.name ~= "Plain"
        local before = i > 1 and spotted[i - 1].sounds or 0
        check((s.sounds > before) == loud, s.name .. ": the loud sound " .. (loud and "plays" or "stays quiet"))
        if loud then check(s.center:find("!! ENEMY", 1, true), s.name .. ": the loud alert: " .. s.center) end
    end
    local vanish = nil
    for _, line in ipairs(MOCK.prints) do if line:find("vanished", 1, true) then vanish = line end end
    check(vanish == nil, "no vanish alert from ? yd: " .. tostring(vanish))

    -- The rows: brackets first, then "? yd" in the order before the fight, then out of view.
    local rows = wideRows(ns)
    local seq, at = {}, {}
    for i, r in ipairs(rows) do seq[i] = r.entry.name at[r.entry.name] = i end
    local order = table.concat(seq, ", ")
    check(at.Near == 1 and rows[1].range:GetText():find("< 30 yd", 1, true), "Near first, a spell bracket: " .. order)
    check(at.Far2 and at.Far1 and at.Far2 < at.Far1, "? yd rows in their order before the fight (Far2 before Far1): " .. order)
    for _, n in ipairs({ "Plain", "Loudy", "Grim" }) do
        check(at[n] and at[n] > at.Far1, n .. ": new in the fight, after the rows seen before it: " .. order)
    end
    local lastLive = 0
    for i, r in ipairs(rows) do
        if r.entry.unit then
            check(lastLive == i - 1, "out of view after every row in view: " .. order)
            lastLive = i
        end
    end
    check(at.Sneak and at.Sneak > lastLive, "Sneak (out of view) after the rows in view: " .. order)
    for _, r in ipairs(rows) do
        local e = r.entry
        if e.unit and e.name ~= "Near" then
            check(r.range:GetText() == unknown, e.name .. ": ? yd in the unknown tone: " .. tostring(r.range:GetText()))
        end
    end
    -- A "? yd" enemy never reads as safe: edge, tags, full opacity.
    for _, n in ipairs({ "Plain", "Loudy", "Grim" }) do
        local r = rows[at[n]]
        check(r:GetAlpha() == 1, n .. ": not dimmed (alpha " .. tostring(r:GetAlpha()) .. ")")
        check(r.edgeTone == OV.Edge(r.entry, ns.ListOf(r.entry.key)), n .. ": its edge (" .. tostring(r.edgeTone) .. ")")
    end
    check(rows[at.Grim].edgeTone == "danger" and hasTag(rows[at.Grim], "KoS"), "Grim: the KoS edge and tag")
    check(#tagsOf(rows[at.Plain]) > 0 and #tagsOf(rows[at.Loudy]) > 0, "Plain and Loudy keep their marker tags")

    -- The trace for the board.
    tr.line("")
    tr.line("In a fight (lockdown): the item and interact range checks are refused; only Frostbolt (30 yd) is asked.")
    tr.line(string.format("  refused calls: %d (blocked list %s); item checks made in the fight: %d, interact: %d",
        #MOCK.blocked, #MOCK.blocked == 0 and "empty" or table.concat(MOCK.blocked, ", "),
        MOCK.rangeCalls.item - calls.item, MOCK.rangeCalls.interact - calls.interact))
    tr.line("  Range column, top to bottom (Range sort):")
    for i, r in ipairs(rows) do
        local e = r.entry
        local tags = tr.tags(r)
        tr.line(string.format("   %2d  %-9s %s   edge=%s  alpha=%.2f  tags=%s%s", i, e.name, tr.toned(r.range:GetText()),
            tostring(r.edgeTone or "none"), r:GetAlpha(), tags ~= "" and tags or "none",
            pre[e] and ("   (before the fight: " .. tr.toned(pre[e]) .. ")") or (e.unit and "   (new in the fight)" or "")))
    end
    tr.line("  Target readout: Far2 " .. tr.toned(farText) .. "   Near " .. tr.toned(nearText))
    tr.line("  Alerts that fired (spotted in the fight, range ? yd):")
    for _, s in ipairs(spotted) do
        tr.line("   " .. s.name .. ": centre " .. tr.toned(s.center) .. "; chat " .. tr.toned(chatLine(s.name))
            .. "; sounds so far " .. s.sounds)
    end
    tr.line("  Vanish alert (it names a distance) for Sneak, ? yd, plate gone: " .. tostring(vanish or "none"))
    local path = os.getenv and os.getenv("TALOD_RANGE_TRACE")
    if path and path ~= "" then tr.write((path:gsub("%%IFACE%%", tostring(iface)))) end

    calm()
    for _ = 1, 4 do tick() end
    local near = rowOf(ns, "Near")
    check(near and near.range:GetText():find("10–15 yd", 1, true), "after the fight the item brackets are back: "
        .. tostring(near and near.range:GetText()))
end
scenarios.range_fight_era = function() rangeFight(11509) end
scenarios.range_fight_forever = function() rangeFight(16001) end
