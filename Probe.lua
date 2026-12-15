-- TALOD - /talod probe: Phase 0 of the plan. Reports what this client lets
-- the addon read about enemy players, so each feature that depends on it can
-- be built, cut or simplified on evidence. Output goes to a copyable window
-- and to TALODDB.lastProbe (saved on /reload or logout). Never touches a
-- secret beyond type checks.
--
-- Run it near an enemy player: once out of combat and once in combat.

local ADDON_NAME, ns = ...
local S = ns.Secret
local D = S.Describe

local Probe = {}
ns.Probe = Probe

local ADDON_PREFIX = ns.PROBE_PREFIX
local copyFrame

-- Passive counters, collected from load: do enemy cast events reach addons,
-- and do addon messages come back?
local counters = { castEvents = 0, castPlayer = 0, castReadableSpell = 0, castInCombat = 0, addonEcho = {} }

local function CreateCopyFrame()
    -- Same window as the rest of the addon; plain scroll (mouse wheel).
    local f = ns.Style.Window(ns.FRAME .. "ProbeWindow", "Report  |cff8a8a8aCtrl+A, Ctrl+C to copy|r", 720, 460)
    f:Hide()
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    local box = CreateFrame("Frame", nil, f)
    box:SetPoint("TOPLEFT", 12, -48)
    box:SetPoint("BOTTOMRIGHT", -12, 12)
    local boxBg = ns.Style.Texture(box, "BACKGROUND", ns.Style.COLORS.card)
    boxBg:SetAllPoints()
    ns.Style.Border(box, ns.Style.COLORS.cardBorder)

    local scroll, templated = ns.CreateFrameSafe("ScrollFrame", ns.FRAME .. "ProbeScroll", box, nil)
    scroll:SetPoint("TOPLEFT", 8, -8)
    scroll:SetPoint("BOTTOMRIGHT", -8, 8)

    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
    edit:SetWidth(660)
    edit:SetScript("OnEscapePressed", function() f:Hide() end)
    scroll:SetScrollChild(edit)
    if not templated then
        scroll:EnableMouseWheel(true)
        scroll:SetScript("OnMouseWheel", function(self, delta)
            local maxScroll = math.max(0, (edit:GetHeight() or 0) - (self:GetHeight() or 0))
            self:SetVerticalScroll(math.max(0, math.min(maxScroll, self:GetVerticalScroll() - delta * 40)))
        end)
    end
    f.edit = edit
    return f
end

function Probe.ShowText(text)
    copyFrame = copyFrame or CreateCopyFrame()
    copyFrame.edit:SetText(text)
    copyFrame:Show()
    copyFrame.edit:SetFocus()
    copyFrame.edit:HighlightText()
end

local function has(path)
    local t = _G
    for part in path:gmatch("[^%.]+") do
        if type(t) ~= "table" then return "no" end
        t = t[part]
    end
    return t ~= nil and "yes" or "no"
end

-- Describes every return value of a call: "a, b, c", "missing" or "error".
local function pack(...) return { n = select("#", ...), ... } end

local function call(fn, ...)
    if type(fn) ~= "function" then return "missing" end
    local results = pack(pcall(fn, ...))
    if not results[1] then return "error" end
    local n = math.max(1, results.n - 1)
    local out = {}
    for i = 1, math.min(n, 4) do out[i] = D(results[i + 1]) end
    return table.concat(out, ", ")
end

local function valid(event) return tostring(ns.IsEventValid(event)) end

