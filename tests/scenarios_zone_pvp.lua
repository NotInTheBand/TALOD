-- The zone's PvP answer: C_PvP.GetZonePVPInfo gives pvpType, isSubZonePvP,
-- factionName, so its second value is never read as free-for-all; the
-- client's zone text calls a zone free-for-all when pvpType is "arena".
-- The old global (pvpType, isFFA, faction) keeps its reading.
local scenarios, T = ...
local check, boot = T.check, T.boot

scenarios.zone_pvp_c_pvp_order = function()
    local ns = boot(16001)
    local answer
    C_PvP = C_PvP or {}
    local old = C_PvP.GetZonePVPInfo
    C_PvP.GetZonePVPInfo = function() return answer[1], answer[2], answer[3] end

    answer = { "contested", true, "Alliance" }
    local pvpType, isFFA, faction = ns.ZonePvPInfo()
    check(pvpType == "contested", "C_PvP: the type is read")
    check(isFFA == false, "C_PvP: a PvP subzone is not free-for-all")
    check(faction == "Alliance", "C_PvP: the third value is the faction")

    answer = { "arena", false, nil }
    pvpType, isFFA = ns.ZonePvPInfo()
    check(pvpType == "arena" and isFFA == true, "C_PvP: an arena zone is free-for-all, as the client's zone text says")

    answer = { nil, true, nil }
    pvpType, isFFA = ns.ZonePvPInfo()
    check(pvpType == nil and isFFA == nil, "C_PvP: an unknown type leaves free-for-all unknown")

    -- IsAlly: a same-faction player in a PvP subzone is still filtered by faction,
    -- while in a free-for-all zone they are kept.
    answer = { "contested", true, nil }
    local friend = MOCK.Friend({ name = "Mate", guid = "Player-1-M" })
    MOCK.units.target = friend
    check(ns.IsAlly("target") == true, "a PvP subzone does not keep your own faction as enemies")
    answer = { "arena", false, nil }
    check(ns.IsAlly("target") == false, "a free-for-all zone keeps your own faction")

    C_PvP.GetZonePVPInfo = old
end

scenarios.zone_pvp_global_order = function()
    local ns = boot(11509)
    local saved = C_PvP and C_PvP.GetZonePVPInfo
    if C_PvP then C_PvP.GetZonePVPInfo = nil end
    MOCK.zonePvP = "contested"
    MOCK.zonePvPFFA = true
    local pvpType, isFFA = ns.ZonePvPInfo()
    check(pvpType == "contested" and isFFA == true, "the old global's second value is free-for-all")
    MOCK.zonePvP, MOCK.zonePvPFFA = nil, nil
    if C_PvP then C_PvP.GetZonePVPInfo = saved end
end
