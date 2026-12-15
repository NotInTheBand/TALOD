-- TALOD - Alerts: "enemy spotted" warnings (center text, sound, chat),
-- rate-limited per player. Loud alerts are for your kill-on-sight list, classes
-- you chose, skulls and enemies well above your level. Never alerts for a
-- player whose hostility the game hides: unknown is shown in the panel instead.

local ADDON_NAME, ns = ...
local S = ns.Secret

local Alerts = {}
ns.Alerts = Alerts

ns.ALERT_SOUNDS = {
    { key = "raidwarning", label = "Raid warning", kit = (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959 },
    { key = "pvpflag", label = "PvP warning", kit = (SOUNDKIT and SOUNDKIT.PVP_THROUGH_QUEUE) or 8458 },
    { key = "alarm", label = "Alarm clock", kit = (SOUNDKIT and SOUNDKIT.ALARM_CLOCK_WARNING_3) or 12889 },
    { key = "readycheck", label = "Ready check", kit = (SOUNDKIT and SOUNDKIT.READY_CHECK) or 8960 },
}

local lastAlertAt = {}   -- [key] = GetTime()
local alertFrame

local function ApplyFont(fontString, baseObject, scale)
    local file, size = nil, nil
    if baseObject and baseObject.GetFont then file, size = baseObject:GetFont() end
    if file and size then
        fontString:SetFont(file, math.floor(size * (scale or 1) + 0.5), "OUTLINE")
    elseif baseObject then
        fontString:SetFontObject(baseObject)
    end
end
ns.ApplyFont = ApplyFont

local function CreateAlertFrame()
    alertFrame = CreateFrame("Frame", ns.FRAME .. "AlertText", UIParent)
    alertFrame:SetSize(700, 40)
    alertFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 250)
    alertFrame:SetFrameStrata("HIGH")
    alertFrame:EnableMouse(false)
    alertFrame.text = alertFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    alertFrame.text:SetPoint("CENTER")
    alertFrame:Hide()
    alertFrame:SetScript("OnUpdate", function(self, elapsed)
        self.remaining = (self.remaining or 0) - elapsed
        if self.remaining <= 0 then
            self:Hide()
        elseif self.remaining < 0.6 then
            self:SetAlpha(self.remaining / 0.6)
        end
    end)
end

function Alerts.PlayChosenSound()
    for _, sound in ipairs(ns.ALERT_SOUNDS) do
        if sound.key == ns.DB().alertSoundChoice then
            ns.PlaySoundKit(sound.kit)
            return
        end
    end
end

-- How much a center line matters: a loud one over a plain one, danger over
-- the rest. A line never replaces a higher one still on screen.
local function Rank(color, loud)
    local d = ns.GetColor("danger")
    local danger = type(color) == "table" and color[1] == d[1] and color[2] == d[2] and color[3] == d[3]
    return (danger and 2 or 0) + (loud and 1 or 0)
end
Alerts.Rank = Rank

-- Shows a center-screen line. color = {r,g,b}; loud = bigger and longer.
-- Returns false when a higher line is still showing (this one is dropped:
-- its chat line, if any, still goes out).
function Alerts.Show(text, color, loud)
    if not alertFrame then CreateAlertFrame() end
    local rank = Rank(color, loud)
    if alertFrame:IsShown() and (alertFrame.remaining or 0) > 0.6 and rank < (alertFrame.rank or 0) then
        return false
    end
    alertFrame.rank = rank
    if alertFrame.sub then alertFrame.sub:Hide() end
    ApplyFont(alertFrame.text, GameFontNormalLarge, loud and 1.6 or 1.25)
    alertFrame.text:SetText(text)
    color = color or ns.COLORS.neutral
    alertFrame.text:SetTextColor(color[1], color[2], color[3])
    alertFrame.remaining = loud and 4 or 2.5
    alertFrame:SetAlpha(1)
    alertFrame:Show()
    return true
end