local function UnitReport(out, unit)
    out("%s: name=%s class=%s race=%s level=%s guild=%s", unit, call(UnitName, unit), call(UnitClass, unit),
        call(UnitRace, unit), call(UnitLevel, unit), call(GetGuildInfo, unit))
    out("   player=%s enemy=%s canAttack=%s friend=%s faction=%s pvp=%s ffa=%s dead=%s guid=%s",
        call(UnitIsPlayer, unit), call(UnitIsEnemy, "player", unit), call(UnitCanAttack, "player", unit),
        call(UnitIsFriend, "player", unit), call(UnitFactionGroup, unit), call(UnitIsPVP, unit),
        call(UnitIsPVPFreeForAll, unit), call(UnitIsDeadOrGhost, unit), call(UnitGUID, unit))
    out("   health=%s / %s  power=%s  inCombat=%s  speed=%s", call(UnitHealth, unit), call(UnitHealthMax, unit),
        call(UnitPower, unit), call(UnitAffectingCombat, unit), call(GetUnitSpeed, unit))

    -- Item 2: range checks on an enemy player.
    local parts = {}
    for _, c in ipairs(ns.RANGE_CHECKERS) do
        local r = ns.RunChecker(c, unit)
        parts[#parts + 1] = ns.FormatNumber(c.range) .. (c.kind == "item" and "" or c.kind:sub(1, 1)) .. ":"
            .. (r == true and "IN" or r == false and "OUT" or "nil")
    end
    local lo, hi, ok = ns.ProbeUnitRange(unit)
    out("   range checks: %s", table.concat(parts, " "))
    out("   bracket: %s ok=%s", ns.FormatRange(lo, hi), tostring(ok))
    local spells = {}
    for _, spell in ipairs(ns.KeySpellRanges(unit)) do
        spells[#spells + 1] = spell.name .. ":" .. (spell.inRange == true and "IN" or spell.inRange == false and "OUT" or "nil")
    end
    out("   key spells: %s", #spells > 0 and table.concat(spells, "  ") or "none known")

    -- Item 4: enemy auras (stealth / trinket detection).
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        for _, filter in ipairs({ "HELPFUL", "HARMFUL" }) do
            local aok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, 1, filter)
            if not aok then
                out("   aura %s: error", filter)
            elseif S.IsSecret(aura) then
                out("   aura %s #1: SECRET", filter)
            elseif type(aura) == "table" then
                out("   aura %s #1: spellId=%s name=%s duration=%s", filter, D(aura.spellId), D(aura.name), D(aura.duration))
            else
                out("   aura %s #1: none", filter)
            end
        end
    else
        out("   auras: C_UnitAuras missing (UnitBuff=%s)", has("UnitBuff"))
    end
    out("   nameplate anchor=%s", ns.GetUnitPlateAnchor and (select(2, ns.GetUnitPlateAnchor(unit)) or "none") or "n/a")
end

-- Item 5: addon messages. Sends a probe to each group/guild channel you are
-- in; replies (your own echo) are counted by the CHAT_MSG_ADDON listener.
local function SendAddonProbes(out)
    local api = C_ChatInfo
    if not (api and api.SendAddonMessage) then
        out("addon messages: C_ChatInfo.SendAddonMessage missing (SendAddonMessage=%s)", has("SendAddonMessage"))
        return
    end
    out("addon messages: prefix registered=%s", call(api.IsAddonMessagePrefixRegistered, ADDON_PREFIX))
    local channels = {}
    if IsInRaid and S.Call(IsInRaid) then channels[#channels + 1] = "RAID"
    elseif IsInGroup and S.Call(IsInGroup) then channels[#channels + 1] = "PARTY" end
    if IsInGuild and S.Call(IsInGuild) then channels[#channels + 1] = "GUILD" end
    if #channels == 0 then
        out("   not in a group or guild: nothing sent (join one and probe again)")
    end
    for _, channel in ipairs(channels) do
        out("   send %s: %s  (echo counted so far: %d)", channel, call(api.SendAddonMessage, ADDON_PREFIX, "probe", channel),
            counters.addonEcho[channel] or 0)
    end
end

local function Collect(out)
    local version, build, _, iface = GetBuildInfo()
    out(ns.NAME .. " %s probe — %s", ns.VERSION, date("%Y-%m-%d %H:%M:%S"))
    out("client %s (%s) interface %s, flavor=%s, project=%s, inCombat=%s, lockdown=%s",
        tostring(version), tostring(build), tostring(iface), ns.FLAVOR, tostring(WOW_PROJECT_ID), tostring(ns.InCombat()),
        tostring(InCombatLockdown and InCombatLockdown()))
    out("issecretvalue=%s canaccessvalue=%s", type(issecretvalue), type(canaccessvalue))
    Probe.RefusalLines(out)
    -- The modern Auction House's duration codes (Economy.lua MODERN_DURATION).
    if ns.Economy and C_AuctionHouse then
        local p, k = ns.Economy.lastPostDuration, ns.Economy.durationCheck
        out("auction duration: last post raw=%s shown=%s  my auctions say=%s",
            p and tostring(p.raw) or "none this session", p and tostring(p.shown) or "-",
            k and ("fits " .. k.hours .. " h or longer" .. (k.ok and " (matches)" or " (differs: corrected)")) or "not seen yet (open My auctions)")
    end
    -- Forever: was the surname readable when the saved data loaded? (Store.Me waits for it.)
    if ns.Store then
        out("surname at load=%s  my number=%s  key=%s", tostring(ns.Store.surnameAtLoad), tostring(ns.Store.Me()), tostring(ns.Store.CharKey()))
        out("%s", ns.Store.SurnameSummary() or "surname: no session kept yet")
    end
    local zone = GetZoneText and S.Call(GetZoneText)
    out("zone=%s pvpInfo=%s  hardcore: C_GameRules.IsHardcoreActive=%s (%s)", tostring(zone), call(ns.ZonePvPInfo),
        has("C_GameRules.IsHardcoreActive"), C_GameRules and call(C_GameRules.IsHardcoreActive) or "n/a")
    if ns.Census then
        local mapID, x, y = ns.Census.MapPosition("player")
        out("census: my map=%s position=%s, %s  friendly nameplates=%s  party1 map=%s",
            tostring(mapID), x and string.format("%.3f", x) or "nil", y and string.format("%.3f", y) or "nil",
            tostring(ns.Census.FriendlyPlatesOn()), tostring((ns.Census.MapPosition("party1"))))
    end
    out("skills: GetNumSkillLines=%s (%s) GetSkillLineInfo(1)=%s  stats: UnitStat(1)=%s GetItemStats=%s",
        has("GetNumSkillLines"), call(GetNumSkillLines), call(GetSkillLineInfo, 1), call(UnitStat, "player", 1),
        has("GetItemStats") == "yes" and "yes" or has("C_Item.GetItemStats"))
    out("professions: GetProfessions=%s (%s) GetProfessionInfo(first)=%s  window: GetTradeSkillLine=%s GetCraftDisplaySkillLine=%s "
        .. "C_TradeSkillUI.GetBaseProfessionInfo=%s GetAllRecipeIDs=%s  read: %s",
        has("GetProfessions"), call(GetProfessions), call(GetProfessionInfo, (S.CallMulti(1, GetProfessions))),
        has("GetTradeSkillLine"), has("GetCraftDisplaySkillLine"), has("C_TradeSkillUI.GetBaseProfessionInfo"),
        has("C_TradeSkillUI.GetAllRecipeIDs"), ns.Skills and ns.Skills.Source() or "?")
    out("auction house: C_AuctionHouse=%s SendSearchQuery=%s ReplicateItems=%s GetNumReplicateItems=%s (%s) "
        .. "REPLICATE_ITEM_LIST_UPDATE=%s SearchBar=%s QueryAuctionItems=%s CanSendAuctionQuery=%s",
        has("C_AuctionHouse"), has("C_AuctionHouse.SendSearchQuery"), has("C_AuctionHouse.ReplicateItems"),
        has("C_AuctionHouse.GetNumReplicateItems"), call(C_AuctionHouse and C_AuctionHouse.GetNumReplicateItems),
        valid("REPLICATE_ITEM_LIST_UPDATE"), has("AuctionHouseFrame.SearchBar"), has("QueryAuctionItems"), call(CanSendAuctionQuery))
    -- Loot [VERIFY] on both clients: what the Loot page asks the game first.
    out("loot: GetLootSourceInfo=%s GetLootRollItemLink=%s LOOT_READY=%s START_LOOT_ROLL=%s  waypoints: C_Map.SetUserWaypoint=%s "
        .. "UiMapPoint=%s C_SuperTrack.SetSuperTrackedUserWaypoint=%s  quests: C_QuestLog.GetTitleForQuestID=%s "
        .. "C_QuestLog.IsQuestFlaggedCompleted=%s IsQuestFlaggedCompleted=%s  journal: C_EncounterJournal=%s EJ_GetInstanceInfo=%s "
        .. "SetPortraitTextureFromCreatureDisplayID=%s  items: C_Item.GetItemNameByID=%s Item.CreateFromItemID=%s  "
        .. "DressUpItemLink=%s ChatEdit_InsertLink=%s ColorPickerFrame.SetupColorPickerAndShow=%s",
        has("GetLootSourceInfo"), has("GetLootRollItemLink"), valid("LOOT_READY"), valid("START_LOOT_ROLL"),
        has("C_Map.SetUserWaypoint"), has("UiMapPoint.CreateFromCoordinates"), has("C_SuperTrack.SetSuperTrackedUserWaypoint"),
        has("C_QuestLog.GetTitleForQuestID"), has("C_QuestLog.IsQuestFlaggedCompleted"), has("IsQuestFlaggedCompleted"),
        has("C_EncounterJournal"), has("EJ_GetInstanceInfo"), has("SetPortraitTextureFromCreatureDisplayID"),
        has("C_Item.GetItemNameByID"), has("Item.CreateFromItemID"), has("DressUpItemLink"), has("ChatEdit_InsertLink"),
        has("ColorPickerFrame.SetupColorPickerAndShow"))
    if ns.Loot and ns.Loot.ProbeLines then
        for _, line in ipairs(ns.Loot.ProbeLines()) do out("%s", line) end
    end
    -- Best in Slot (LootBis.lua, a new file): the paper doll's model calls, dual wield, talent trees.
    if ns.LootBis and ns.LootBis.ProbeLines then
        local okBis, bisLines = pcall(ns.LootBis.ProbeLines)
        for _, line in ipairs(okBis and bisLines or { "bis: probe failed" }) do out("%s", line) end
    end
    -- The simulator's game reads (Loot page gains) [VERIFY on Forever].
    if ns.Sim and ns.Sim.ProbeLines then
        local okSim, simLines = pcall(ns.Sim.ProbeLines)
        for _, line in ipairs(okSim and simLines or { "simulator: probe error" }) do out("%s", line) end
    end
    -- Sell junk sells from MERCHANT_SHOW: whether the game took it ("last" after a vendor visit).
    local J = ns.Market and ns.Market.Junk
    if J then
        local gate, scanAt = J.ScanGate()
        local last = J.last
        out("sell junk: MERCHANT_SHOW=%s C_Container.UseContainerItem=%s UseContainerItem=%s CalculateCommodityDeposit=%s "
            .. "CalculateItemDeposit=%s C_Item.IsBound=%s IsInteractingWithNpcOfType=%s BuybackItem=%s house=%s  "
            .. "on=%s scan=%s (%s) refused=%s last=%s sold=%s for %s, stayed=%s",
            valid("MERCHANT_SHOW"), has("C_Container.UseContainerItem"), has("UseContainerItem"),
            has("C_AuctionHouse.CalculateCommodityDeposit"), has("C_AuctionHouse.CalculateItemDeposit"),
            has("C_Item.IsBound"), has("C_PlayerInteractionManager.IsInteractingWithNpcOfType"), has("BuybackItem"),
            tostring(ns.AHHelper and ns.AHHelper.HouseKey and ns.AHHelper.HouseKey()),
            tostring(ns.DB().sellJunk), tostring(gate), scanAt and J.HoursAgo(scanAt) or "never", tostring(J.state.refused),
            last and tostring(last.stopped) or "none", last and tostring(last.units) or "-", last and tostring(last.received) or "-",
            last and tostring(last.stayed) or "-")
    end
    if ns.AuctionDesk and ns.AuctionDesk.LowestDeposit then
        -- [VERIFY] the minimum deposit per client: post a cheap item for the
        -- shortest time, then read the lowest deposit charged here.
        local low, posts = ns.AuctionDesk.LowestDeposit()
        out("deposit: client=%s floor used=%sc lowest charged on your posts=%s (%s posts) CalculateAuctionDeposit=%s GetAuctionSellItemInfo=%s",
            ns.IS_FOREVER and "forever" or "era", tostring(ns.AuctionDesk.MinDeposit()), low and (tostring(low) .. "c") or "none",
            tostring(posts), has("CalculateAuctionDeposit"), has("GetAuctionSellItemInfo"))
    end
    if ns.Fishing then
        local F = ns.Fishing
        out("fishing: spell 7620=%s IsFishingLoot=%s GetLootSlotInfo=%s GetWeaponEnchantInfo=%s (%s) pole=%s lure=%s skill=%s "
            .. "freeSlots=%s autoLoot=%s mapArt=%s (%s)",
            call(GetSpellInfo, 7620), has("IsFishingLoot"), has("GetLootSlotInfo"), has("GetWeaponEnchantInfo"),
            call(GetWeaponEnchantInfo), tostring(F.PoleEquipped()), tostring(F.Lure()), tostring(F.Effective()),
            tostring(F.FreeSlots()), tostring(F.AutoLootOn()), has("C_Map.GetMapArtLayerTextures"),
            call(C_Map and C_Map.GetMapArtLayers, F.Place().mapID or 0))
    end
    out("skill list: C_SkillInfo.GetNumSkillLines=%s (%s) GetSkillLineInfo(1)=%s  UnitDefense=%s UnitAttackBothHands=%s",
        has("C_SkillInfo.GetNumSkillLines"), C_SkillInfo and call(C_SkillInfo.GetNumSkillLines) or "n/a",
        C_SkillInfo and call(C_SkillInfo.GetSkillLineInfo, 1) or "n/a", call(UnitDefense, "player"),
        call(UnitAttackBothHands, "player"))
    -- The C_SkillInfo table's field names, to check the ones Skills tries.
    local first = C_SkillInfo and S.Call(C_SkillInfo.GetSkillLineInfo, 1)
    if type(first) == "table" then
        local keys = {}
        for k, v in pairs(first) do keys[#keys + 1] = tostring(k) .. "=" .. S.Describe(v) end
        table.sort(keys)
        out("   C_SkillInfo line 1: %s", table.concat(keys, " "))
    end
    if ns.Conditions then
        local t, pv = ns.Conditions.ReadTalents(), ns.Conditions.ReadPassives()
        out("talents: GetNumTalentTabs=%s GetTalentInfo=%s C_ClassTalents=%s C_Traits=%s -> %s  passives: %s  form=%s weapon=%s",
            has("GetNumTalentTabs"), has("GetTalentInfo"), has("C_ClassTalents.GetActiveConfigID"), has("C_Traits.GetConfigInfo"),
            t and (t.source .. " " .. t.summary) or "none", pv and #pv.ids or "none", tostring(ns.Conditions.ReadForm()),
            tostring(ns.Conditions.ReadWeaponEnchants()))
        -- Anything the client calls "legacy" (e.g. legacy talents): names only, to find the right API.
        local legacy = {}
        for name, value in pairs(_G) do
            if type(name) == "string" and name:lower():find("legacy") and (type(value) == "function" or type(value) == "table") then
                legacy[#legacy + 1] = name .. (type(value) == "table" and "{}" or "()")
            end
        end
        table.sort(legacy)
        out("globals named *legacy*: %s", #legacy > 0 and table.concat(legacy, " ", 1, math.min(#legacy, 40)) or "none")
    end
    out("my flag: UnitIsPVP=%s IsPVPTimerRunning=%s GetPVPTimer=%s ffa=%s",
        call(UnitIsPVP, "player"), call(IsPVPTimerRunning), call(GetPVPTimer), call(UnitIsPVPFreeForAll, "player"))
    out("events: CLEU=%s NAME_PLATE_UNIT_ADDED=%s UPDATE_MOUSEOVER_UNIT=%s UNIT_HEALTH=%s PLAYER_DEAD=%s PLAYER_FLAGS_CHANGED=%s UNIT_FACTION=%s",
        valid("COMBAT_LOG_EVENT_UNFILTERED"), valid("NAME_PLATE_UNIT_ADDED"), valid("UPDATE_MOUSEOVER_UNIT"),
        valid("UNIT_HEALTH"), valid("PLAYER_DEAD"), valid("PLAYER_FLAGS_CHANGED"), valid("UNIT_FACTION"))
    out("cvar nameplateMaxDistance=%s  nameplateShowEnemies=%s",
        tostring(ns.GetCVarNumber(ns.C.NAMEPLATE_DISTANCE_CVAR)), tostring(ns.GetCVarNumber("nameplateShowEnemies")))

    -- Item 1 and 2: enemy player facts and range, target / mouseover / plates.
    out("")
    out("[1-2,4] enemy players — target, mouseover, then up to 3 player nameplates")
    for _, unit in ipairs({ "target", "mouseover" }) do
        if S.Call(UnitExists, unit) then UnitReport(out, unit) else out("%s: none", unit) end
    end
    local plates, players = 0, 0
    for i = 1, 40 do
        local token = "nameplate" .. i
        if S.Call(UnitExists, token) then
            plates = plates + 1
            if S.Call(UnitIsPlayer, token) then
                players = players + 1
                if players <= 3 then UnitReport(out, token) end
            end
        end
    end
    out("nameplates visible=%d (players %d)", plates, players)
    local live, total = ns.Spotter.Count()
    out("spotter: %d live, %d listed", live, total)

    -- Item 3: casts by nameplate units.
    out("")
    out("[3] UNIT_SPELLCAST_START valid=%s CHANNEL=%s  since the first probe: events=%d from players=%d readable spellID=%d in combat=%d",
        valid("UNIT_SPELLCAST_START"), valid("UNIT_SPELLCAST_CHANNEL_START"), counters.castEvents, counters.castPlayer,
        counters.castReadableSpell, counters.castInCombat)

    -- Item 5.
    out("")
    out("[5] CHAT_MSG_ADDON valid=%s", valid("CHAT_MSG_ADDON"))
    SendAddonProbes(out)
    -- The version channel (Version.lua): "heard N asks" > 0 proves channel addon messages arrive.
    if ns.Version then
        for _, line in ipairs(ns.Version.StatusLines()) do out("%s", line) end
    end
    -- Which window the game opens for a /who, and whether Recruit kept it shut.
    if ns.Guild and ns.Guild.WhoFramesNote then out("%s", ns.Guild.WhoFramesNote()) end
    -- Where loot prices go in chat ([VERIFY] the line break shows as one).
    if ns.Market and ns.Market.LootChat and ns.Market.LootChat.ProbeNote then out("%s", ns.Market.LootChat.ProbeNote()) end

    -- Item 6: battleground APIs.
    out("")
    out("[6] BG: C_UIWidgetManager=%s UPDATE_UI_WIDGET=%s RequestBattlefieldScoreData=%s GetNumBattlefieldScores=%s (%s) C_PvP.GetScoreInfo=%s",
        has("C_UIWidgetManager.GetAllWidgetsBySetID"), valid("UPDATE_UI_WIDGET"), has("RequestBattlefieldScoreData"),
        has("GetNumBattlefieldScores"), call(GetNumBattlefieldScores), has("C_PvP.GetScoreInfo"))
    out("   GetBattlefieldStatus(1)=%s  CHAT_MSG_BG_SYSTEM_ALLIANCE=%s  UPDATE_BATTLEFIELD_SCORE=%s",
        call(GetBattlefieldStatus, 1), valid("CHAT_MSG_BG_SYSTEM_ALLIANCE"), valid("UPDATE_BATTLEFIELD_SCORE"))
    -- The Loot page: what the client answers itself (Loot.lua is a new file: missing until a restart).
    out("")
    if ns.Loot and ns.Loot.ProbeData then ns.Loot.ProbeData(out) else out("loot: Loot.lua not loaded (restart the game)") end
    out("")
    out("Tip: run once out of combat and once in combat, with an enemy player targeted. Addon-message echoes arrive a moment later: probe again to see them.")
end

-- Casts by nameplate units, counted from the first probe of the session on:
-- these events fire for every unit (hundreds a second in a raid or a
-- battleground), so nothing listens to them until a probe asks.
local castFrame
local function CountCast(_, _, arg1, _, arg3)
    -- UNIT_SPELLCAST_*: unit, castGUID, spellID.
    local unit = S.Value(arg1)
    if type(unit) ~= "string" or not unit:find("^nameplate") then return end
    counters.castEvents = counters.castEvents + 1
    if S.Call(UnitIsPlayer, unit) then counters.castPlayer = counters.castPlayer + 1 end
    if S.Value(arg3) then counters.castReadableSpell = counters.castReadableSpell + 1 end
    if ns.InCombat() then counters.castInCombat = counters.castInCombat + 1 end
end
local function CountCasts()
    if castFrame then return end
    castFrame = CreateFrame("Frame")
    ns.RegisterEventSafe(castFrame, "UNIT_SPELLCAST_START")
    ns.RegisterEventSafe(castFrame, "UNIT_SPELLCAST_CHANNEL_START")
    castFrame:SetScript("OnEvent", function(...) ns.SafeCall(CountCast, ...) end)
end

-- Where the game refused one of our calls. ADDON_ACTION_BLOCKED / FORBIDDEN
-- (addon, function) fire inside the refused call, so the stack then still
-- holds our caller. Kept for this session only (cleared at load, saved
-- under refusals): the first REFUSAL_KEEP distinct event + function names,
-- each with one stack taken at its first refusal, a count, first and last
-- time and whether any came in combat; a further new name only adds to
-- "other". A refusal can repeat every frame (a check in combat): after its
-- first one it is a lookup and two counters, never a stack or a new table.
local REFUSAL_KEEP = 3
local REFUSAL_FRAMES = 8
local refusals, refusalIndex
local function NewRefusalLog()
    refusals = { since = time(), kept = {}, other = 0 }
    refusalIndex = { ADDON_ACTION_BLOCKED = {}, ADDON_ACTION_FORBIDDEN = {} }
end
NewRefusalLog()

-- Our frames, without the event dispatch above them (this file, SafeCall, Main's routes).
-- A frame in a Lua file, either form ("Core.lua:439:" or "Core.lua]:439:").
local FILE_FRAME = "%.lua%]?:%d"
local DISPATCH = { "Probe%.lua", "Compat%.lua", "Main%.lua", "xpcall", "^%(tail call%)", "^stack traceback" }
local function RefusalStack()
    local text = type(debugstack) == "function" and debugstack(1, 16, 0) or nil
    local frames, skipping = {}, true
    for line in tostring(text or ""):gmatch("[^\n]+") do
        -- Paths down to the file name: "Guild.lua:123: in function <Guild.lua:120>".
        -- The client writes "[Interface/AddOns/TALOD/Guild.lua]:123: in function
        -- <Interface/AddOns/TALOD/Guild.lua:120>"; older ones '[string "@..."]:123:'.
        line = line:gsub("^%s+", ""):gsub("[^%s\"'<]*[/\\]([%w_%.]+%.lua)", "%1")
        line = line:gsub("%[string \"([%w_%.]+%.lua)\"%]", "%1"):gsub("%[?([%w_%.]+%.lua)%]:", "%1:")
        if skipping then
            local ours = false
            for _, p in ipairs(DISPATCH) do if line:find(p) then ours = true break end end
            skipping = ours
        end
        if not skipping then
            frames[#frames + 1] = #line > 140 and line:sub(1, 140) or line
            if #frames >= REFUSAL_FRAMES then break end
        end
    end
    return frames
end

-- Kept across sessions (saved under refusalLog, newest first, the last
-- REFUSAL_LOG_MAX): one short line per refused name a session, from the
-- kept entry above (its one stack: no stack of its own), rewritten at logout
-- with the session's final count. The session log above is cleared at each
-- load; this one is what is left to read after a play session.
local REFUSAL_LOG_MAX, REFUSAL_LINE_MAX = 20, 160
local sessionLines = 0
local PIECE_FRAMES = { { "Panel", "panel" }, { "FishingHUD", "hud" }, { "GuildMini", "mini" },
    { "CraftTrack", "tracker" }, { "AHPanel", "scan" } }

-- Which TALOD windows were up: the open page, then the floating pieces.
local function OpenWindows()
    local parts = {}
    local page = ns.Nav and ns.Nav.CurrentPage and ns.Nav.CurrentPage()
    if type(page) == "string" then parts[#parts + 1] = page end
    if ns.Nav and ns.Nav.MenuShown and ns.Nav.MenuShown() then parts[#parts + 1] = "home" end
    for _, p in ipairs(PIECE_FRAMES) do
        local f = _G[ns.FRAME .. p[1]]
        if f and f.IsShown and f:IsShown() then parts[#parts + 1] = p[2] end
    end
    return #parts > 0 and table.concat(parts, "+") or "none"
end

-- Our first frame in a file ("Guild.lua:1643") and the game's function right
-- above it, as RefusalLines reads them.
local function Origin(stack)
    local via
    for _, line in ipairs(stack or {}) do
        local file = line:match("([%w_%.]+%.lua):%d+")
        if file then return line:match("([%w_%.]+%.lua:%d+)"), via end
        if line:find("^%[C%]") then
            local c = line:match("^%[C%]: in function '([^']+)'")
            if c ~= "pcall" and c ~= "xpcall" and c ~= "error" then via = c end
        else
            via = nil
        end
    end
    return nil, via
end

local function LogLine(e)
    local at, via = Origin(e.stack)
    local line = string.format("%s %s %s x%d L%s at %s%s win %s", date("%m-%d %H:%M", e.first),
        e.event == "ADDON_ACTION_FORBIDDEN" and "F" or "B", e.fn:sub(1, 40), e.count, e.lock and "1" or "0",
        at or "?", via and (" via " .. via:sub(1, 30)) or "", e.wins or "?")
    return #line > REFUSAL_LINE_MAX and line:sub(1, REFUSAL_LINE_MAX) or line
end

-- This session's lines at the front of the saved log, written again.
local function SaveSessionLines()
    local d = ns.DB()
    local log = type(d.refusalLog) == "table" and d.refusalLog or {}
    d.refusalLog = log
    for _ = 1, math.min(sessionLines, #log) do table.remove(log, 1) end
    local kept = refusals.kept
    for i = 1, #kept do table.insert(log, 1, LogLine(kept[i])) end
    sessionLines = #kept
    if refusals.other > 0 then
        table.insert(log, 1, string.format("%s + %d more refused under other names", date("%m-%d %H:%M"), refusals.other))
        sessionLines = sessionLines + 1
    end
    while #log > REFUSAL_LOG_MAX do table.remove(log) end
    if sessionLines > #log then sessionLines = #log end
end
Probe.SaveRefusalLog = SaveSessionLines

-- At load: a saved log that is not a list of short lines is set aside, not used.
local function CheckRefusalLog()
    local d = ns.DB()
    local v = d.refusalLog
    if v == nil then return end
    local ok = type(v) == "table"
    if ok then
        for k, line in pairs(v) do
            if type(k) ~= "number" or type(line) ~= "string" or #line > REFUSAL_LINE_MAX + 40 then ok = false break end
        end
    end
    if not ok then
        if ns.Store and ns.Store.Quarantine then ns.Store.Quarantine("refusalLog", "refusalLog", "not a list of lines", v, true) end
        d.refusalLog = nil
        return
    end
    while #v > REFUSAL_LOG_MAX do table.remove(v) end
end
Probe.CheckRefusalLog = CheckRefusalLog

function Probe.OnRefusal(event, addon, fnName)
    if S.Value(addon) ~= ADDON_NAME then return end
    local byFn = refusalIndex[event]
    if not byFn then return end
    local fn = S.Value(fnName)
    if type(fn) ~= "string" then fn = "?" end
    local e = byFn[fn]
    if e then
        e.count = e.count + 1
        e.last = time()
        if not e.combat and ns.InCombat() then e.combat = true end
        return
    end
    local log = refusals
    if #log.kept >= REFUSAL_KEEP then
        log.other = log.other + 1
        return
    end
    local now = time()
    e = { event = event, fn = fn, count = 1, first = now, last = now, combat = ns.InCombat(), stack = RefusalStack(),
        lock = InCombatLockdown and InCombatLockdown() and true or false, wins = OpenWindows() }
    log.kept[#log.kept + 1] = e
    byFn[fn] = e
    ns.DB().refusals = log
    SaveSessionLines()
end

function Probe.RefusalLines(out)
    local saved = ns.DB().refusalLog
    if type(saved) == "table" and #saved > 0 then
        out("refusal log (saved, all sessions): %d lines; newest: %s", #saved, tostring(saved[1]))
    else
        out("refusal log (saved, all sessions): empty")
    end
    local log = refusals
    if #log.kept == 0 and log.other == 0 then
        out("refused calls: none this session")
        return
    end
    out("refused calls this session: %d kept, %d other", #log.kept, log.other)
    for _, e in ipairs(log.kept) do
        -- The game's own function the refusal came from, when the stack names it
        -- (its message may say only "UNKNOWN()"): the [C] line right above our
        -- first frame in a file, past a pcall, not a deeper dispatch one. Then
        -- the first 3 frames in a file.
        local via, shown = nil, 0
        for _, line in ipairs(e.stack) do
            if line:find(FILE_FRAME) then break end
            if line:find("^%[C%]") then
                local c = line:match("^%[C%]: in function '([^']+)'")
                if c ~= "pcall" and c ~= "xpcall" and c ~= "error" then via = c end
            else
                via = nil
            end
        end
        out("  %s %s%s x%d  in combat=%s  first %s  last %s", e.event, e.fn, via and (" via " .. via) or "", e.count,
            e.combat and "yes" or "no", date("%H:%M:%S", e.first), date("%H:%M:%S", e.last))
        for _, line in ipairs(e.stack) do
            if shown < 3 and line:find(FILE_FRAME) then
                out("    at %s", line)
                shown = shown + 1
            end
        end
        if shown == 0 then
            for i = 1, math.min(3, #e.stack) do out("    at %s", e.stack[i]) end
        end
    end
end

function Probe.Run()
    CountCasts()
    local lines = {}
    local function out(fmt, ...)
        local ok, msg = pcall(string.format, fmt, ...)
        lines[#lines + 1] = ok and msg or tostring(fmt)
    end
    local ok, err = pcall(Collect, out)
    if not ok then out("probe error: %s", tostring(err)) end
    ns.DB().lastProbe = lines
    Probe.ShowText(table.concat(lines, "\n"))
    ns.Print("probe done. Also saved to SavedVariables (ns.DB().lastProbe) on /reload.")
end

ns.RegisterModule("Probe", {
    -- The refusals come through Main's one event frame, as Guild's and Market's do.
    events = { "CHAT_MSG_ADDON", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "PLAYER_LOGOUT" },
    init = function()
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
            pcall(C_ChatInfo.RegisterAddonMessagePrefix, ADDON_PREFIX)
        end
        -- Last session's refusals stay in the saved file until this load;
        -- the short lines of every session stay in refusalLog.
        NewRefusalLog()
        sessionLines = 0
        ns.DB().refusals = nil
        CheckRefusalLog()
    end,
    onEvent = function(event, arg1, arg2, arg3, arg4)
        if event == "CHAT_MSG_ADDON" then
            if S.Value(arg1) == ADDON_PREFIX and S.Value(arg2) == "probe" then
                local channel = S.Value(arg3) or "?"
                counters.addonEcho[channel] = (counters.addonEcho[channel] or 0) + 1
            end
        elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
            Probe.OnRefusal(event, arg1, arg2)
        elseif event == "PLAYER_LOGOUT" then
            if #refusals.kept > 0 or refusals.other > 0 then
                ns.DB().refusals = refusals
                SaveSessionLines()
            end
        end
    end,
})
