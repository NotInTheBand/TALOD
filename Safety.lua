-- TALOD - Safety (Hardcore): your PvP flag always visible, a warning when
-- your target is one that would flag you, and a banner when you enter
-- contested or hostile territory with the enemies seen there recently.
--
-- Addons cannot stop an action, only warn before it. The warnings fire when
-- you target the player, which is before any spell or attack can land.

local ADDON_NAME, ns = ...
local S = ns.Secret

local Safety = {}
ns.Safety = Safety

local indicator
local lastWarnAt = {}     -- [key] = GetTime()
local WARN_REPEAT = 60
local lastZone

local function db() return ns.DB() end

-- Returns flagged (true/false/nil when hidden) and the seconds until the flag
-- drops (nil when no timer runs).
function Safety.PlayerFlag()
    -- Hidden or missing is unknown, never "off".
    local flagged = UnitIsPVP and S.Call(UnitIsPVP, "player")
    if flagged == nil then return nil end
    local ffa = UnitIsPVPFreeForAll and S.Call(UnitIsPVPFreeForAll, "player") == true
    local remaining
    if flagged and IsPVPTimerRunning and S.Call(IsPVPTimerRunning) == true and GetPVPTimer then
        local ms = S.Call(GetPVPTimer)
        if ms and ms > 0 then remaining = ms / 1000 end
    end
    return flagged or ffa or false, remaining
end

---------------------------------------------------------------------------
-- Flag indicator
---------------------------------------------------------------------------
local function SavePosition(self)
    local point, _, relPoint, x, y = self:GetPoint(1)
    db().flagPoint = { point or "TOP", "UIParent", relPoint or "TOP", math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5) }
end

local function CreateIndicator()
    indicator = CreateFrame("Frame", ns.FRAME .. "Flag", UIParent)
    indicator:SetSize(150, 22)
    indicator:SetFrameStrata("MEDIUM")
    indicator:SetClampedToScreen(true)
    indicator:SetMovable(true)
    indicator:EnableMouse(true)
    indicator:RegisterForDrag("LeftButton")
    indicator:SetScript("OnDragStart", function(self)
        if db().flagLocked and not IsShiftKeyDown() then return end
        self:StartMoving()
    end)
    indicator:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePosition(self)
    end)
    ns.Style.Surface(indicator, "hud")
    indicator.text = indicator:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    -- Ledger: a tag (its shape reads without colour; hidden = the unknown
    -- "?") and the string after it. Classic: the string alone.
    if ns.Style.IsLedger and ns.Style.IsLedger() then
        indicator.tag = ns.Style.Tag(indicator)
        indicator.tag:SetPoint("LEFT", 5, 0)
        indicator.text:SetPoint("LEFT", indicator.tag, "RIGHT", 5, 0)
    else
        indicator.text:SetPoint("CENTER")
    end
    indicator:SetScript("OnEnter", function(self)
        ns.Tooltip.Open(self, "ANCHOR_BOTTOM")
            :Title("PvP flag")
            :Line("Flagged players can be attacked by the enemy faction. Helping a flagged player "
                .. "(heals, buffs) or attacking an enemy player flags you too.")
            :Note(db().flagLocked and "Shift + drag to move." or "Drag to move.")
            :Show()
    end)
    indicator:SetScript("OnLeave", function(self) ns.Tooltip.HideFor(self) end)
    Safety.RestorePosition()
end

function Safety.RestorePosition()
    if not indicator then return end
    local p = db().flagPoint or ns.defaults.flagPoint
    indicator:ClearAllPoints()
    indicator:SetPoint(p[1], UIParent, p[3], p[4], p[5])
end

function Safety.ResetPosition()
    db().flagPoint = { unpack(ns.defaults.flagPoint) }
    Safety.RestorePosition()
end