-- Good news (a wishlist item dropped): below every enemy line. It never
-- replaces a line still showing and any enemy line replaces it, so center
-- text keeps meaning danger first. Its own tone (teal: none of the safety
-- tones, in either palette) and its own sound, never the enemy sound.
-- The caller rate-limits. Returns true when it showed.
-- The accent (spec 9: its own colour, never a safety tone); line 2 in t1.
Alerts.NOTICE_COLOR = { 1, 0.502, 0.251 }
Alerts.NOTICE_SOUND = (SOUNDKIT and (SOUNDKIT.UI_EPICLOOT_TOAST or SOUNDKIT.IG_QUEST_LIST_COMPLETE)) or 31578
function Alerts.Notice(text, sound, sub)
    if not alertFrame then CreateAlertFrame() end
    if alertFrame:IsShown() and (alertFrame.remaining or 0) > 0.6 then return false end
    alertFrame.rank = -1
    ApplyFont(alertFrame.text, GameFontNormalLarge, 1.25)
    alertFrame.text:SetText(text)
    local c = (ns.Style and ns.Style.COLORS and ns.Style.COLORS.accent) or Alerts.NOTICE_COLOR
    alertFrame.text:SetTextColor(c[1], c[2], c[3])
    -- Line 2 (only on a notice): "on your wishlist · boss · upgrade +11.0%".
    if not alertFrame.sub then
        alertFrame.sub = alertFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        alertFrame.sub:SetPoint("TOP", alertFrame.text, "BOTTOM", 0, -2)
    end
    alertFrame.sub:SetText(sub or "")
    alertFrame.sub:Show()
    alertFrame.remaining = 3
    alertFrame:SetAlpha(1)
    alertFrame:Show()
    if sound ~= false then ns.PlaySoundKit(Alerts.NOTICE_SOUND) end
    return true
end

