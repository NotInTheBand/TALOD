-- Audit leftovers fixed for 0.32.0: hidden reads that must warn, a name that
-- turns readable, fishing encounters revealed later, gold tracking turned back
-- on in an open window, browse rows after an exact read, shared looks of
-- another game version and inside the clock window, plain text at display,
-- auction durations, the Inspect button on Classic Era, coins in tooltips,
-- the reset popup and the cap on kept copies.
local scenarios, T = ...
local check, boot, plateAdd, setTarget, resetOutput, slash =
    T.check, T.boot, T.plateAdd, T.setTarget, T.resetOutput, T.slash

local DAY = 86400

-- secrets-unknown-5: hostility and "can attack" both hidden, the flag readable
-- off: the "?" warning, never silence.
scenarios.int_flag_warn_both_hidden = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    MOCK.playerPvP = false
    MOCK.units.target = MOCK.Enemy({ pvp = false, secret = { enemy = true, canAttack = true, friend = true } })
    local text, _, tone = ns.Safety.TargetFlagRisk()
    check(text and text:find("may flag you") and text:find("?", 1, true) and tone == "unknown", "both hidden: " .. tostring(text))
    MOCK.units.target = MOCK.Enemy({ pvp = false, friend = false, secret = { enemy = true, canAttack = true } })
    text, _, tone = ns.Safety.TargetFlagRisk()
    check(text and tone == "unknown", "both hidden, friend readable no: " .. tostring(text))
    -- Hidden "can attack" with a readable enemy.
    MOCK.units.target = MOCK.Enemy({ pvp = false, secret = { canAttack = true } })
    text = ns.Safety.TargetFlagRisk()
    check(text and text:find("may flag you"), "readable enemy, hidden attack: " .. tostring(text))
    -- A readable friend who is not flagged still says nothing.
    MOCK.units.target = MOCK.Friend({ pvp = false })
    check(ns.Safety.TargetFlagRisk() == nil, "unflagged friend: no warning")
end

-- secrets-unknown-5: whether the target is a player is hidden too.
scenarios.int_flag_warn_player_hidden = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    MOCK.playerPvP = false
    MOCK.units.target = MOCK.Enemy({ pvp = false, secret = { isPlayer = true, canAttack = true } })
    local text, _, tone = ns.Safety.TargetFlagRisk()
    check(text and text:find("?", 1, true) and tone == "unknown", "player and attack hidden: " .. tostring(text))
    MOCK.units.target = MOCK.Enemy({ pvp = false, secret = { isPlayer = true } })
    text = ns.Safety.TargetFlagRisk()
    check(text and tone == "unknown", "player hidden, attackable: " .. tostring(text))
    resetOutput()
    setTarget(MOCK.Enemy({ pvp = false, secret = { isPlayer = true, canAttack = true, enemy = true } }))
    check(T.printed("may flag you"), "printed when targeted")
end

