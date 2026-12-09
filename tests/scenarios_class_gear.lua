-- Sell junk's "gear you could use" (Market.lua, Junk.ClassCanUse / KeptKind):
-- only gear the character's class can ever use is kept by its kind. Weapon
-- skills and armor follow Classic 1.12; WoW Forever adds druid polearms and
-- rogue one-handed axes. An unknown class or item kind stays kept.
local scenarios, T = ...
local check, boot = T.check, T.boot

local WEAPON, ARMOR = 2, 4
local function W(sub) return { class = WEAPON, sub = sub, gear = true } end
local function A(sub) return { class = ARMOR, sub = sub, gear = true } end

scenarios.class_gear_druid_forever = function()
    MOCK.class = "DRUID"
    local ns = boot(16001)
    local J = ns.Market.Junk
    check(J.ClassCanUse(W(8)) == false, "druid: two-handed sword is never usable")
    check(J.ClassCanUse(W(19)) == false, "druid: wand is never usable")
    check(J.ClassCanUse(W(7)) == false, "druid: one-handed sword is never usable")
    check(J.ClassCanUse(W(5)) == true, "druid: two-handed mace is usable")
    check(J.ClassCanUse(W(13)) == true, "druid: fist weapon is usable")
    check(J.ClassCanUse(W(6)) == true, "druid on Forever: polearm is usable")
    check(J.ClassCanUse(A(3)) == false, "druid: mail is never usable")
    check(J.ClassCanUse(A(2)) == true, "druid: leather is usable")
    check(J.ClassCanUse(A(8)) == true, "druid: idol is usable")
    check(J.ClassCanUse(A(6)) == false, "druid: shield is never usable")
    check(J.ClassCanUse(A(0)) == true and J.ClassCanUse(A(1)) == true, "rings, cloaks and cloth: everyone")
    check(J.KeptKind(1, W(8), 2) == nil, "druid: a green two-handed sword is not kept as gear you could use")
    check(J.KeptKind(1, W(19), 2) == nil, "druid: a green wand is not kept as gear you could use")
    check(J.KeptKind(1, W(5), 2) == "gear you could use", "druid: a green two-handed mace is kept")
end

scenarios.class_gear_era_differences = function()
    MOCK.class = "DRUID"
    local ns = boot(11509)
    local J = ns.Market.Junk
    check(J.ClassCanUse(W(6)) == false, "druid on Classic Era: polearm is never usable")
    check(J.ClassCanUse(W(0), "ROGUE") == false, "rogue on Classic Era: one-handed axe is never usable")
    check(J.ClassCanUse(W(19), "PRIEST") == true, "priest: wand is usable")
    check(J.ClassCanUse(W(15), "PALADIN") == false, "paladin: dagger is never usable")
    check(J.ClassCanUse(A(4), "PALADIN") == true, "paladin: plate is usable")
    check(J.ClassCanUse(W(4), "HUNTER") == false, "hunter: mace is never usable")
    check(J.ClassCanUse(W(19), "WARRIOR") == false, "warrior: wand is never usable")
end

scenarios.class_gear_rogue_forever_axe = function()
    MOCK.class = "ROGUE"
    local ns = boot(16001)
    check(ns.Market.Junk.ClassCanUse(W(0)) == true, "rogue on Forever: one-handed axe is usable")
    check(ns.Market.Junk.ClassCanUse(W(1)) == false, "rogue: two-handed axe is never usable")
end

scenarios.class_gear_unknown_kept = function()
    MOCK.class = "DRUID"
    local ns = boot(16001)
    local J = ns.Market.Junk
    check(J.ClassCanUse(W(8), "SOMENEWCLASS") == nil, "unknown class: not known, so kept")
    check(J.ClassCanUse(W(9)) == nil, "unknown weapon kind: not known, so kept")
    check(J.ClassCanUse({ class = WEAPON, gear = true }) == nil, "no subclass: not known, so kept")
    check(J.KeptKind(1, { class = WEAPON, gear = true }, 2) == "gear you could use", "unknown stays kept")
    MOCK.class = nil
    check(J.ClassCanUse(W(8)) == nil, "class not readable: kept")
end
