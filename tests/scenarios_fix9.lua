-- The Overview in a fight: its click-to-target buttons sit on a holder of
-- their own, never anchored to the panel or a row, so the panel grows,
-- shrinks and moves in combat without a blocked call. The mock's rule: a frame
-- a protected frame is anchored to becomes protected (and stays so); in combat
-- lockdown its geometry calls are blocked (MOCK.blocked, the scenario fails).
local scenarios, T = ...
local check, boot = T.check, T.boot
local plateAdd, plateRemove = T.plateAdd, T.plateRemove

local function tick() MOCK.Tick(0.3) end

local function start(iface)
    local ns = boot(iface, { secrets = iface == 16001 })
    if iface == 16001 then MOCK.secretMode = true end
    TALODDB.panelRows = 12
    return ns
end

local function secureShown()
    local out = {}
    for _, f in ipairs(MOCK.frames) do
        if f._template == "SecureActionButtonTemplate" and f:IsShown() and f:GetAttribute("type") == "target" then out[#out + 1] = f end
    end
    return out
end

-- The panel, its rows and everything drawn on them (the anchor tree under TALODPanel).
local function underPanel(f)
    local seen = 0
    while f and seen < 40 do
        if f == TALODPanel then return true end
        local p = f._points and f._points[1]
        local rel = p and p[2]
        if type(rel) ~= "table" then rel = f._parent end
        f, seen = rel, seen + 1
    end
    return false
end

local function run(iface)
    local ns = start(iface)
    plateAdd("nameplate1", MOCK.Enemy({ guid = "Player-4372-0000B001", name = "Grukk", level = 30 }))
    tick()
    local shown = secureShown()
    check(#shown == 1, "one target button out of combat: " .. #shown)
    local b = shown[1]
    check(b._parent == TALODPanelClicks, "on the holder")
    for _, f in ipairs(MOCK.frames) do
        if f._protected == "explicit" then
            for _, p in ipairs(f._points) do
                check(not (type(p[2]) == "table" and underPanel(p[2])), "no secure frame anchored into the panel")
            end
        end
    end
    check(not TALODPanel:IsProtected(), "the panel is not protected")
    local row = b.row
    check(row and b._points[1][4] == row:GetLeft() + 3 and b._points[1][5] == row:GetTop(), "over the row's name cell")
    local drivers = MOCK.stateDrivers[TALODPanelClicks]
    check(drivers and drivers.state == "visibility" and drivers.values == "[combat] hide; show", "the holder's combat state driver")

    MOCK.EnterCombat()
    tick()
    check(not TALODPanelClicks:IsShown(), "the game hides the holder in a fight")
    -- The panel changes in the fight: more rows, one gone, a new one.
    local h0 = TALODPanel:GetHeight()
    plateAdd("nameplate2", MOCK.Enemy({ guid = "Player-4372-0000B002", name = "Lowbie", combat = true }))
    plateAdd("nameplate3", MOCK.Enemy({ guid = "Player-4372-0000B003", name = "Zenna", combat = true }))
    tick()
    check(TALODPanel:GetHeight() > h0, "the panel grew in the fight: " .. tostring(h0) .. " -> " .. tostring(TALODPanel:GetHeight()))
    plateRemove("nameplate1")
    tick()
    ns.Panel.ResetPosition()
    tick()
    check(#(MOCK.protectedBlocked or {}) == 0, "no blocked call in the fight: " .. table.concat(MOCK.protectedBlocked or {}, ", "))

    MOCK.LeaveCombat()
    tick()
    check(TALODPanelClicks:IsShown(), "the holder is back after the fight")
    check(#secureShown() >= 1, "target buttons back after the fight")
    for _, f in ipairs(secureShown()) do
        local r = f.row
        check(r and f._points[1][2] == TALODPanelClicks and f._points[1][5] == r:GetTop(), "placed again on its row's cell")
    end
end

scenarios.fix9_panel_in_combat_era = function() run(11509) end
scenarios.fix9_panel_in_combat_forever = function() run(16001) end

-- Safety net: should the panel be protected anyway in a fight, its layout
-- waits (no blocked call) and runs when the fight ends.
scenarios.fix9_layout_waits_when_protected = function()
    local ns = start(16001)
    plateAdd("nameplate1", MOCK.Enemy({ guid = "Player-4372-0000B001", name = "Grukk", level = 30 }))
    tick()
    MOCK.EnterCombat()
    MOCK.Protect(TALODPanel, "anchor")
    local h0 = TALODPanel:GetHeight()
    plateAdd("nameplate2", MOCK.Enemy({ guid = "Player-4372-0000B002", name = "Lowbie", combat = true }))
    tick()
    check(#(MOCK.protectedBlocked or {}) == 0, "nothing blocked: " .. table.concat(MOCK.protectedBlocked or {}, ", "))
    check(ns.Panel.pendingLayout == true and TALODPanel:GetHeight() == h0, "the layout waits for the end of the fight")
    MOCK.lockdown = false
    MOCK.RunStateDrivers()
    TALODPanel._protected = nil
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    tick()
    check(not ns.Panel.pendingLayout and TALODPanel:GetHeight() > h0, "laid out after the fight")
end

-- The in-game check: at each fight's start, lockdown and the panel's and first
-- row's protection, then the same one update into the fight. Short lines in
-- saved data, the last 5 fights.
scenarios.fix9_combat_check_saved = function()
    local ns = start(16001)
    plateAdd("nameplate1", MOCK.Enemy({ guid = "Player-4372-0000B001", name = "Grukk", level = 30 }))
    tick()
    for _ = 1, 7 do
        MOCK.EnterCombat()
        tick()
        MOCK.LeaveCombat()
        tick()
    end
    local log = TALODDB.panelCombatCheck
    check(type(log) == "table" and #log == 5, "the last 5 fights: " .. tostring(log and #log))
    local line = log[1]
    check(line:find("^" .. ns.VERSION:gsub("%.", "%%.") .. " start L0 P0 R[0%-] | in L1 P0 R[0%-]$") ~= nil, "the line: " .. tostring(line))
    for _, l in ipairs(log) do check(#l <= 64, "short: " .. #l) end
end

-- The footer in a fight (Design's ruling for 0.36.10): one line inside the
-- panel, after the combat tag; one string at a time (the target line
-- replaces the hint, never draws beside or over it); a line too long is cut
-- by the game with "..." and shows whole in its tooltip.
local function plain(text) return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function tipText()
    local out = {}
    for i = 1, GameTooltip:NumLines() do
        local l = _G["GameTooltipTextLeft" .. i]
        out[i] = plain(l and l:GetText())
    end
    return table.concat(out, " | ")
end
-- Out of combat the line stops before the hint on its right (both inside);
-- in a fight it may lean on nothing but the panel and its tag.
-- A point on the panel itself must be a bottom one: "RIGHT" / "LEFT" on the
-- panel would pull the line up to the panel's middle (seen in TALOE).
local function insidePanel(fs, besideHint)
    for _, p in ipairs(fs._points or {}) do
        local rel = p[2]
        local ok = rel == TALODPanel or rel == TALODPanel.combatTag or (besideHint and rel == TALODPanel.footerRight)
        if type(rel) == "table" and not ok then return false end
        local onPanel = rel == TALODPanel or type(rel) ~= "table"
        local relPoint = type(rel) == "table" and p[3] or p[1]
        if onPanel and not tostring(relPoint):find("^BOTTOM") then return false end
    end
    return #(fs._points or {}) > 0
end
local function footerStrings()
    local out = {}
    for _, fs in ipairs({ TALODPanel.footer, TALODPanel.footerRight }) do
        if fs:IsShown() and (fs:GetText() or "") ~= "" then out[#out + 1] = fs end
    end
    return out
end

local function footerRun(iface)
    local ns = start(iface)
    local foe = MOCK.Enemy({ guid = "Player-4372-0000B001", name = "Varn", level = 30 })
    plateAdd("nameplate1", foe)
    T.setTarget(foe)
    tick()
    local F = TALODPanel
    check(F.footer:IsShown() and plain(F.footer:GetText()):find("Varn") ~= nil, "out of combat: the target line")
    check(insidePanel(F.footer, true), "out of combat: anchored inside the panel")

    MOCK.EnterCombat()
    tick()
    local tag = F.combatTag
    check(tag:IsShown() and tag._points[1][2] ~= nil and (tag._points[1][2] == "BOTTOMLEFT" or tag._points[1][1] == "BOTTOMLEFT"),
        "the combat tag at the panel's bottom left")
    local shown = footerStrings()
    check(#shown == 1 and shown[1] == F.footer, "in the fight one footer string: " .. #shown)
    check(insidePanel(F.footer), "in the fight the footer is anchored inside the panel, not to another string")
    local text = plain(F.footer:GetText())
    check(text:find("Varn") ~= nil and not text:find("Rows only show"), "the target line replaces the hint: " .. text)

    -- Cut by the game: hovering the line shows it whole.
    F.footer._truncated = true
    GameTooltip:Hide()
    check(F.footerHit and F.footerHit:IsShown(), "the footer's hover strip is up")
    F.footerHit:Fire("OnEnter")
    check(tipText():find("Varn") ~= nil, "the tooltip has the whole line: " .. tipText())
    F.footerHit:Fire("OnLeave")
    -- Not cut: no tooltip.
    F.footer._truncated = false
    GameTooltip:Hide()
    F.footerHit:Fire("OnEnter")
    check(not GameTooltip:IsShown() or GameTooltip:NumLines() == 0, "no tooltip for a line shown whole")

    -- No target in the fight: the hint alone.
    T.setTarget(nil)
    tick()
    shown = footerStrings()
    check(#shown == 1 and plain(shown[1]:GetText()) == ns.Panel.COMBAT_FOOTER, "without a target the hint alone")
    check(#(MOCK.protectedBlocked or {}) == 0, "nothing blocked")
    MOCK.LeaveCombat()
    tick()
end

scenarios.fix9_footer_one_line_era = function() footerRun(11509) end
scenarios.fix9_footer_one_line_forever = function() footerRun(16001) end

-- FIX9-1: the panel hidden by any path (here straight on the frame, as
-- another addon could) takes its target buttons with it; in a fight the
-- change waits (nothing blocked) and runs when it ends.
scenarios.fix9_buttons_follow_panel_hide = function()
    local ns = start(16001)
    plateAdd("nameplate1", MOCK.Enemy({ guid = "Player-4372-0000B001", name = "Grukk", level = 30 }))
    tick()
    check(#secureShown() == 1, "a target button out of combat")
    TALODPanel:Hide()
    check(#secureShown() == 0, "hidden with the panel, before any update")
    tick()
    check(TALODPanel:IsShown() and #secureShown() == 1, "back with the panel's next update")

    MOCK.EnterCombat()
    tick()
    ns.Panel.pendingClicks = false
    TALODPanel:Hide()
    check(#(MOCK.protectedBlocked or {}) == 0 and #MOCK.blocked == 0, "nothing blocked in the fight")
    check(ns.Panel.pendingClicks == true, "queued for the end of the fight")
    MOCK.LeaveCombat()
    tick()
    check(TALODPanel:IsShown() and #secureShown() == 1, "placed again after the fight")
end

-- FIX9-2: after a drag the target buttons sit over their rows at once, not
-- at the next update.
scenarios.fix9_buttons_follow_drag = function()
    local ns = start(16001)
    plateAdd("nameplate1", MOCK.Enemy({ guid = "Player-4372-0000B001", name = "Grukk", level = 30 }))
    tick()
    local b = secureShown()[1]
    local x0, y0 = b._points[1][4], b._points[1][5]
    TALODPanel:Fire("OnDragStart")
    TALODPanel:ClearAllPoints()
    TALODPanel:SetPoint("CENTER", UIParent, "CENTER", 250, -140)
    TALODPanel:Fire("OnDragStop")
    local r = b.row
    check(b:IsShown() and b._points[1][4] == r:GetLeft() + (r.nameCell and r.nameCell[1] or 0) and b._points[1][5] == r:GetTop(),
        "over its row right after the drag")
    check(b._points[1][4] ~= x0 or b._points[1][5] ~= y0, "it moved with the panel")
    -- The game leaves a moved frame anchored by its bottom left to the screen (the mock plays
    -- that): the place saved is the one the panel has after the drag.
    local pt, _, rel, px, py = TALODPanel:GetPoint(1)
    local saved = TALODDB.panelPoint
    check(saved[1] == pt and saved[3] == (rel or pt) and saved[4] == math.floor(px + 0.5) and saved[5] == math.floor(py + 0.5),
        "the place is saved")
end

-- FIX9-1 and FIX9-2 for the fishing HUD: its Weapon row button (and the
-- lure buttons) leave with a hidden HUD and follow a drag at once.
scenarios.fix9_hud_buttons_follow = function()
    local SWORD, SHIELD, POLE = 2000, 2001, 6256
    MOCK.items[SWORD] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON" }
    MOCK.items[SHIELD] = { classID = 4, subclassID = 6, equipLoc = "INVTYPE_SHIELD" }
    local ns = T.fishingSetup(11509, {})
    local function equip(mh, oh)
        MOCK.equippedIDs[17] = oh
        MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 17, oh == nil)
        MOCK.equippedIDs[16] = mh
        MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 16, mh == nil)
        MOCK.Tick(1.2)
    end
    equip(SWORD, SHIELD)
    equip(POLE, nil)
    MOCK.Tick(1.1)
    local hud, rb = TALODFishingHUD, TALODFishingWeaponRowButton
    check(hud and hud:IsShown() and rb and rb:IsShown(), "the Weapon row button over the HUD")

    hud:Fire("OnDragStart")
    hud:ClearAllPoints()
    hud:SetPoint("CENTER", UIParent, "CENTER", -300, 120)
    hud:Fire("OnDragStop")
    local row = ns.FishingUI.HUDRowByKey("weapon")
    check(rb._points[1][4] == row:GetLeft() and rb._points[1][5] == row:GetTop(), "over its row right after the drag")

    hud:Hide()
    for _, name in ipairs({ "TALODFishingWeaponRowButton", "TALODFishingLureAgainButton", "TALODFishingLureButton" }) do
        local b = _G[name]
        check(not (b and b:IsShown()), name .. " hidden with the HUD")
    end
    -- The HUD's own update shows it again while the pole is in hand: the button comes back with it.
    MOCK.Tick(1.1)
    check(rb:IsShown() == hud:IsShown(), "the button goes with the HUD: " .. tostring(rb:IsShown()) .. " / " .. tostring(hud:IsShown()))
end