function Safety.UpdateIndicator()
    if not indicator then return end
    if not db().enabled or not db().flagIndicator then
        indicator:Hide()
        return
    end
    local flagged, remaining = Safety.PlayerFlag()
    local tone
    if flagged == nil then
        tone = "unknown"
        indicator.text:SetText(ns.ColorCode("unknown") .. "PvP: ?|r")
    elseif flagged and remaining then
        tone = "threshold"
        indicator.text:SetText(ns.ColorCode("threshold") .. string.format("PvP ON · off in %d:%02d|r",
            math.floor(remaining / 60), math.floor(remaining % 60)))
    elseif flagged then
        tone = "danger"
        indicator.text:SetText(ns.ColorCode("danger") .. "PvP ON|r")
    else
        tone = "safe"
        indicator.text:SetText(ns.ColorCode("safe") .. "PvP off|r")
    end
    if indicator.tag and indicator.tone ~= tone then
        -- The tone's shape (circle / triangle / diamond); hidden: the unknown "?".
        indicator.tag:Set("", tone)
    end
    indicator.tone = tone
    indicator:Show()
end

---------------------------------------------------------------------------
-- "This would flag you" warnings
---------------------------------------------------------------------------
-- Returns the warning text for the current target, or nil.
function Safety.TargetFlagRisk()
    local flagged = Safety.PlayerFlag()
    if flagged ~= false then return nil end   -- already flagged, or unknown (the indicator says "?")
    if S.Call(UnitIsUnit, "target", "player") then return nil end
    local isPlayer, playerHidden = S.Call(UnitIsPlayer, "target")
    local canAttack, canAttackHidden = S.Call(UnitCanAttack, "player", "target")
    -- Hidden whether it is a player at all: an attackable (or hidden) target
    -- may be an enemy player. Unknown is never silence.
    if playerHidden and canAttack ~= false then
        local name = S.Call(UnitName, "target") or "this target"
        return "Attacking " .. name .. " may flag you for PvP: " .. ns.UnknownText("?") .. " (the game hides whether it is a player)", name, "unknown"
    end
    if not isPlayer and not playerHidden then
        -- Attacking an enemy player's pet or totem, or an NPC of the enemy
        -- faction (guards, flight masters, quest givers), flags you as well.
        -- What the game hides here is "may flag you: ?", never silence.
        local name = S.Call(UnitName, "target") or "this target"
        local function Hidden(what)
            return "Attacking " .. name .. " may flag you for PvP: " .. ns.UnknownText("?") .. " (the game hides " .. what .. ")", name, "unknown"
        end
        if canAttackHidden then return Hidden("whether you can attack it") end
        if canAttack ~= true then return nil end
        local controlled, controlledHidden = S.Call(UnitPlayerControlled, "target")
        if controlled == true then
            return "Attacking " .. name .. " (a player's pet) will flag you for PvP", name
        end
        local mine = S.Call(UnitFactionGroup, "player")
        local theirs, theirsHidden = S.Call(UnitFactionGroup, "target")
        local pvp, pvpHidden = S.Call(UnitIsPVP, "target")
        local enemyFaction = (theirs == "Alliance" or theirs == "Horde") and theirs ~= mine
        if pvp == true and enemyFaction then
            return "Attacking " .. name .. " (" .. theirs .. ") will flag you for PvP", name
        end
        if controlledHidden then return Hidden("whether a player controls it") end
        if (pvp == true or pvpHidden) and theirsHidden then return Hidden("its faction") end
        if pvpHidden and enemyFaction then return Hidden("whether it is flagged") end
        return nil
    end
    local name = S.Call(UnitName, "target") or "this player"
    local flag, flagHidden
    if UnitIsPVP then flag, flagHidden = S.Call(UnitIsPVP, "target") end
    local enemy, enemyHidden = S.Call(UnitIsEnemy, "player", "target")
    local friend, friendHidden = S.Call(UnitIsFriend, "player", "target")
    canAttack = canAttack == true
    if enemy == true and canAttack then
        return "Attacking " .. name .. " will flag you for PvP", name
    end
    -- The game hides this player's side (in combat): an attackable player
    -- may be an enemy. Unknown is never shown as safe.
    if enemyHidden and canAttack and friend ~= true then
        return "Attacking " .. name .. " may flag you for PvP (the game hides their side)", name, "unknown"
    end
    -- Whether they can be attacked is hidden too (or their side is known as
    -- an enemy's): attacking may flag you. Never silence.
    if canAttackHidden and friend ~= true and enemy ~= false then
        return "Attacking " .. name .. " may flag you for PvP: " .. ns.UnknownText("?") .. " (the game hides "
            .. (enemyHidden and "their side" or "whether you can attack them") .. ")", name, "unknown"
    end
    if friend == true and flag == true then
        return "Helping " .. name .. " (heals, buffs) will flag you for PvP", name
    end
    if (friend == true or (friendHidden and not canAttack)) and (flag == true or flagHidden) then
        return "Helping " .. name .. " (heals, buffs) may flag you for PvP (the game hides "
            .. (flagHidden and "their flag" or "their side") .. ")", name, "unknown"
    end
    return nil
end

local function CheckTarget()
    if not db().enabled or not db().flagWarnTarget then return end
    local text, name, tone = Safety.TargetFlagRisk()
    if not text then return end
    -- The repeat limit follows the unit (its GUID, else a player's readable
    -- name and realm): two players whose names are hidden are two warnings,
    -- and so are two NPCs of one name (guards share names). Unknown who it
    -- is: no limit.
    local key = S.Call(UnitGUID, "target")
    if not key and S.Call(UnitIsPlayer, "target") == true then
        local name, realm = S.CallMulti(2, UnitName, "target")
        if type(name) == "string" then key = name .. "-" .. (type(realm) == "string" and realm ~= "" and realm or "") end
    end
    local now = GetTime()
    if key and lastWarnAt[key] and now - lastWarnAt[key] < WARN_REPEAT then return end
    if key then lastWarnAt[key] = now end
    -- "This would flag you" is one of the danger lines (center text is danger
    -- only); "may flag you" (the game hides their side) in the unknown tone.
    tone = tone or "danger"
    ns.Alerts.Show(text, ns.GetColor(tone), false)
    ns.Print(ns.ColorCode(tone) .. text .. ".|r")
end

---------------------------------------------------------------------------
-- Danger-zone banner
---------------------------------------------------------------------------
local BANNER_TYPES = { contested = "Contested territory", hostile = "Enemy territory", combat = "Combat zone" }

function Safety.CheckZone(force)
    if not db().enabled or not db().zoneBanner then return end
    local zone = GetZoneText and S.Call(GetZoneText)
    if not zone or (zone == lastZone and not force) then return end
    lastZone = zone
    local pvpType = ns.ZonePvPInfo()
    local label = BANNER_TYPES[pvpType or ""]
    if not label then return end
    local text = label .. ": " .. zone
    if ns.Journal then
        local count, latest = ns.Journal.ZoneSummary(zone, 86400)
        if count > 0 then
            text = text .. string.format("  —  %d enem%s seen here in 24 h (latest %s, %s ago)", count,
                count == 1 and "y" or "ies", latest.name or ns.UnknownText("?"), ns.FormatAge(time() - (latest.t2 or latest.t)))
        end
    end
    ns.Alerts.Show(text, ns.GetColor(pvpType == "hostile" and "danger" or "threshold"), pvpType == "hostile")
    ns.Print(text)
end

ns.RegisterModule("Safety", {
    init = function()
        CreateIndicator()
        Safety.UpdateIndicator()
    end,
    tick = Safety.UpdateIndicator,
    refresh = function()
        Safety.RestorePosition()
        Safety.UpdateIndicator()
    end,
    events = { "PLAYER_TARGET_CHANGED", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD", "PLAYER_FLAGS_CHANGED" },
    -- Your own flag only: every unit's UNIT_FACTION (a raid, 25 plates) reached
    -- the indicator before.
    playerEvents = { "UNIT_FACTION" },
    onEvent = function(event, unit)
        if event == "UNIT_FACTION" and S.Value(unit) ~= "player" then return end
        if event == "PLAYER_TARGET_CHANGED" then
            CheckTarget()
        elseif event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_ENTERING_WORLD" then
            -- Zone text can lag the event by a moment.
            C_Timer.After(1, function() ns.SafeCall(Safety.CheckZone) end)
        else
            Safety.UpdateIndicator()
        end
    end,
})
