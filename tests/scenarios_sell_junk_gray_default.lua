-- Sell junk's quality default is Gray only (0.34.4). Every setting is written
-- into the saved data at load, so an old save holds "white" whether or not
-- the player chose it: once per account a "white" from before becomes gray,
-- with one chat line; a fresh install starts gray; a choice made after the
-- switch stays, across /reloads.
local scenarios, T = ...
local check, boot = T.check, T.boot

local NOTE = "Sell junk now sells gray items only by default"

local function notes()
    local n = 0
    for _, line in ipairs(MOCK.prints) do if tostring(line):find(NOTE, 1, true) then n = n + 1 end end
    return n
end

-- A /reload on the same saved table: the old frames and events are gone.
local function reload(iface)
    MOCK.FireEvent("PLAYER_LOGOUT")
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    return boot(iface, { db = TALODDB })
end

local function fresh(iface)
    local ns = boot(iface)
    local J = ns.Market.Junk
    check(TALODDB.sellJunkQuality == "gray" and J.QualityCap() == 0, "fresh install: gray only: " .. tostring(TALODDB.sellJunkQuality))
    check(TALODDB.sellJunkGrayDefault == true, "the switch is recorded")
    check(notes() == 0, "fresh install: no chat line")
    reload(iface)
    check(TALODDB.sellJunkQuality == "gray" and notes() == 0, "after a /reload: still gray, no line")
end
scenarios.sell_junk_gray_default_fresh = function() fresh(16001) end
scenarios.sell_junk_gray_default_fresh_era = function() fresh(11509) end

local function oldSave(iface)
    -- A 0.34.3 save: the old default written in, never changed by hand (or
    -- chosen: the two cannot be told apart).
    local ns = boot(iface, { db = { sellJunk = true, sellJunkQuality = "white", welcomeShown = true, distanceHintShown = true } })
    local J = ns.Market.Junk
    check(TALODDB.sellJunkQuality == "gray" and J.QualityCap() == 0, "old save: now gray only: " .. tostring(TALODDB.sellJunkQuality))
    check(notes() == 1, "one chat line: " .. notes())
    check(TALODDB.sellJunk == true, "Sell junk itself left as it was")
    -- The player chooses gray and white again: it stays, across /reloads.
    TALODDB.sellJunkQuality = "white"
    ns = reload(iface)
    check(TALODDB.sellJunkQuality == "white" and ns.Market.Junk.QualityCap() == 1, "chosen after the switch: stays gray and white")
    check(notes() == 1, "no second line after a /reload: " .. notes())
    reload(iface)
    check(TALODDB.sellJunkQuality == "white" and notes() == 1, "and after another /reload")
end
scenarios.sell_junk_gray_default_old_save = function() oldSave(16001) end
scenarios.sell_junk_gray_default_old_save_era = function() oldSave(11509) end

-- An old save already on Gray only: nothing to switch, no line.
scenarios.sell_junk_gray_default_old_gray = function()
    local ns = boot(16001, { db = { sellJunkQuality = "gray", welcomeShown = true, distanceHintShown = true } })
    check(TALODDB.sellJunkQuality == "gray" and TALODDB.sellJunkGrayDefault == true and notes() == 0, "old gray save: unchanged, no line")
    check(ns.Market.Junk.QualityCap() == 0, "gray only")
end

-- A settings reset: back to the default (gray), the switch not repeated.
scenarios.sell_junk_gray_default_reset = function()
    local ns = boot(16001)
    TALODDB.sellJunkQuality = "white"
    ns.Main.ResetSettings()
    check(TALODDB.sellJunkQuality == "gray", "reset: gray only: " .. tostring(TALODDB.sellJunkQuality))
    check(TALODDB.sellJunkGrayDefault == true and notes() == 0, "reset: the switch stays recorded, no line")
end