-- "Shadowfang ?? Rogue <Guild> (KoS)"
function Alerts.Describe(e, withColor)
    local name = e.name or "Unknown"
    if withColor then name = ns.Hex(ns.ClassColor(e.classFile)) .. name .. "|r" end
    local parts = { name, ns.LevelText(e), e.className or ns.ClassName(e.classFile) }
    if e.guild then parts[#parts + 1] = "<" .. e.guild .. ">" end
    local list = ns.ListOf(e.key)
    if list == "kos" then parts[#parts + 1] = "(KoS)" elseif list == "avoid" then parts[#parts + 1] = "(avoid)" end
    return table.concat(parts, " ")
end

local SOURCE_KEYS = { nameplate = "alertOnNameplate", target = "alertOnTarget", mouseover = "alertOnMouseover" }

function Alerts.ShouldAlert(e, source)
    local db = ns.DB()
    if not db.enabled or not db.alertsEnabled then return false end
    if e.hostile ~= true or e.dead then return false end
    local sourceKey = SOURCE_KEYS[source]
    if sourceKey and not db[sourceKey] then return false end
    if ns.ListOf(e.key) ~= "kos" and not e.skull and e.level then
        local mine = S.Call(UnitLevel, "player")
        if mine and e.level - mine < (db.alertMinLevelGap or -60) then return false end
    end
    local now = GetTime()
    if e.keyed and lastAlertAt[e.key] and now - lastAlertAt[e.key] < (db.alertRepeatSeconds or 120) then return false end
    return true
end

function Alerts.Fire(e, source)
    local db = ns.DB()
    if e.keyed then lastAlertAt[e.key] = GetTime() end
    local loud = ns.IsLoud(e)
    local distance = (e.lo or e.hi) and ("  " .. ns.FormatRange(e.lo, e.hi)) or ""
    if db.alertCenterText then
        -- Center text is danger only: the ledger look draws every enemy line
        -- in the danger tone (the classic look keeps the class colour).
        local ledger = ns.Style and ns.Style.IsLedger and ns.Style.IsLedger()
        Alerts.Show((loud and "!! ENEMY: " or "Enemy: ") .. Alerts.Describe(e) .. distance,
            (loud or ledger) and ns.GetColor("danger") or ns.ClassColor(e.classFile), loud)
    end
    if db.alertSound and loud then Alerts.PlayChosenSound() end
    if db.alertChat then
        local zone = GetSubZoneText and S.Call(GetSubZoneText)
        if not zone or zone == "" then zone = GetZoneText and S.Call(GetZoneText) end
        ns.Print((loud and ns.ColorCode("danger") .. "ENEMY|r " or "enemy ") .. Alerts.Describe(e, true)
            .. distance .. (zone and (" — " .. zone) or ""))
    end
end

---------------------------------------------------------------------------
-- Crowd summary (alertCrowd): from the 3rd plain alert within 5 s, one line
-- "5 enemies nearby + 2 ? · 1 KoS · 2 higher level · nearest 20–30 yd"
-- replaces a line each. Leading edge: the first two fire as always, nothing
-- is held back. Loud and kill-on-sight players always alert one by one, with
-- their sound, and are counted in the line. The numbers are read from the
-- Spotter's list when the line is drawn, so they match the panel. One chat
-- line per burst; the burst ends after a full window with no new sighting.
---------------------------------------------------------------------------
local plainTimes = {}     -- GetTime() of recent plain alerts (the window's)
local burst              -- { last, shownAt, dirty, most = { enemies, hidden, kos, higher } }

-- The line's numbers, from the list (in view only): enemies that would pass
-- the level filter; hidden ones as "?" (never folded in, never 0); an
-- unknown level counts as higher; an unknown range is "? yd".
function Alerts.CrowdCounts()
    local db = ns.DB()
    local mine = S.Call(UnitLevel, "player")
    local c = { enemies = 0, hidden = 0, kos = 0, higher = 0 }
    for _, e in pairs(ns.Spotter.nearby) do
        if e.unit and not e.dead then
            if e.hostile == nil then
                c.hidden = c.hidden + 1
            elseif e.hostile == true then
                local kos = ns.ListOf(e.key) == "kos"
                local gapOK = kos or e.skull or not (e.level and mine) or e.level - mine >= (db.alertMinLevelGap or -60)
                if gapOK then
                    c.enemies = c.enemies + 1
                    if kos then c.kos = c.kos + 1 end
                    if e.skull or not e.level or not mine or e.level > mine then c.higher = c.higher + 1 end
                    local near = e.hi or e.lo
                    if near and (not c.nearest or near < (c.nearest.hi or c.nearest.lo)) then c.nearest = e end
                end
            end
        end
    end
    return c
end

function Alerts.CrowdText(c)
    local unknown = ns.ColorCode("unknown")
    local parts = { c.enemies .. (c.enemies == 1 and " enemy" or " enemies") .. " nearby"
        .. (c.hidden > 0 and (" " .. unknown .. "+ " .. c.hidden .. " ?|r") or "") }
    if c.kos > 0 then parts[#parts + 1] = c.kos .. " KoS" end
    if c.higher > 0 then parts[#parts + 1] = c.higher .. " higher level" end
    parts[#parts + 1] = "nearest " .. (c.nearest and ns.FormatRange(c.nearest.lo, c.nearest.hi) or ns.FormatRange())
    return table.concat(parts, " · ")
end

local function ShowCrowd(now, counted)
    local db = ns.DB()
    local c = counted or Alerts.CrowdCounts()
    -- Within one burst a number never goes down.
    local most = burst.most
    for _, k in ipairs({ "enemies", "hidden", "kos", "higher" }) do
        most[k] = math.max(most[k] or 0, c[k])
        c[k] = most[k]
    end
    local text = Alerts.CrowdText(c)
    if db.alertCenterText then Alerts.Show(text, ns.GetColor("danger"), false) end
    if db.alertChat and not burst.chat then
        burst.chat = true
        ns.Print("enemies: " .. text)
    end
    burst.shownAt, burst.dirty = now, false
end

-- While a burst is open a short timer follows it (no per-frame tick: the
-- line costs nothing when no crowd is around).
local timerOn = false
local function CrowdStep()
    timerOn = false
    Alerts.CrowdTick()
    if burst and C_Timer and C_Timer.After then
        timerOn = true
        C_Timer.After(0.25, CrowdStep)
    end
end
local function WatchCrowd()
    if timerOn or not (C_Timer and C_Timer.After) then return end
    timerOn = true
    C_Timer.After(0.25, CrowdStep)
end

local function CrowdSighting(e, now)
    if e.keyed then lastAlertAt[e.key] = now end
    if burst and now - burst.last <= ns.C.CROWD_WINDOW then
        burst.last, burst.dirty = now, true
        return true
    end
    local keep = {}
    for _, t in ipairs(plainTimes) do if now - t <= ns.C.CROWD_WINDOW then keep[#keep + 1] = t end end
    keep[#keep + 1] = now
    plainTimes = keep
    if #plainTimes < ns.C.CROWD_AT then return false end
    -- Only a crowd that is still there: three quick sightings of which one
    -- is left in view fire one by one.
    local c = Alerts.CrowdCounts()
    if c.enemies + c.hidden < ns.C.CROWD_AT then return false end
    burst = { last = now, most = {} }
    ShowCrowd(now, c)
    WatchCrowd()
    return true
end

-- Called by the crowd timer: the line follows the list at most once a second, and
-- the burst ends after a full window with no new sighting.
function Alerts.CrowdTick()
    if not burst then return end
    local now = GetTime()
    if now - burst.last > ns.C.CROWD_WINDOW then
        burst, plainTimes = nil, {}
        return
    end
    if burst.dirty and now - (burst.shownAt or 0) >= 1 then ShowCrowd(now) end
end

function Alerts.InCrowd() return burst ~= nil end

-- A new sighting, or one whose hostility the game showed only after it was
-- listed (revealed: hidden at first, e.g. in combat).
function Alerts.OnSpotted(e, source, isNew, revealed)
    if not isNew and not revealed then return end
    if not Alerts.ShouldAlert(e, source) then return end
    local db = ns.DB()
    local loud = ns.IsLoud(e) or ns.ListOf(e.key) == "kos"
    if db.alertCrowd and not loud then
        if CrowdSighting(e, GetTime()) then return end
    elseif burst then
        -- A loud one fires on its own (its line is above the summary) and
        -- keeps the burst open: it is counted in the line.
        burst.last, burst.dirty = GetTime(), true
    end
    Alerts.Fire(e, source)
end

function Alerts.OnVanished(e)
    -- Muting enemy alerts (panel button, settings) silences this one too.
    if not ns.DB().enabled or not ns.DB().alertsEnabled then return end
    Alerts.Show("Stealther vanished: " .. Alerts.Describe(e) .. "  (last " .. ns.FormatRange(e.lo, e.hi) .. ")",
        ns.GetColor("danger"), true)
    if ns.DB().alertSound then Alerts.PlayChosenSound() end
    if ns.DB().alertChat then
        ns.Print(ns.ColorCode("danger") .. "vanished|r " .. Alerts.Describe(e, true) .. " — probably stealthed nearby.")
    end
end

function Alerts.Test()
    Alerts.Fire({ key = "test", name = "Shadowfang", className = "Rogue", classFile = "ROGUE", skull = true,
        guild = "Test Guild", hostile = true, lo = 8, hi = 10 }, "test")
end

function Alerts.Reset() wipe(lastAlertAt) burst, plainTimes = nil, {} end

-- One player's key changed (name shown or hidden): the repeat limit follows,
-- unless the name is on a list (then the alert by name is wanted).
function Alerts.OnRekeyed(e, oldKey, newKey, listed)
    if listed or not lastAlertAt[oldKey] then return end
    lastAlertAt[newKey] = math.max(lastAlertAt[newKey] or 0, lastAlertAt[oldKey])
end

ns.RegisterModule("Alerts", {
    init = function()
        ns.Spotter.On("spotted", Alerts.OnSpotted)
        ns.Spotter.On("vanished", Alerts.OnVanished)
        ns.Spotter.On("rekeyed", Alerts.OnRekeyed)
    end,
})