-- secrets-unknown-4: a name that turns readable keeps the sighting announced
-- once: one alert, one journal row, one player record.
scenarios.int_rekey_no_double = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    local fired = 0
    local orig = ns.Alerts.Fire
    ns.Alerts.Fire = function(...) fired = fired + 1 return orig(...) end
    local rowsBefore = #TALODDB.journal
    plateAdd("nameplate1", MOCK.Enemy({ secret = { name = true } }))
    check(fired == 1, "alerted once while nameless: " .. fired)
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 25 do MOCK.Tick(0.3) end
    local e = ns.Spotter.Get("Shadowfang")
    check(e and e.unit == "nameplate1", "re-keyed by name")
    check(fired == 1, "no second alert: " .. fired)
    check(#TALODDB.journal == rowsBefore + 1, "one journal row: " .. (#TALODDB.journal - rowsBefore))
    local row = TALODDB.journal[#TALODDB.journal]
    check(row.key == "Shadowfang" and row.name == "Shadowfang", "the row carries the name: " .. tostring(row.key))
    check(TALODDB.players["Player-4372-0ABCDEF0"] == nil and TALODDB.players.Shadowfang
        and TALODDB.players.Shadowfang.seen == 1, "one player record, by name")
    -- A target read later merges into the same row.
    setTarget(MOCK.units.nameplate1)
    check(#TALODDB.journal == rowsBefore + 1 and fired == 1, "still one row and one alert")
end

-- secrets-unknown-3: an encounter logged while hostility was hidden becomes an
-- enemy encounter when it is revealed, and the fishing enemy sound plays.
scenarios.int_fishing_revealed = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    TALODDB.fishEnemySound = true
    ns.Fishing.IsFishing = function() return true end
    local f = TALODDB.fishing
    local before = #f.threats
    resetOutput()
    plateAdd("nameplate1", MOCK.Enemy({ secret = { enemy = true, canAttack = true } }))
    check(#f.threats == before + 1 and f.threats[#f.threats].k == "e", "counted as unknown first")
    check(#MOCK.sounds == 0, "no sound while unknown")
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 4 do MOCK.Tick(0.3) end
    check(#f.threats == before + 1, "the same encounter, not a second: " .. (#f.threats - before))
    check(f.threats[#f.threats].k == "E", "now an enemy: " .. tostring(f.threats[#f.threats].k))
    check(#MOCK.sounds >= 1, "the enemy sound played")
end

-- economy-1: tracking turned back on while a vendor is still open books the
-- next change to that vendor.
scenarios.int_economy_reenable_open_merchant = function()
    MOCK.money = 10000
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(2.2) MOCK.Tick(0.3)
    local c = ns.Economy.Char()
    MOCK.units.npc = { exists = true, name = "Innkeeper Farley" }
    MOCK.FireEvent("MERCHANT_SHOW")
    TALODDB.economyEnabled = false
    MOCK.Tick(0.5)
    TALODDB.economyEnabled = true
    MOCK.Tick(0.5)
    MOCK.money = MOCK.money - 77
    MOCK.FireEvent("PLAYER_MONEY") MOCK.FireEvent("BAG_UPDATE_DELAYED") MOCK.Tick(0.5)
    MOCK.Tick(5)
    local e = c.log[#c.log]
    check(e and e.amount == -77 and e.kind ~= "other", "booked to the open vendor: " .. tostring(e and e.kind))
end

-- market-1: a full read, then a browse row in the same visit: the exact
-- look's units and auctions stay.
scenarios.int_market_full_then_browse = function()
    local ns = boot(16001)
    local Pr = ns.Prices
    local now = time()
    Pr.Record(2589, 30, 200, now, 12, "Linen Cloth", nil, true)
    local e = Pr.Record(2589, 28, 999, now + 30, nil, "Linen Cloth", true)
    check(e.p == 30 and e.n == 200 and e.a == 12, "exact look kept: " .. tostring(e.p) .. " " .. tostring(e.n) .. " " .. tostring(e.a))
end

-- guild-trust-3 (a): an honest look shared on an older game version, then a
-- counter reset and an inspect: "could not be checked", never a claim.
scenarios.int_trust_build_change = function()
    local ns = boot(11509)
    local A = ns.Audit
    local G = 10000
    local function look(t, src, acquired, build)
        return { t = t, src = src, build = build, v = { acquired = acquired, peak = 10 * G }, d = {}, miss = {}, n = 2 }
    end
    local info = { full = "Old-Mockrealm", classFile = "PALADIN", level = 45 }
    A.Save(info, look(MOCK.now - 5 * DAY, "shared", 900 * G, "1.0.0"))
    A.Save(info, look(MOCK.now, "inspect", 10 * G, A.Build()))
    local c = A.Record("Old-Mockrealm")
    local f = A.Flags(c)
    check(not f.keys:find("claim"), "not a claim: " .. f.keys)
    check(f.level ~= "look", "not a reason to look: " .. tostring(f.level))
    local note
    for _, x in ipairs(f.list) do if x.key:find("^unchecked:") then note = x end end
    check(note and note.weight == 0 and note.text:find("could not be checked (different game version)", 1, true),
        "said as unchecked: " .. tostring(note and note.text))
    check(A.Current(c).src == "inspect", "the flags read the inspect")
end

-- guild-trust-3 (b): a shared look within 10 minutes of an inspect gives way
-- to the inspect; past the window it counts.
scenarios.int_trust_clock_window = function()
    local ns = boot(11509)
    local A = ns.Audit
    local G = 10000
    local function look(t, src, acquired)
        return { t = t, src = src, build = A.Build(), v = { acquired = acquired, peak = 10 * G }, d = {}, miss = {}, n = 2 }
    end
    check(A.CLOCK_SKEW == 600, "the window is 10 minutes")
    local info = { full = "Near-Mockrealm", classFile = "MAGE", level = 30 }
    A.Save(info, look(MOCK.now - 120, "inspect", 900 * G))
    A.Save(info, look(MOCK.now, "shared", 100 * G))
    local c = A.Record("Near-Mockrealm")
    check(A.Current(c).src == "inspect", "inside the window the inspect wins")
    check(not A.Flags(c).keys:find("claim"), "not compared inside the window")
    local info2 = { full = "Far-Mockrealm", classFile = "MAGE", level = 30 }
    A.Save(info2, look(MOCK.now - 700, "inspect", 900 * G))
    A.Save(info2, look(MOCK.now, "shared", 950 * G))
    check(A.Current(A.Record("Far-Mockrealm")).src == "shared", "past the window the newer shared look counts")
end

-- guild-trust-4: values stored before the update (with markup) show plain in
-- the officers' views.
scenarios.int_trust_plain_at_display = function()
    local ns = boot(11509)
    local A = ns.Audit
    local info = { full = "Pal-Mockrealm", classFile = "PALADIN", level = 45 }
    A.Save(info, { t = MOCK.now, src = "shared", build = "|cffff0000Fake|r|Hx|h", v = { acquired = 1 }, d = {}, miss = {}, n = 1 })
    local c = A.Record("Pal-Mockrealm")
    local text = c.snaps[1].build
    check(text:find("|", 1, true), "stored with markup (as an older version kept it)")
    local lines
    local orig = ns.Tooltip.Text
    ns.Tooltip.Text = function(owner, l) lines = l return orig(owner, l) end
    ns.AuditUI.ShowPage(nil, "everyone", "Pal-Mockrealm")
    ns.AuditUI.ShowPage(nil, "history", "Pal-Mockrealm")
    local rows = ns.AuditUI.views.detail.history.list.all or {}
    if rows[1] and rows[1].tooltip then rows[1].tooltip(UIParent) end
    ns.Tooltip.Text = orig
    check(lines, "history tooltip built")
    local all = table.concat(lines or {}, "\n")
    check(all:find("Fake", 1, true) and not all:find("ffff0000", 1, true) and not all:find("|H", 1, true), "plain: " .. all)
end

-- market-4: on Forever a commodity's full look says that only this
-- character's own auctions are known; an item of whole auctions does not.
scenarios.int_market_commodity_note = function()
    local ns = boot(16001)
    local Pr = ns.Prices
    Pr.Record(2589, 30, 60, time(), 2, "Linen Cloth", nil, true)
    Pr.RecordLadder(2589, { { 30, 20, nil, 5 }, { 32, 40, nil, 0 } })
    local function noted(id)
        local plan = ns.AuctionDesk.Detail(id)
        check(plan, "a plan for " .. id)
        for _, r in ipairs(ns.AuctionDeskUI.ControlRows(plan)) do
            if r.text and r.text:find("only this character's own auctions", 1, true) then return true end
        end
        return false
    end
    check(Pr.Ladder(2589).commodity, "a commodity ladder")
    check(noted(2589), "the commodity note is shown")
    Pr.Record(2996, 300, 40, time(), 2, "Bolt of Linen Cloth", nil, true)
    Pr.RecordLadder(2996, { { 300, 20, "Someone" }, { 320, 20, "Other" } }, nil, nil, true)
    check(not Pr.Ladder(2996).commodity and not noted(2996), "whole auctions: no note")
end

-- client-diff-1: Classic Era has no statistics: no Inspect button, no request.
scenarios.int_audit_inspect_era = function()
    InspectFrame = CreateFrame("Frame", "InspectFrame", UIParent)
    local ns = boot(11509)
    local asked = 0
    ns.Audit.Request = function() asked = asked + 1 end
    for _ = 1, 3 do MOCK.Tick(0.5) end
    check(_G.TALODAuditInspectButton == nil, "no Audit button on Inspect")
    InspectFrame.unit = "target"
    InspectFrame:Hide() InspectFrame:Show()
    check(asked == 0, "no request when Inspect opens")
end

scenarios.int_audit_inspect_forever = function()
    InspectFrame = CreateFrame("Frame", "InspectFrame", UIParent)
    GetStatistic = function() return "0" end
    local ns = boot(16001)
    for _ = 1, 3 do MOCK.Tick(0.5) end
    check(_G.TALODAuditInspectButton ~= nil, "the Audit button on Forever")
end

-- client-diff-3: modern durations 1 / 2 / 3 = 12 / 24 / 48 h, anything else
-- "?"; the owned list's time left corrects a mapping it contradicts; the probe
-- names the raw code.
scenarios.int_ah_durations = function()
    MOCK.money = 100000
    C_AuctionHouse = { PostItem = function() end, PostCommodity = function() end }
    C_Item = C_Item or {}
    C_Item.GetItemLink = function() return MOCK.ItemLink(2589, "Linen Cloth") end
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(2.2) MOCK.Tick(0.3)
    local E = ns.Economy
    C_AuctionHouse.PostItem({}, 1, 1, nil, 1300)
    check(E.lastPostDuration.shown == "12 h", "1 = 12 h: " .. tostring(E.lastPostDuration.shown))
    C_AuctionHouse.PostCommodity({}, 3, 5, 100)
    check(E.lastPostDuration.shown == "48 h", "3 = 48 h")
    C_AuctionHouse.PostCommodity({}, 7, 5, 100)
    check(E.lastPostDuration.shown == "?", "unexpected = ?")
    check(not E.ListingOver({ status = "listed", t = time() - 4 * 3600, duration = "?" }), "an unknown duration is never over early")
    -- Posted as 2 (24 h), the game shows 47 h left: the mapping was wrong.
    -- (Another price than the posts above: an auction like theirs could be
    -- any of them, and is not checked.)
    C_AuctionHouse.PostCommodity({}, 2, 5, 120)
    C_AuctionHouse.GetNumOwnedAuctions = function() return 1 end
    C_AuctionHouse.GetOwnedAuctionInfo = function()
        return { itemKey = { itemID = 2589 }, quantity = 5, buyoutAmount = 120, timeLeftSeconds = 47 * 3600 }
    end
    ns.Prices.ReadOwnedModern()
    check(E.durationCheck and not E.durationCheck.ok and E.durationCheck.hours == 48, "contradicted")
    check(E.MODERN_DURATION[2] == "48 h", "corrected for the session")
    ns.Probe.Run()
    local text = table.concat(TALODDB.lastProbe, "\n")
    check(text:find("auction duration: last post raw=2", 1, true), "probe line with the raw code")
end

-- Gold tooltips in coins: the Gold page's own formatter follows the tooltip
-- scope; windows keep the text.
scenarios.int_gold_tooltip_coins = function()
    local ns = boot(11509)
    local F = ns.Economy.FormatMoney
    check(F(12345) == "|cffffd1001g|r |cffc7c7cf23s|r |cffeda55f45c|r", "text outside tooltips: " .. F(12345))
    local inTip = ns.WithCoins(function() return F(-12345) end)
    check(inTip:sub(1, 1) == "-" and inTip:find("|T", 1, true) and not inTip:find("g|r", 1, true), "coins inside: " .. inTip)
    -- A Gold page tile's tooltip is built when shown, in coins.
    ns.EconomyUI.Show()
    local lines
    local orig = ns.Tooltip.Text
    ns.Tooltip.Text = function(owner, l) lines = l return orig(owner, l) end
    local found = false
    for _, t in ipairs(ns.EconomyUI.views.overview.tiles) do
        if not found and t.tip then t:GetScript("OnEnter")(t) found = true end
    end
    ns.Tooltip.Text = orig
    check(found and lines, "a tile tooltip shown")
    check(table.concat(lines or {}, "\n"):find("|T", 1, true), "tile tooltip in coins: " .. table.concat(lines or {}, " / "))
end

-- The reset popup names what is kept.
scenarios.int_reset_popup_text = function()
    local ns = boot(11509)
    local text = StaticPopupDialogs[ns.POPUP .. "RESET"].text
    check(text:find("every log and list", 1, true) and text:find("tracked craft", 1, true) and text:find("sharing answers", 1, true),
        "popup: " .. text)
end

-- Kept copies in store.parked: at most Store.MAX_KEPT per store; only past
-- that is the oldest dropped, and the parked store itself never.
scenarios.int_parked_cap = function()
    local ns = boot(11509)
    local St = ns.Store
    local m = TALODDB.store
    local def = St.Def("journal")
    local real = def.version
    for i = 1, St.MAX_KEPT + 2 do
        MOCK.now = MOCK.now + 10
        TALODDB.store.v.journal = real + 1
        TALODDB.journal = { { t = 1700000000, key = "Future" .. i } }
        St.Load(false)                      -- an older version parks the newer store
        TALODDB.journal = { { t = 1700000000 + i, key = "Older" .. i } }
        def.version = real + 1
        St.Load(false)                      -- the newer one is back: restored, the older data kept whole
        def.version = real
        check(TALODDB.journal[1].key == "Future" .. i, "restored " .. i)
    end
    local kept = {}
    for key, p in pairs(m.parked) do
        if type(key) == "string" and key:find("^journal#") then kept[#kept + 1] = p.data[1].key end
    end
    table.sort(kept)
    check(#kept == St.MAX_KEPT, "capped at " .. St.MAX_KEPT .. ": " .. #kept)
    check(table.concat(kept, ",") == "Older3,Older4,Older5", "the newest kept, the oldest dropped: " .. table.concat(kept, ","))
    check(St.ReportText and true, "report")
    local noted = false
    for _, l in ipairs(m.legacy or {}) do if tostring(l.what):find("moved the oldest kept copy", 1, true) then noted = true end end
    check(noted, "the drop is noted for /talod data")
end

-- Auditor (client-diff-3 leftover): the duration check reads the auction
-- that matches the last post (item, quantity, price), not the first owned
-- auction of the item: an older 48 h listing of it does not "correct" a
-- 24 h post.
scenarios.int_ah_duration_matches_post = function()
    MOCK.money = 100000
    C_AuctionHouse = { PostItem = function() end, PostCommodity = function() end }
    C_Item = C_Item or {}
    C_Item.GetItemLink = function() return MOCK.ItemLink(2589, "Linen Cloth") end
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(2.2) MOCK.Tick(0.3)
    local E = ns.Economy
    C_AuctionHouse.PostCommodity({}, 2, 5, 100)
    local owned = {
        { itemKey = { itemID = 2589 }, quantity = 20, buyoutAmount = 90, timeLeftSeconds = 40 * 3600 },   -- an older 48 h one
        { itemKey = { itemID = 2589 }, quantity = 5, buyoutAmount = 100, timeLeftSeconds = 24 * 3600 - 60 }, -- this post
    }
    C_AuctionHouse.GetNumOwnedAuctions = function() return #owned end
    C_AuctionHouse.GetOwnedAuctionInfo = function(i) return owned[i] end
    ns.Prices.ReadOwnedModern()
    check(E.durationCheck and E.durationCheck.ok, "the post's own auction fits 24 h: " .. tostring(E.durationCheck and E.durationCheck.hours))
    check(E.MODERN_DURATION[2] == "24 h", "the mapping is left alone: " .. tostring(E.MODERN_DURATION[2]))
end

-- Auditor (market-4 leftover): a Forever full scan (the modern list, first
-- row 0) prices stackable items by the unit, but gear (a max stack of 1) is
-- whole auctions: only true commodities get the commodity ladder and note.
scenarios.int_full_scan_commodity_only_stackable = function()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local Pr = ns.Prices
    local stacks = { [2589] = 20, [9500] = 1 }
    local real = GetItemInfo
    function GetItemInfo(id)
        id = tonumber(id)
        if not stacks[id] then return real and real(id) end
        return "Item" .. id, "|Hitem:" .. id .. "|h", 1, 10, 1, "", "", stacks[id], "", 1, 5, 4, 0, 0
    end
    if C_Item then C_Item.GetItemInfo = GetItemInfo end
    local rows = { { 20, 400, 2589, "Linen Cloth", "Al" }, { 1, 5000, 9500, "Bound Belt", "Bo" }, { 1, 5200, 9500, "Bound Belt", "Cy" } }
    local done
    Pr.ReadBulk(function() return #rows end, function(i) return unpack(rows[i + 1]) end, 0, function() done = true end)
    MOCK.RunTimers() MOCK.RunTimers()
    check(done, "scan read")
    check(Pr.Ladder(2589) and Pr.Ladder(2589).commodity, "stackable: a commodity ladder")
    check(Pr.Ladder(9500) and not Pr.Ladder(9500).commodity, "gear: whole auctions, no commodity note")
    GetItemInfo = real
end

-- Auditor (secrets-unknown-3 leftover): an encounter counted as unknown while
-- fishing becomes an enemy one when the game shows it later, also once the
-- last cast is more than 45 s back, while it still belongs to the open
-- fishing session.
scenarios.int_fishing_revealed_late = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    TALODDB.fishEnemySound = true
    local fishing = true
    ns.Fishing.IsFishing = function() return fishing end
    local f = TALODDB.fishing
    f.session = { start = time() - 60, last = time() - 50, x = 0, p = 0, u = 0, e = 0, d = 0 }
    local before = #f.threats
    plateAdd("nameplate1", MOCK.Enemy({ secret = { enemy = true, canAttack = true } }))
    check(#f.threats == before + 1 and f.threats[#f.threats].k == "e", "counted as unknown while fishing")
    fishing = false                                  -- the last cast is over 45 s back now
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 4 do MOCK.Tick(0.3) end
    check(#f.threats == before + 1 and f.threats[#f.threats].k == "E", "still upgraded: " .. tostring(f.threats[#f.threats].k))
end

-- Auditor (client-diff-1 leftover): Classic Era has no statistics, so its
-- Settings › Audit section holds a note instead of settings that do nothing
-- there; WoW Forever keeps them.
scenarios.int_audit_settings_era = function()
    local ns = boot(11509)
    ns.Options.Open()
    MOCK.Tick(0.5)
    local b = ns.Options.Bindings()
    for _, key in ipairs({ "auditOnInspect", "auditGapGold", "auditOtherGold", "auditOtherShare", "auditJumpGold", "auditLevelRule" }) do
        check(b[key] == nil, "Era: no " .. key .. " row")
    end
end

scenarios.int_audit_settings_forever = function()
    GetStatistic = function() return "0" end
    local ns = boot(16001)
    ns.Options.Open()
    MOCK.Tick(0.5)
    check(ns.Options.Bindings().auditOnInspect, "Forever: the Audit settings are there")
end

-- Auditor (secrets-unknown-5 leftover): an NPC target whose details the game
-- hides (whether you can attack it, whether a player controls it, its
-- faction while flagged) warns "may flag you: ?", never silence; a plain
-- readable NPC still says nothing.
scenarios.int_flag_warn_npc_hidden = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    MOCK.playerPvP = false
    local function risk(fields)
        MOCK.units.target = MOCK.Hostile(fields)
        local text, _, tone = ns.Safety.TargetFlagRisk()
        return text, tone
    end
    local text, tone = risk({ faction = "Horde", pvp = true, secret = { canAttack = true } })
    check(text and text:find("may flag you") and tone == "unknown", "attack hidden: " .. tostring(text))
    text, tone = risk({ faction = "Horde", pvp = true, secret = { faction = true } })
    check(text and tone == "unknown", "faction hidden on a flagged NPC: " .. tostring(text))
    text, tone = risk({ pvp = false, playerControlled = false, secret = { playerControlled = true } })
    check(text and tone == "unknown", "whether a player controls it hidden: " .. tostring(text))
    check(risk({ pvp = false }) == nil, "a plain readable NPC: nothing")
    check(risk({ faction = "Alliance", pvp = true, secret = { faction = false } }) == nil, "your own faction's guard: nothing")
end

-- The repeat limit follows the unit, not its shown name: a second player
-- whose name is hidden still warns.
scenarios.int_flag_warn_repeat_by_unit = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    MOCK.playerPvP = false
    TALODDB.flagWarnTarget = true
    resetOutput()
    local function warned()
        local n = 0
        for _, l in ipairs(MOCK.prints) do if tostring(l):find("flag you", 1, true) then n = n + 1 end end
        return n
    end
    MOCK.units.target = MOCK.Enemy({ guid = "Player-1-0000000A", secret = { name = true } })
    MOCK.FireEvent("PLAYER_TARGET_CHANGED")
    MOCK.Tick(0.3)
    local first = warned()
    check(first >= 1, "the first hidden-name player warns")
    MOCK.units.target = MOCK.Enemy({ guid = "Player-1-0000000B", secret = { name = true } })
    MOCK.FireEvent("PLAYER_TARGET_CHANGED")
    MOCK.Tick(0.3)
    check(warned() > first, "a second hidden-name player warns too")
end

---------------------------------------------------------------------------
-- Auditor (secrets-unknown-4 leftovers): a player first seen with name and
-- GUID hidden, a re-sighting under the GUID inside the journal's merge
-- window, a note typed on a GUID-keyed record, and the fishing pole warning,
-- once the name turns readable.
---------------------------------------------------------------------------
local function journalRows(key)
    local n = 0
    for _, r in ipairs(TALODDB.journal or {}) do if r.key == key then n = n + 1 end end
    return n
end

scenarios.int_rekey_from_token = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    local fired = 0
    local orig = ns.Alerts.Fire
    ns.Alerts.Fire = function(...) fired = fired + 1 return orig(...) end
    local rows = #TALODDB.journal
    plateAdd("nameplate1", MOCK.Enemy({ secret = { name = true, guid = true } }))
    check(fired == 1, "one alert while nameless")
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 25 do MOCK.Tick(0.3) end
    check(fired == 1, "no second alert: " .. fired)
    check(#TALODDB.journal == rows + 1 and journalRows("Shadowfang") == 1, "one journal row by name: " .. (#TALODDB.journal - rows))
    check(TALODDB.players.Shadowfang and TALODDB.players.Shadowfang.seen == 1, "one record by name, seen once")
end

scenarios.int_rekey_onto_recent_row = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    plateAdd("nameplate1", MOCK.Enemy())
    T.plateRemove("nameplate1")
    for _ = 1, 78 do MOCK.Tick(1) end
    plateAdd("nameplate1", MOCK.Enemy({ secret = { name = true } }))
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 25 do MOCK.Tick(0.3) end
    check(#TALODDB.journal == 1 and journalRows("Shadowfang") == 1, "one row, no orphan under the GUID: " .. #TALODDB.journal)
    check(TALODDB.players.Shadowfang.seen == 1, "seen once, as with the name readable all along: " .. tostring(TALODDB.players.Shadowfang.seen))
end

scenarios.int_rekey_note_moves = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    plateAdd("nameplate1", MOCK.Enemy({ secret = { name = true } }))
    ns.Journal.SetNote("Player-4372-0ABCDEF0", "ganker")
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 25 do MOCK.Tick(0.3) end
    local r = ns.PlayerRecord("Shadowfang")
    check(r and r.note == "ganker", "the note is found by name: " .. tostring(r and r.note))
    check(TALODDB.players["Player-4372-0ABCDEF0"] == nil, "no record left under the GUID")
end

scenarios.int_rekey_one_pole_warning = function()
    local ns = T.fishingSetup(16001, { secrets = true })
    MOCK.secretMode = true
    MOCK.Tick(1.2)
    check(ns.Fishing.PoleEquipped() == true, "pole in hands")
    local shows = 0
    local show = ns.Alerts.Show
    ns.Alerts.Show = function(text, ...) if tostring(text):find("Fishing pole", 1, true) then shows = shows + 1 end return show(text, ...) end
    plateAdd("nameplate1", MOCK.Enemy({ secret = { name = true } }))
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 20 do MOCK.Tick(1) end
    check(shows == 1, "one pole warning for one player: " .. shows)
end
