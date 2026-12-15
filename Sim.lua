-- TALOD - Sim: the damage simulator behind every gain on the Loot page.
--
-- A fight is you against one target dummy that never fights back, for a set
-- length, played event by event: swing timers, the global cooldown, casts,
-- cooldowns, resources, auras, procs. Each class model (SimClasses*.lua)
-- plugs its priority list and talents into this engine (Sim.RegisterModel).
-- Mechanics are written from how the game works as public sources describe
-- it (docs/DATA.md names each one); base values the game cannot tell at run
-- time come from SimData.lua (tools/gen_sim.py).
--
-- Game first: your stats, weapon damage and speed, weapon skill, talents,
-- the spells you know, their cast times, cooldowns and costs are read from
-- the game when it answers (through ns.Secret: a secret value refuses the
-- run, it never runs on guesses); the generated tables are the fallback, and
-- each value keeps its source (setup.sources).
--
-- Never hitch the game: a run is a Data.Background job with its own budget
-- per frame (smooth / fast / turbo: 5 / 10 / 20 ms), Data.Step inside every
-- fight loop, never started in combat and paused while you are in combat.
-- Nothing runs unasked: jobs start from Sim.Run only.
--
-- Determinism and paired comparisons: fight n of a job uses the same random
-- streams in every setup it compares (one stream per kind of roll), so the
-- gain of an item is measured fight by fight and its error is small.
--
-- Results live in the `lootSim` store (Store.lua), keyed by a fingerprint of
-- what you wear, your talents, level and spec and the run's options (target
-- level, front / behind, length, temporary enchants, a forced variant, the
-- buff preset and its switches); each record names the model version that
-- made it, so an older model's numbers show as "old model", and the preset.
--
-- Buff switches (SimBuffs.lua, setup.mods): consumables, world and party
-- buffs, target debuffs. The engine's only hooks for them: AddStat scales a
-- primary stat by setup.statPct; SpellHit / Deal take plan.taken /
-- takenFlat per school (dealSchool names a DoT key's school); Prepare calls
-- Sim.Buffs.Prepare, Fight calls Sim.Buffs.Start after the model's Start;
-- WithItem calls Sim.Buffs.OnWeapon; SubtractBuffs asks Sim.Buffs.AsBuff for
-- an aura its table lacks. Without switches nothing changes.

local ADDON_NAME, ns = ...
local S = ns.Secret

local Sim = {}
ns.Sim = Sim

Sim.ENGINE = 5                  -- bump when the engine's mechanics change: every result becomes "old model"
local huge, floor, min, max, abs, sqrt = math.huge, math.floor, math.min, math.max, math.abs, math.sqrt

-- Outcomes of one attack.
local MISS, DODGE, PARRY, GLANCE, BLOCK, CRIT, HIT, RESIST = 1, 2, 3, 4, 5, 6, 7, 8
Sim.MISS, Sim.DODGE, Sim.PARRY, Sim.GLANCE, Sim.BLOCK, Sim.CRIT, Sim.HIT, Sim.RESIST =
    MISS, DODGE, PARRY, GLANCE, BLOCK, CRIT, HIT, RESIST
Sim.OUTCOME_NAMES = { "miss", "dodge", "parry", "glance", "block", "crit", "hit", "resist" }

-- Job pacing (plan: smooth / fast / turbo). The Loot page's tool option
-- `lootSimSpeed` picks one; it is declared with the page's settings.
-- Every slice stays inside the shared frame budget (the page's 4 ms worst
-- frame): a faster setting takes a bigger share of a frame, never more than
-- SLICE_MAX, so no single frame gets longer.
Sim.SPEEDS = { smooth = 2, fast = 3, turbo = 3.5 }
Sim.SLICE_MAX = 3.5
local SPEED_KEY = "lootSimSpeed"
Sim.MAX_FIGHTS = 300            -- per setup, at most
Sim.MIN_FIGHTS = 30             -- before the stopping rule may end a run
Sim.TARGET_ERROR = 0.3          -- % of DPS: a run stops once its errors are below this
Sim.VARIANT_FIGHTS = 40         -- per variant on the separate seed block
Sim.VARIANT_BLOCK = 1000003     -- seed offset of that block
Sim.LENGTHS = { 60, 180, 300 }  -- fight length choices (s)
Sim.STEP_EVENTS = 14            -- Data.Step every this many events inside a fight (16 went past
                                -- the 118-count stretch on the merged engine's Best in Slot runs)
Sim.MAX_PRINTS = 8              -- fingerprints kept per character (oldest dropped)
Sim.EVENTS_PER_SECOND = 50      -- a fight ends past this many events per second (real ones: 1-3)

local function Num(v) return type(v) == "number" and v == v and v or nil end

local function SpeedName()
    local d = ns.DB and ns.DB()
    local v = type(d) == "table" and d[SPEED_KEY] or nil
    return Sim.SPEEDS[v] and v or "smooth"
end
Sim.SpeedName = SpeedName
function Sim.Budget() return math.min(Sim.SPEEDS[SpeedName()], Sim.SLICE_MAX) end

---------------------------------------------------------------------------
-- Random numbers: our own streams (math.random's state is shared with every
-- addon). Park-Miller minimal standard: x = x * 16807 mod (2^31 - 1), exact
-- in doubles (16807 * 2^31 < 2^53).
---------------------------------------------------------------------------
local M31 = 2147483647

local function Mix(a, b)
    local h = (a % M31) + 1
    h = (h * 48271 + (b % M31)) % M31
    h = (h * 16807 + 12345) % M31
    if h == 0 then h = 1 end
    return h
end

-- A stream for (seed, fight, kind): the same numbers in every setup.
local function Stream(r, seed, fight, kind)
    local s = Mix(Mix(seed, fight), kind * 7919)
    for _ = 1, 3 do s = s * 16807 % M31 end   -- move away from the seed's neighbourhood
    r.s = s
    return r
end
Sim.Stream = Stream

local function Rand(r)
    local s = r.s * 16807 % M31
    r.s = s
    return s / M31
end
Sim.Rand = Rand

-- Stream kinds: one per kind of roll, so a change in one (an extra swing
-- from haste) does not shift the numbers another kind sees.
local R_MH, R_OH, R_YELLOW, R_PROC, R_SPELL, R_FIGHT, R_PET, R_DAMAGE = 1, 2, 3, 4, 5, 6, 7, 8
Sim.R_MH, Sim.R_OH, Sim.R_YELLOW, Sim.R_PROC, Sim.R_SPELL, Sim.R_FIGHT, Sim.R_PET, Sim.R_DAMAGE =
    R_MH, R_OH, R_YELLOW, R_PROC, R_SPELL, R_FIGHT, R_PET, R_DAMAGE
local STREAMS = 8

---------------------------------------------------------------------------
-- Data (SimData.lua) per client
---------------------------------------------------------------------------
Sim.DATA_BUILD_MS = 2
local function Data()
    local d = ns.SIM_DATA
    if not d then
        -- Built once, on first use (SimData.lua): not carried from login by players who never use it.
        local build = ns.SIM_DATA_BUILD
        if not build then return nil end
        ns.SIM_DATA_BUILD = nil
        -- One table constructor (no pause inside): in a background job it waits for a slice with room
        -- for it (BUILD_MS, about twice its cost on a PC), never at the tail of one another job used.
        if ns.Data and ns.Data.Step then ns.Data.Step(Sim.DATA_BUILD_MS) end
        d = build()
        ns.SIM_DATA = d
    end
    return ns.IS_FOREVER and d.forever or d.era, d
end
Sim.ClientData = Data

---------------------------------------------------------------------------
-- Mechanics (sources in docs/DATA.md, "Simulator")
---------------------------------------------------------------------------
-- Physical damage reduction from armor (Classic): armor / (armor + 400 + 85 * attacker level), at most 75 %.
function Sim.ArmorReduction(armor, level)
    if armor <= 0 then return 0 end
    return min(0.75, armor / (armor + 400 + 85 * level))
end

-- Target armor by level: our table from the creature database (median of
-- normal creatures of that level; 63 = raid bosses' level).
function Sim.TargetArmor(level)
    local _, all = Data()
    local t = all and all.armor
    if not t then return 0 end
    level = max(1, min(#t, floor(level)))
    return t[level]
end

-- Rage from damage dealt (Classic): 7.5 * damage / c, c = 0.0091107836 L^2 + 3.225598133 L + 4.2652911.
function Sim.RageConversion(level)
    return 0.0091107836 * level * level + 3.225598133 * level + 4.2652911
end

---------------------------------------------------------------------------
-- Rules: the combat rules that differ between Classic Era (1.12) and
-- Forever, in one table. A model asks for a rule here instead of writing the
-- number into its code (sources in docs/DATA.md, "Simulator rules").
--
-- Each rule has an Era side and a Forever side (a side left out: the rule
-- does not exist on that client). A side:
--   v      the value the simulator computes with (the best sourced value);
--   tag    how sure it is: "confirmed" (Era: the Classic reference or the
--          established Classic theorycraft; Forever: stated by Blizzard),
--          "guide" (community guides or measurements), "classic" (Forever:
--          the Classic value carried over, nothing says it changed), "guess";
--   lo, hi the ends of the sourced range, for a rule whose value is
--          uncertain (Range; a gain is evaluated at both ends);
--   src    where it comes from; verify: what to check ([VERIFY]) when the
--          tag is not "confirmed"; impl: where the code applies it, when
--          that is not through Rules.Get.
-- `family` groups the rules a result reports as "depends on an unconfirmed
-- constant": rage, hitcrit, dotcrit, poison, table, spell, other.
--
-- Cheap by design: a model reads its rules once per run (in its Prepare)
-- with Rules.Use, which also records them on the run's plan; nothing here
-- runs per swing. Rules.Pin sets a rule for the runs prepared after it (the
-- low / high ends of a range), Rules.AtEnds evaluates a comparison at both.
---------------------------------------------------------------------------
local Rules = {}
Sim.Rules = Rules

Rules.TAGS = { confirmed = 1, guide = 2, classic = 3, guess = 4 }

local RULES = {
    -- Rage from your white hits ----------------------------------------------------------------
    ["rage.white.model"] = { family = "rage",
        era = { v = "damage", tag = "confirmed", src = "Classic rage formula: 7.5 x damage / c(level)" },
        forever = { v = "speed", tag = "confirmed", src = "Blizzard class deep dive (warrior): rage from damage dealt is normalized to the weapon's speed, not its damage" } },
    ["rage.white.perDamage"] = { family = "rage",
        era = { v = 7.5, tag = "confirmed", src = "Classic rage formula; c(level) = Sim.RageConversion" } },
    ["rage.white.critMul"] = { family = "rage",
        -- Era: 1 here: a crit gives twice the rage only because it deals twice the damage.
        era = { v = 1, tag = "confirmed", src = "Classic: no separate crit factor (rage follows damage)" },
        forever = { v = 2, tag = "confirmed", src = "Blizzard development notes: +100 % rage on a crit (warriors Oct 1, bears Oct 8)" } },
    ["rage.white.k2h"] = { family = "rage",
        forever = { v = 4.5, lo = 3.46, hi = 4.5, tag = "guide", src = "community measurement (beta, levels 20-30): two-hander about 4.5 x speed",
            verify = "rage per two-hand swing at level 60 (4.5 x speed, or the one-hand 3.46)" } },
    ["rage.white.kMH"] = { family = "rage",
        forever = { v = 3.46, lo = 3.46, hi = 3.5, tag = "guide", src = "community measurement (beta): main hand about 3.46 x speed (later rage formula's 3.5)",
            verify = "rage per one-hand main-hand swing at level 60" } },
    ["rage.white.kOH"] = { family = "rage",
        forever = { v = 1.73, lo = 1.73, hi = 1.75, tag = "guide", src = "community measurement (beta): off hand about 1.73 x speed (later rage formula's 1.75)",
            verify = "rage per off-hand swing at level 60" } },
    ["rage.white.kBear"] = { family = "rage",
        forever = { v = 3.46, lo = 3.46, hi = 4.5, tag = "guess", src = "no figure for bears; the one-hand factor x the form's attack speed",
            verify = "rage per bear swing (one-hand or two-hand factor)" } },
    ["rage.white.ohSpecBonus"] = { family = "rage",
        era = { v = true, tag = "confirmed", src = "Classic: off-hand rage follows its damage, Dual Wield Specialization included" },
        forever = { v = false, tag = "confirmed", src = "Blizzard development notes Oct 1: Dual Wield Specialization no longer adds off-hand rage" } },
    ["rage.white.glancing"] = { family = "rage",
        era = { v = "damage", tag = "confirmed", src = "Classic: rage follows the glancing blow's damage" },
        forever = { v = "full", tag = "guess", src = "not stated; a landed swing gives its full speed-based rage",
            verify = "rage from a glancing blow (full, or scaled like its damage)" } },
    ["rage.white.extraAttack"] = { family = "rage",
        era = { v = "white", tag = "confirmed", src = "Classic: extra attacks are white main-hand swings" },
        forever = { v = "white", tag = "guess", src = "not stated; extra attacks (Sword Specialization, Windfury Totem, Hand of Justice) count as the swinging weapon's white hit",
            verify = "rage from an extra attack" } },
    ["rage.white.avoided"] = { family = "rage",
        era = { v = 0, tag = "confirmed", src = "Classic: no rage from your missed, dodged or parried swings" },
        forever = { v = 0, tag = "guess", src = "not stated for Forever", verify = "rage from a dodged or parried swing" } },
    ["rage.yellow"] = { family = "rage",
        -- Yellow attacks, Heroic Strike and Maul give no rage from their hit.
        era = { v = 0, tag = "confirmed", src = "Classic: special attacks give no rage from their damage" },
        forever = { v = 0, tag = "guide", src = "community guide: Heroic Strike's hit gives no rage (as Classic)", verify = "rage from Heroic Strike / Maul hits" } },
    ["rage.refundAvoided"] = { family = "rage",
        -- Share of a special attack's cost given back when it misses or is dodged / parried. Not applied yet.
        era = { v = 0.8, lo = 0, hi = 0.8, tag = "guess", src = "used by Classic simulators; no primary source", impl = "not applied", verify = "rage back after a dodged Mortal Strike" },
        forever = { v = 0.8, lo = 0, hi = 0.8, tag = "guess", src = "not stated for Forever", impl = "not applied", verify = "rage back after a dodged special attack" } },
    ["rage.taken.armorAssumed"] = { family = "rage",
        -- Forever: damage-taken rage uses the old formula with a fixed armor share by level, absorbs ignored. Not applied (no incoming damage).
        era = { v = "armor", tag = "confirmed", src = "Classic: 2.5 x damage taken (after armor) / c(level)", impl = "not applied (no incoming damage)" },
        forever = { v = 0.3, lo = 0.2, hi = 0.4, tag = "guess", src = "Blizzard development notes Oct 8: an assumed 20-40 % reduction by level (table not published)", impl = "not applied (no incoming damage)",
            verify = "the assumed armor share per level for rage from damage taken" } },

    -- Hit and crit stats ------------------------------------------------------------------------
    ["stats.unifiedHit"] = { family = "hitcrit",
        era = { v = false, tag = "confirmed", src = "Classic: melee / ranged hit and spell hit are separate" },
        forever = { v = true, tag = "confirmed", src = "Blizzard panel recap: spell, melee and ranged hit chance are combined",
            impl = "Sim.AddStats (an item's hit); the sheet's values are the game's" } },
    ["stats.unifiedCrit"] = { family = "hitcrit",
        era = { v = false, tag = "confirmed", src = "Classic: melee crit and spell crit are separate" },
        forever = { v = false, tag = "confirmed",
            src = "the client (1.60.1.70938): melee 4.74, ranged 7.42 and spell 6.51 % crit on one character, each its own getter (a guide's quote of one crit stat refuted)",
            impl = "Sim.AddStats, Sim.EstimateDelta; the sheet's values are the game's" } },
    ["stats.critRatingPerPct"] = { family = "hitcrit",
        -- An item's crit rating (ITEM_MOD_CRIT_RATING_SHORT) per 1 % crit.
        era = { v = 1, tag = "confirmed", src = "Classic: an item's crit is listed in percent" },
        forever = { v = 14, tag = "confirmed", src = "client tooltips of 13036 and 18821, build 70938: 14 crit rating, \"by 1.0%\"",
            impl = "Rules.HitCrit (an item's stats), Sim.EstimateDelta" } },
    ["stats.spellCritRatingPerPct"] = { family = "hitcrit",
        -- An item's spell crit rating (ITEM_MOD_CRIT_SPELL_RATING_SHORT) per 1 % spell crit. Applied when an
        -- item's stats go onto a setup (Sim.AddStats) and in the estimate: its other end is played on the
        -- swaps rebuilt with it (`itemTime`).
        era = { v = 1, tag = "confirmed", src = "Classic: an item's spell crit is listed in percent" },
        forever = { v = 14, lo = 10, hi = 14, tag = "guess", itemTime = true,
            src = "not measured: crit rating is 14 to 1 % (two client tooltips), hit rating 10",
            impl = "Rules.HitCrit (an item's stats), Sim.EstimateDelta",
            verify = "spell crit rating per 1 % spell crit (14 like crit, or 10) on an item tooltip" } },
    ["stats.hasteRatingPerPct"] = { family = "hitcrit",
        -- An item's haste rating: its own scale, never the hit scale. Nothing reads it yet.
        forever = { v = 10, lo = 10, hi = 14, tag = "guess", src = "not measured on Forever (hit 10, crit 14 to 1 %)",
            impl = "not applied (the simulator reads no haste rating)", verify = "haste rating per 1 % on an item tooltip" } },
    ["stats.expertiseRatingPerPoint"] = { family = "hitcrit",
        -- An item's expertise rating: its own scale, never the hit scale. Nothing reads it yet.
        forever = { v = 10, lo = 10, hi = 14, tag = "guess", src = "not measured on Forever (hit 10, crit 14 to 1 %)",
            impl = "not applied (the simulator reads no expertise rating)", verify = "expertise rating per 1 % on an item tooltip" } },
    ["stats.hitRatingPerPct"] = { family = "hitcrit",
        -- An item's hit (ITEM_MOD_HIT_RATING_SHORT, ITEM_MOD_HIT_SPELL_RATING_SHORT) per 1 % hit.
        era = { v = 1, tag = "confirmed", src = "Classic: an item's hit is listed in percent" },
        forever = { v = 10, tag = "confirmed",
            src = "the client (1.60.1.70938): an item with hit rating 10 says \"Improves your chance to hit by 1.0%\"",
            impl = "Rules.HitCrit (an item's stats), Sim.EstimateDelta" } },
    ["stats.sheetCritPerSkill"] = { family = "hitcrit",
        -- Melee crit per point of main-hand weapon skill (the sheet's crit holds the worn weapon's).
        era = { v = 0.04, tag = "guide", src = "Classic theorycraft: 0.04 % crit per point of weapon skill", impl = "Sim.WithItem (a main-hand swap of another skill)",
            verify = "the sheet's crit after swapping to a weapon of another skill" },
        forever = { v = 0.04, tag = "confirmed", src = "the client (1.60.1.70938): 17 skill points moved the sheet's melee crit by 0.68",
            impl = "Sim.WithItem (a main-hand swap of another skill)" } },
    ["stats.manaPerInt"] = { family = "spell",
        era = { v = 15, tag = "confirmed", src = "Classic attribute reference", impl = "classStats manaPerInt" },
        forever = { v = 15, tag = "confirmed", src = "the client (1.60.1.70938): 15 mana per Intellect", impl = "classStats manaPerInt" } },
    ["speed.baseline"] = { family = "other",
        -- Cast and swing time x this. A character measured 15 % faster swings and casts: Might of
        -- Stormwind (SimBuffs, a world buff), not a Forever baseline.
        forever = { v = 1, tag = "confirmed",
            src = "client tooltip of 460939, build 70938: the 15 % faster swings and casts were Might of Stormwind (a world buff), no baseline",
            impl = "Sim.Fight: swings (hasteMul)" } },
    ["stats.crossFeed"] = { family = "hitcrit",
        -- Agility raising spell crit, Intellect raising melee crit.
        era = { v = false, tag = "confirmed", src = "Classic: Agility gives melee crit, Intellect spell crit" },
        forever = { v = false, tag = "guess", src = "unknown", impl = "the Classic conversions", verify = "does Intellect raise melee crit and Agility spell crit" } },
    ["racial.humanCrit"] = { family = "hitcrit",
        forever = { v = 1, tag = "confirmed", src = "Blizzard development notes Oct 26: Human +1 % crit", impl = "the sheet's crit (GetCritChance)" } },
    ["racial.dwarfHit"] = { family = "hitcrit",
        forever = { v = 1, tag = "confirmed", src = "Blizzard development notes Oct 26: Dwarf +1 % hit", impl = "the sheet's hit (GetHitModifier)" } },
    ["racial.orcCrit"] = { family = "hitcrit",
        forever = { v = 0, tag = "confirmed", src = "Blizzard final tuning: Orc Savage removed", impl = "the sheet" } },
    ["racial.weaponSkill"] = { family = "table",
        era = { v = 5, tag = "confirmed", src = "Classic racial weapon skill (+5)", impl = "the game's skill numbers" },
        forever = { v = 0, tag = "confirmed", src = "Blizzard panel recap: no racial grants weapon skill", impl = "the game's skill numbers" } },
    ["offhand.dwsHit"] = { family = "hitcrit",
        forever = { v = 0, tag = "confirmed", src = "Blizzard development notes Oct 1: Dual Wield Specialization no longer grants hit" } },
    ["offhand.furiousPrecision"] = { family = "hitcrit",
        -- Off-hand hit per rank (warrior). Not applied yet (not in the talent data).
        forever = { v = { 4, 7, 10 }, tag = "confirmed", src = "Blizzard development notes Oct 1", impl = "not applied (not in the talent data)" } },
    ["offhand.furiousPrecisionOnSheet"] = { family = "hitcrit",
        forever = { v = false, tag = "guess", src = "an off-hand-only bonus is probably not in the sheet's hit", impl = "not applied",
            verify = "does GetHitModifier include Furious Precision" } },

    -- Attack table (melee) ---------------------------------------------------------------------
    ["table.hitCapBoss"] = { family = "table",
        -- Hit for 0 % miss with a special attack against a level 63 at 300 skill.
        era = { v = 9, tag = "confirmed", src = "Classic attack table: 8 % miss + 1 % suppression", impl = "Sim.MeleeTable" },
        forever = { v = 9, lo = 8, hi = 9, tag = "guide", src = "guides disagree: 8 % (two, from an Oct 15 build) and 9 %",
            impl = "Sim.MeleeTable, through table.hitSuppression", derived = "table.hitSuppression",
            verify = "hit needed against a level 63 boss" } },
    ["table.hitSuppression"] = { family = "table",
        era = { v = 1, tag = "confirmed", src = "Classic: the first 1 % of hit is lost against targets 11+ defense above", impl = "Sim.MeleeTable (Rules.Get)" },
        forever = { v = 1, lo = 0, hi = 1, tag = "classic", src = "Classic value; the 8 % guides imply none", impl = "Sim.MeleeTable (Rules.Get)",
            verify = "hit suppression against level 63" } },
    ["table.skillAbovePerPoint"] = { family = "table",
        -- Miss and dodge per point of weapon skill above the target's defense (%).
        era = { v = 0.04, tag = "confirmed", src = "Classic attack table (skill above defense)", impl = "Sim.MeleeTable uses 0.1 (to change)" },
        forever = { v = 0.04, tag = "confirmed", src = "beta measurement: about 0.04 % per point; the client (1.60.1.70938): the sheet's crit moves 0.04 per skill point",
            impl = "Sim.MeleeTable uses 0.1 (to change)",
            verify = "miss per point of weapon skill" } },
    ["table.dwMiss"] = { family = "table",
        era = { v = 19, tag = "confirmed", src = "Classic: +19 % miss for dual-wield white swings", impl = "Sim.MeleeTable" },
        forever = { v = 19, tag = "guide", src = "guides quote about 24 % / 27-29 % totals, consistent with +19", impl = "Sim.MeleeTable",
            verify = "dual-wield miss penalty" } },
    ["table.glanceChanceBoss"] = { family = "table",
        era = { v = 40, tag = "confirmed", src = "Classic: 10 % + 2 % per defense point above level x 5 (40 % vs 63)", impl = "Sim.MeleeTable" },
        forever = { v = 40, tag = "classic", src = "Blizzard's beta known issues call the chance correct", impl = "Sim.MeleeTable",
            verify = "glancing chance against level 63" } },
    ["table.glanceDamageBoss"] = { family = "table",
        era = { v = 0.65, tag = "confirmed", src = "Classic: 65 % damage at 300 skill vs 63, 85 % at 305, 95 % at 308", impl = "Sim.MeleeTable" },
        forever = { v = 0.65, tag = "classic", src = "Blizzard's beta known issues: the reduction vs higher levels was wrong (being fixed)", impl = "Sim.MeleeTable",
            verify = "glancing damage against level 63" } },
    ["table.glancePlayers"] = { family = "table",
        era = { v = false, tag = "confirmed", src = "Classic: players are never glanced", impl = "Sim.MeleeTable glances players (to change; PvE runs never set a player target)" },
        forever = { v = false, tag = "classic", src = "Classic value", impl = "as Era", verify = "glancing against players" } },
    ["table.critSuppressionBoss"] = { family = "table",
        era = { v = 4.8, tag = "confirmed", src = "Classic: 3 % from defense + 1.8 % aura suppression vs 63", impl = "Sim.MeleeTable" },
        forever = { v = 4.8, tag = "classic", src = "Classic value", impl = "Sim.MeleeTable", verify = "crit lost against level 63" } },
    ["table.parryBoss"] = { family = "table",
        era = { v = 14, tag = "confirmed", src = "Blizzard (Classic): 14 % parry for a mob 3 levels above", impl = "Sim.MeleeTable" },
        forever = { v = 14, tag = "classic", src = "Classic value", impl = "Sim.MeleeTable", verify = "boss parry chance" } },
    ["table.blockedCanCrit"] = { family = "table",
        era = { v = true, tag = "confirmed", src = "Classic two-roll system: a blocked special can crit", impl = "Sim.YellowRoll does not (to change)" },
        forever = { v = true, tag = "classic", src = "Classic value", impl = "as Era", verify = "crit-blocks" } },
    ["table.hsQueuedOffHand"] = { family = "table",
        -- Heroic Strike queued removes the off hand's dual-wield miss penalty.
        era = { v = true, tag = "confirmed", src = "Classic attack table", impl = "plan.tables.ohQueued" },
        forever = { v = false, tag = "guide", src = "two guides: no longer in the beta", impl = "plan.tables.ohQueued (still on: to change)",
            verify = "off-hand miss while Heroic Strike is queued" } },
    ["table.armorConstant60"] = { family = "table",
        era = { v = 5500, tag = "confirmed", src = "Classic armor: armor / (armor + 400 + 85 x level)", impl = "Sim.ArmorReduction" },
        forever = { v = 5500, tag = "confirmed",
            src = "the client (1.60.1.70938): GetArmorEffectiveness(5500, 60) = 0.5, (5500, 63) = 0.4887: armor / (armor + 400 + 85 x level), at most 75 %",
            impl = "Sim.ArmorReduction" } },
    ["table.meleeCritMul"] = { family = "table",
        era = { v = 2, tag = "confirmed", src = "Classic: melee and ranged crits deal 200 %" },
        forever = { v = 2, tag = "classic", src = "not documented for Forever", verify = "melee crit damage" } },

    -- Spells -----------------------------------------------------------------------------------
    ["spell.hitCapBoss"] = { family = "spell",
        era = { v = 16, tag = "confirmed", src = "Classic: 83 % to hit level 63, at most 99 %", impl = "Sim.SpellHitChance (Rules.Get: at most 83 + this)" },
        forever = { v = 16, lo = 16, hi = 17, tag = "guide", src = "guides quote 17 %; the 1 % that always misses is unconfirmed",
            impl = "Sim.SpellHitChance (Rules.Get: at most 83 + this)",
            verify = "spell hit needed against level 63" } },
    ["spell.levelResist"] = { family = "spell",
        -- Resistance per level the target has above you (average resist 0.75 x R / (5 x level)).
        era = { v = 8, tag = "confirmed", src = "Classic resistance reference (some sources 5 per level)", impl = "Sim.AverageResist" },
        forever = { v = 8, tag = "classic", src = "Classic value", impl = "Sim.AverageResist", verify = "level-based resistance of bosses" } },
    ["spell.binaryResist"] = { family = "spell",
        -- Binary spells and DoTs: the land chance falls by the average resist (no partial resists).
        era = { v = true, tag = "confirmed", src = "Classic resistance reference", impl = "Sim.SpellHit's binary path ignores it (to change)" },
        forever = { v = true, tag = "classic", src = "Classic value", impl = "as Era", verify = "binary spell resists" } },
    ["spell.partialBands"] = { family = "spell",
        era = { v = 25, tag = "confirmed", src = "Classic: partial resists in 25 % steps", impl = "Sim.SpellHit" },
        forever = { v = 25, tag = "classic", src = "Classic value", impl = "Sim.SpellHit", verify = "partial resist steps (25 % or 10 %)" } },
    ["spell.rankPenalty"] = { family = "spell",
        -- Low ranks and spells learned below level 20 lose spell power coefficient.
        era = { v = true, tag = "confirmed", src = "Classic: the low-level and low-rank coefficient penalty",
            impl = "not applied (the spell coefficients carry no rank penalty here: to change)" },
        forever = { v = false, tag = "confirmed",
            src = "the client's tooltips (1.60.1.70938): rank 1 Frostbolt 0.39-0.42, Fireball 0.42-0.47, Shadow Bolt, Lightning Bolt and Smite likewise, the full cast-time coefficient (+-0.03 from tooltip rounding)",
            impl = "the spell coefficients (no penalty)" } },
    ["spell.downrankPenalty"] = { family = "spell",
        -- A rank well below your level losing spell power: none (as the code computes), or the later
        -- rule: the coefficient x (the rank's max level + 5) / your level, at most 1. Its other end is
        -- played on a copy of the setup with the spells' coefficients scaled (Sim.Execute's range pass).
        forever = { v = "none", lo = "none", hi = "tbc", tag = "guess",
            src = "the client (1.60.1.70938), one priest at levels 18-21 with the same gear: a rank 1 damage spell (max level 6) kept its whole bonus (no penalty for damage seen); rank 1 Lesser Heal's bonus fell about 15 % from 18 to 21, near k / level with k about 15 (not the later rule's (6 + 5) / level); rank 2 unchanged",
            impl = "the spell coefficients (none); the other end scales them per rank",
            verify = "a low rank's damage with known spell power at several levels (level-based downranking)" } },
    ["spell.critMul"] = { family = "spell",
        era = { v = 1.5, tag = "confirmed", src = "Classic: spell crits deal 150 %" },
        forever = { v = 1.5, tag = "classic", src = "not documented for Forever", verify = "spell crit damage" } },
    ["spell.fiveSecondRule"] = { family = "spell",
        era = { v = 5, tag = "confirmed", src = "Classic: no Spirit regen for 5 s after spending mana" },
        forever = { v = 5, tag = "classic", src = "not documented for Forever", verify = "five-second rule" } },
    ["spell.warlockSpirit"] = { family = "spell",
        -- Mana per tick per point of Spirit (warlock: 8 + Spirit / 4).
        era = { v = 0.25, tag = "confirmed", src = "Classic attribute reference", impl = "classStats.WARLOCK.spiRegen is 0.2 (to change)" },
        forever = { v = 0.25, tag = "classic", src = "Classic value; Life Tap scales with Spirit (guide)", verify = "warlock Spirit regen" } },

    -- Periodic damage and poisons --------------------------------------------------------------
    ["dot.canCrit"] = { family = "dotcrit",
        era = { v = false, tag = "confirmed", src = "Classic: DoT ticks never crit" },
        forever = { v = true, tag = "confirmed", src = "Blizzard development notes: DoTs, HoTs and poisons can crit", impl = "not applied (DoT ticks never crit here)" } },
    ["dot.critMul"] = { family = "dotcrit",
        forever = { v = 1.5, lo = 1.5, hi = 2, tag = "guess", src = "not stated; the spell crit multiplier (Pandemic doubles it, guide)", impl = "not applied (DoT ticks never crit here)",
            verify = "crit damage of a DoT tick" } },
    ["dot.snapshot"] = { family = "dotcrit",
        era = { v = true, tag = "confirmed", src = "Classic: a DoT keeps the spell power it was cast with" },
        forever = { v = false, tag = "guide", src = "guide: DoTs update with buffs", impl = "not applied (DoTs keep their cast's spell power)", verify = "DoT ticks follow spell power changes" } },
    ["poison.canCrit"] = { family = "poison",
        era = { v = true, tag = "guess", src = "Instant Poison as a spell hit (the code); not sourced", impl = "Sim.SpellHit (Instant Poison)",
            verify = "can Instant Poison crit on Era" } },
    ["poison.dotCanCrit"] = { family = "dotcrit",
        era = { v = false, tag = "confirmed", src = "Classic: Deadly Poison ticks never crit" },
        forever = { v = true, tag = "guide", src = "rogue and warlock guides; the Blizzard notes that make DoTs crit name no poison",
            impl = "not applied (Deadly Poison ticks never crit here)", verify = "a Deadly Poison tick that crits" } },
    ["poison.deadlyAP"] = { family = "poison",
        -- Attack power per Deadly Poison tick at full stacks. Blizzard gives 0.009; the unit is not
        -- stated: per tick of the stack (best), spread over the 4 ticks (lo), per tick per stack x 5 (hi).
        era = { v = 0, tag = "confirmed", src = "Classic: poisons do not scale with attack power" },
        forever = { v = 0.009, lo = 0.00225, hi = 0.045, tag = "guide", src = "Blizzard final tuning: Deadly Poison AP coefficient 0.009 (unit not stated)", impl = "not applied",
            verify = "Deadly Poison's tick with known attack power (unit of the 0.009)" } },
    ["poison.instantAP"] = { family = "poison",
        era = { v = 0, tag = "confirmed", src = "Classic: poisons do not scale with attack power" },
        forever = { v = 0.01, lo = 0.01, hi = 0.01, tag = "guide", src = "Blizzard final tuning: Instant Poison AP coefficient 0.01 (per hit, unit not stated)", impl = "not applied",
            verify = "Instant Poison's damage with known attack power" } },

    -- Class rules ------------------------------------------------------------------------------
    ["judgement.consumesSeal"] = { family = "other",
        era = { v = true, tag = "confirmed", src = "Classic: Judgement uses up the seal", impl = "SimClassesHybrids.lua p.judge.consumes" },
        forever = { v = false, tag = "confirmed", src = "Blizzard panel recap: seals are not consumed by Judgement", impl = "SimClassesHybrids.lua p.judge.consumes" } },
    ["finisher.apScaling"] = { family = "other",
        -- Eviscerate, Rupture and Rip scale with attack power.
        era = { v = false, tag = "confirmed", src = "1.12: no attack power term (added later)", impl = "classHand eviscerateAP / ruptureAP / ripAP (to change)" },
        forever = { v = true, tag = "guess", src = "not stated for Forever (the data tables' values are used)", impl = "classHand",
            verify = "finisher damage with known attack power" } },
    ["rogue.lethality"] = { family = "other",
        -- Crit damage bonus per rank (%). Two readings of the client's data disagree.
        forever = { v = { 10, 20 }, lo = { 6, 12 }, hi = { 10, 20 }, tag = "guide",
            src = "the client's per-rank trait values (effect points by curve) give 10 / 20, as the guides; the talent table read gives 6 / 12",
            impl = "the rogue model (Rules.Use)", verify = "Lethality's crit damage per rank (10 / 20 or 6 / 12)" } },
    ["rogue.dualWieldSpec"] = { family = "other",
        era = { v = { 10, 20, 30, 40, 50 }, tag = "confirmed", src = "the client's own talent data", impl = "talent data" } },
    ["modifiers.samePercentAdd"] = { family = "other",
        -- Same-kind percent modifiers add (Improved Eviscerate + Aggression: x1.21, not x1.219).
        era = { v = true, tag = "confirmed", src = "Classic spell modifiers", impl = "SimClassesPhysical.lua multiplies (to change)" },
        forever = { v = true, tag = "classic", src = "Classic value", verify = "Improved Eviscerate with Aggression" } },
    ["proc.physicalUsesArmor"] = { family = "other",
        era = { v = true, tag = "confirmed", src = "physical damage procs are reduced by armor", impl = "Sim.lua item procs fall to Fire (to change)" },
        forever = { v = true, tag = "confirmed", src = "physical damage procs are reduced by armor", impl = "as Era" } },
    ["haste.rescaleSwing"] = { family = "other",
        era = { v = true, tag = "confirmed", src = "an attack speed change rescales the swing in progress", impl = "NextSwing (to change)" },
        forever = { v = true, tag = "classic", src = "Classic value", verify = "Flurry on the swing in progress" } },
    ["weaponType.critSpec"] = { family = "other",
        -- Axe / Polearm / Dagger / Fist crit applies only with that weapon type.
        era = { v = true, tag = "confirmed", src = "Classic talents", impl = "not applied: the sheet's crit stays on a swap (to change)" },
        forever = { v = true, tag = "guess", src = "Blizzard: Weaponmaster / Hack and Slash merge the specializations; values not published",
            verify = "Weaponmaster / Hack and Slash crit per weapon type" } },
    ["windfury.table"] = { family = "other",
        era = { v = "white", tag = "guess", src = "the code's choice; no source settles white or special", impl = "WindfuryFires",
            verify = "can Windfury Weapon attacks glance" } },
    ["windfury.icd"] = { family = "other",
        era = { v = 0, tag = "guess", src = "data tables", impl = "SimData hybrid.wfIcd", verify = "Windfury Weapon's internal cooldown" },
        forever = { v = 0, tag = "guess", src = "data tables; the client's text: a 20 % chance of 2 extra attacks (no cooldown named)",
            impl = "SimData hybrid.wfIcd", verify = "Windfury Weapon's internal cooldown" } },
    ["sealOfCommand.table"] = { family = "other",
        era = { v = "spell", tag = "guess", src = "patch 1.3.0 note: can be resisted, not dodged", impl = "CommandFires",
            verify = "Seal of Command's hit table" },
        forever = { v = "spell", tag = "guess", src = "as Era; Judgement is a ranged attack on Forever; the client's text: 70 % of normal weapon damage", impl = "CommandFires",
            verify = "Seal of Command's hit table" } },
}
Rules.ENTRIES = RULES

local pins = {}        -- name -> value (Pin), for the runs prepared while set

-- Talents whose value is uncertain: a talent entry of the data (SimData talents[class][key]) with
-- `verify` (true, or what to check) and `alt` (the value per rank read another way, the other end;
-- `values` the curve's, `name` the client's name) is a
-- ranged rule "talent.<CLASS>.<key>" (family "talent"): its best value per rank is the data's own
-- (Sim.TalentValue), the other end `alt`. A model's talents are read from setup.tv, so a run's end
-- is a copy of the setup with the talent's value moved (Sim.Execute's range pass), never a pin.
local TALENT_FAMILY = { family = "talent" }
-- A talent the engine reads from the Classic hand table although the data has a curve for it
-- (entry.handWins, or its key in the class's handWins list) is ranged too: the hand value
-- against the curve's (entry.curve, else entry.values). A rank the data marks confirmed
-- (listed in entry.confirmed.ranks) has no range.
local function HandWins(c, class, key, t)
    if t.handWins then return true end
    local list = c and c.handWins and c.handWins[class]
    if type(list) == "table" then
        if list[key] then return true end
        for _, k in ipairs(list) do if k == key then return true end end
    end
    return false
end
-- Is `rank` one the data marks confirmed (entry.confirmed.ranks: the ranks the game confirmed)?
local function ConfirmedRank(t, rank)
    local list = type(t.confirmed) == "table" and t.confirmed.ranks
    if type(list) ~= "table" then return false end
    for _, r in ipairs(list) do if r == rank then return true end end
    return false
end
Rules.ConfirmedRank = ConfirmedRank
local function TalentEntry(name)
    local class, key = name:match("^talent%.(%u+)%.(.+)$")
    if not class then return nil end
    local c = Data()
    local t = c and c.talents and c.talents[class] and c.talents[class][key]
    if type(t) ~= "table" or not t.verify then return nil end
    -- The other end: the spell rows' values (alt), or for a hand-table talent the curve's.
    local other = type(t.alt) == "table" and t.alt or nil
    if HandWins(c, class, key, t) then
        local curve = type(t.curve) == "table" and t.curve or (type(t.values) == "table" and t.values) or nil
        if curve then other = curve end
    end
    if not other then return nil end
    return t, class, key, other
end
local function TalentSide(name)
    local t, class, key, other = TalentEntry(name)
    if not t then return nil end
    local v, hi = {}, {}
    for r = 1, #other do
        v[r] = Sim.TalentValue(class, key, t, r)
        hi[r] = ConfirmedRank(t, r) and v[r] or other[r]   -- a confirmed rank: no range
    end
    -- verify: true (the generated data) or the text of what to check.
    -- Named by the talent's own name, never only by its numbers.
    local tname = tostring(t.name or key)
    local what = type(t.verify) == "string" and (tname .. ": " .. t.verify:gsub("^%[VERIFY%]%s*", ""))
        or (tname .. " per rank (the trait curve's value or the spell row's)")
    return { v = v, lo = v, hi = hi, tag = "guide", verify = what,
        src = "the value the engine reads per rank; the other end: the spell rows' (alt) or, for a hand-table talent, the curve's" },
        TALENT_FAMILY
end
Rules.TalentEntry = TalentEntry

-- A value the setup took from the data tables where the game did not answer (setup.derived,
-- "baseMana:table": Sim.RecordDerived) is a guess "derived.<what>" (family "derived"); no range
-- until the data gives its other end. A hidden answer ("speedBuff:hidden": Might of Stormwind's aura)
-- has one: the sheet as read, or with the buff's haste the other way (EndPlan plays it).
local DERIVED_FAMILY = { family = "derived" }
local DERIVED = {
    baseMana = { v = "table", src = "the simulator's data table (the game did not answer)",
        verify = "your base mana as the simulator's table gives it (a spell's cost is a share of it)" },
    speedBuff = { v = "as read", lo = "as read", hi = "other", src = "the game hid your own aura",
        verify = "whether Might of Stormwind's 15 % haste is on you (the game hid it)" },
    weaponSkill = { v = "maximum", src = "your level x 5 (the game listed no skill line for your weapon)",
        verify = "your weapon skill at its maximum (its skill line was not listed)" },
    skillAtMax = { v = "maximum", src = "the item's weapon skill line at its maximum (your level x 5)",
        verify = "your skill with the item's weapon type at its maximum (yours is lower, not learned or not read)" },
}
local function DerivedSide(name)
    local what = name:match("^derived%.(.+)$")
    if not what then return nil end
    local d = DERIVED[what]
    if d then return { v = d.v, lo = d.lo, hi = d.hi, tag = "guess", src = d.src, verify = d.verify }, DERIVED_FAMILY end
    return { v = "table", tag = "guess", src = "the simulator's data table (the game did not answer)",
        verify = "a value the game did not give (" .. what .. ")" }, DERIVED_FAMILY
end

local function Side(name, client)
    local r = RULES[name]
    if not r then
        if type(name) == "string" and name:sub(1, 7) == "talent." then return TalentSide(name) end
        if type(name) == "string" and name:sub(1, 8) == "derived." then return DerivedSide(name) end
        return nil
    end
    if client == nil then client = ns.IS_FOREVER and "forever" or "era" end
    return r[client], r
end

-- The rule's value on this client (or `client`: "era" / "forever"), its tag and its side table.
-- nil when the rule does not exist on that client.
function Rules.Get(name, client)
    local s = Side(name, client)
    if not s then return nil end
    if client == nil and pins[name] ~= nil then return pins[name], s.tag, s end
    return s.v, s.tag, s
end

function Rules.Tag(name, client)
    local s = Side(name, client)
    return s and s.tag or nil
end

function Rules.Family(name)
    local r = RULES[name]
    if not r and TalentEntry(name) then return "talent" end
    if not r and type(name) == "string" and name:sub(1, 8) == "derived." then return "derived" end
    return r and r.family or nil
end

-- best, low, high: the ends of the rule's sourced range (low = high = best without one).
function Rules.Range(name, client)
    local s = Side(name, client)
    if not s then return nil end
    local lo, hi = s.lo, s.hi
    if lo == nil then lo = s.v end
    if hi == nil then hi = s.v end
    return s.v, lo, hi
end

-- Does the code apply the side's value? A side whose impl says "not applied" or "(to change)"
-- states a value the simulator does not compute with: a result that depends on it is marked
-- (Rules.Unconfirmed) whatever its tag, and pinning it changes nothing (no range runs).
local function Applied(s)
    local impl = s and s.impl
    if type(impl) ~= "string" then return true end
    return not (impl:find("not applied", 1, true) or impl:find("to change", 1, true))
end
Rules.Applied = function(name, client) return Applied((Side(name, client))) end

-- True when the rule has a range whose ends differ, the code applies it, and it is no other
-- rule's reading (`derived`: the hit cap follows the hit suppression).
function Rules.Ranged(name, client)
    local s = Side(name, client)
    if not s or s.derived or not Applied(s) then return false end
    local _, lo, hi = Rules.Range(name, client)
    if lo == nil then return false end
    if type(lo) == "table" and type(hi) == "table" then
        for i = 1, max(#lo, #hi) do if lo[i] ~= hi[i] then return true end end
        return false
    end
    return lo ~= hi
end

-- How wide the range is, relative to the value (0 without one; the largest rank's for a
-- per-rank list; 1 for a range that is not numeric). The range pass's narrowness rule.
function Rules.Width(name, client)
    local v, lo, hi = Rules.Range(name, client)
    if not Rules.Ranged(name, client) then return 0 end
    local function W(a, b, c)
        if type(a) ~= "number" or type(b) ~= "number" or type(c) ~= "number" then return 1 end
        local ref = max(abs(a), abs(b), abs(c))
        if ref == 0 then return 0 end
        return abs(c - b) / ref
    end
    if type(v) == "table" then
        local w = 0
        for i = 1, #v do w = max(w, W(v[i], lo[i], hi[i])) end
        return w
    end
    return W(v, lo, hi)
end

-- A model's rule for this run: the value, recorded on the model's plan `p` (p.rules: names in
-- order, once each). Call it from Prepare, never per swing.
function Rules.Use(p, name)
    local v = Rules.Get(name)
    if p then
        local used = p.rules
        if not used then used = {} p.rules = used end
        if not used[name] then used[name] = true used[#used + 1] = name end
    end
    return v
end

-- Does this computation depend on a rule that is not confirmed on this client?
-- `what`: a list of rule names, a plan (Sim.Prepare's or a model's: its .rules, its
-- .model.rules), a set { name = true }, or a list of those. Returns true / false, the names, and the
-- families { family = true } of the unconfirmed rules.
local function Names(what, out)
    if type(what) ~= "table" then return out end
    if what.rules then Names(what.rules, out) end
    if what.model and type(what.model) == "table" then Names(what.model, out) end
    for i = 1, #what do
        local x = what[i]
        if type(x) == "string" then out[#out + 1] = x elseif type(x) == "table" then Names(x, out) end
    end
    if #what == 0 and not what.rules and not what.model then
        for k, v in pairs(what) do if v == true and type(k) == "string" then out[#out + 1] = k end end
    end
    return out
end
function Rules.Unconfirmed(what, client)
    local names, fams, seen = {}, {}, {}
    for _, name in ipairs(Names(what, {})) do
        local s, r = Side(name, client)
        if s and (s.tag ~= "confirmed" or not Applied(s)) and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
            fams[r.family or "other"] = true
        end
    end
    return names[1] ~= nil, names, fams
end

-- The unconfirmed rules among `what` whose range has two different ends.
function Rules.RangedOf(what, client)
    local out = {}
    local _, names = Rules.Unconfirmed(what, client)
    for _, name in ipairs(names) do if Rules.Ranged(name, client) then out[#out + 1] = name end end
    return out
end

-- Sets a rule's value for the runs prepared after it (this client); returns the undo. A run's
-- own ends never use this across a pause: Sim.Prepare(setup, variant, pins) pins them for the
-- plan it builds and undoes before it returns (nothing in it yields).
function Rules.Pin(name, value)
    local old = pins[name]
    pins[name] = value
    return function() pins[name] = old end
end

-- Pins several rules ({ [name] = value }); returns the undo.
function Rules.PinAll(set)
    local old = {}
    for name, value in pairs(set) do
        old[name] = { pins[name] }
        pins[name] = value
    end
    return function() for name, o in pairs(old) do pins[name] = o[1] end end
end

-- Sign of x: -1, 0, 1.
local function Sign(x) return x > 0 and 1 or (x < 0 and -1 or 0) end
-- The order of a list of numbers (indexes by value, largest first) as a string.
local function Order(list)
    local idx = {}
    for i = 1, #list do idx[i] = i end
    table.sort(idx, function(a, b) if list[a] ~= list[b] then return list[a] > list[b] end return a < b end)
    return table.concat(idx, ",")
end

-- Evaluates fn() with the rule pinned at the low and at the high end of its range (the rest of
-- the rules at their best values). fn returns a number (a gain) or a list of numbers (a ranking).
-- Returns { low = ..., high = ..., lo = <rule value>, hi = <rule value>, flips = true when the
-- sign (a number) or the order (a list) differs between the two ends }.
function Rules.AtEnds(name, fn)
    local _, lo, hi = Rules.Range(name)
    local undo = Rules.Pin(name, lo)
    local okL, low = pcall(fn)
    undo()
    undo = Rules.Pin(name, hi)
    local okH, high = pcall(fn)
    undo()
    if not okL then error(low, 0) end
    if not okH then error(high, 0) end
    local flips
    if type(low) == "table" then flips = Order(low) ~= Order(high)
    else flips = Sign(low) ~= Sign(high) end
    return { low = low, high = high, lo = lo, hi = hi, flips = flips }
end
Rules.Sign, Rules.Order = Sign, Order

-- The hit and crit an item's stat keys give the model (Sim.ITEM_KEYS short keys: hit, shit, crit,
-- scrit). Era: separate. Forever: one hit stat, so an item's "hit" is also spell hit; crit stays
-- apart on both clients (stats.unifiedCrit); an item that lists both hit keys counts once.
-- rating: the stats are an item's, whose hit is rating (stats.hitRatingPerPct). Applied through
-- Sim.AddStats (items, weight steps) and Sim.EstimateDelta (the stat weights' estimate).
-- Returns meleeHit, spellHit, meleeCrit, spellCrit.
function Rules.HitCrit(stats, client, rating)
    local hit, shit = stats.hit or 0, stats.shit or 0
    local crit, scrit = stats.crit or 0, stats.scrit or 0
    -- rating: the stats are an item's: its hit and crit are ratings (Forever: hitRatingPerPct and
    -- critRatingPerPct to 1 %); raw rating keys (hitRating, critRating, spellHitRating,
    -- spellCritRating) count with them. One conversion, here.
    -- The short keys are percents (Era's item keys, a tooltip's or a generated row's "+1% hit");
    -- only the raw rating keys (Forever's GetItemStats) are ratings.
    if rating then
        local per = Rules.Get("stats.hitRatingPerPct", client) or 1
        local cper = Rules.Get("stats.critRatingPerPct", client) or 1
        local sper = Rules.Get("stats.spellCritRatingPerPct", client) or cper
        hit = hit + (stats.hitRating or 0) / per
        shit = shit + (stats.spellHitRating or 0) / per
        crit = crit + (stats.critRating or 0) / cper
        scrit = scrit + (stats.spellCritRating or 0) / sper
    end
    if Rules.Get("stats.unifiedHit", client) then
        local h = max(hit, shit)
        hit, shit = h, h
    end
    if Rules.Get("stats.unifiedCrit", client) then
        local c = max(crit, scrit)
        crit, scrit = c, c
    end
    return hit, shit, crit, scrit
end

-- A rating counted at a guessed scale: "crit" when an item's spell crit goes through the spell
-- crit conversion while that conversion is a range (stats.spellCritRatingPerPct), else nil. Kept
-- on the item's stats as `ratingGuess`, the field the item readers mark a gain by.
-- Asked once per listed item, so the conversion's answer is kept per client (made at load, filled in
-- place) and asked again only when its side table or that side's ends change.
local SCRIT_RULE = "stats.spellCritRatingPerPct"
local scritKept = { forever = { false, false, false, false, false, false }, era = { false, false, false, false, false, false } }
function Rules.RatingGuess(stats, client)
    if type(stats) ~= "table" then return nil end
    -- Only a raw spell crit rating goes through the conversion; a short "scrit" is already a percent.
    local b = stats.spellCritRating
    if not (type(b) == "number" and b ~= 0) then return nil end
    if client == nil then client = ns.IS_FOREVER and "forever" or "era" end
    local r = RULES[SCRIT_RULE]
    local s = r and r[client]
    if not s then return nil end
    local k = scritKept[client]
    if not k then return Rules.Ranged(SCRIT_RULE, client) and "crit" or nil end
    if k[1] ~= s or k[2] ~= s.v or k[3] ~= s.lo or k[4] ~= s.hi or k[5] ~= s.impl then
        k[1], k[2], k[3], k[4], k[5], k[6] = s, s.v, s.lo, s.hi, s.impl, Rules.Ranged(SCRIT_RULE, client)
    end
    return k[6] and "crit" or nil
end

-- Rage from white hits for one run (read once in a model's Prepare; recorded on `p`).
-- Returns a table: perDamage (rage per point of damage; 0 when rage follows the weapon's
-- speed), critMul, and per hand the rage of one landed swing ([hand], 0 with the damage
-- formula). bear: the form's swings (one factor).
function Rules.WhiteRage(setup, p, bear)
    local out = { mh = 0, oh = 0, perDamage = 0, critMul = Rules.Use(p, "rage.white.critMul") or 1 }
    Rules.Use(p, "rage.white.avoided")
    Rules.Use(p, "rage.white.glancing")
    Rules.Use(p, "rage.white.extraAttack")
    if Rules.Use(p, "rage.white.model") == "speed" then
        local mh, oh = setup.mh, setup.oh
        if bear then
            out.mh = (Rules.Use(p, "rage.white.kBear") or 0) * (mh and mh.speed or 0)
        else
            local k = (setup.twoHand or (mh and mh.kind == "2h")) and Rules.Use(p, "rage.white.k2h") or Rules.Use(p, "rage.white.kMH")
            out.mh = (k or 0) * (mh and mh.speed or 0)
            if oh then out.oh = (Rules.Use(p, "rage.white.kOH") or 0) * (oh.speed or 0) end
        end
    else
        out.perDamage = (Rules.Use(p, "rage.white.perDamage") or 7.5) / Sim.RageConversion(setup.level)
    end
    return out
end

-- Melee attack table for an attacker (skill) against a target (level).
-- Returns a table of percents: miss, dodge, parry, glance, block, critLoss,
-- glanceLow, glanceHigh. kind = "white" or "yellow"; dw = dual wielding (white);
-- player = the target is a player (its own crit rule; the dummy is a mob).
function Sim.MeleeTable(level, skill, targetLevel, hit, kind, dw, front, player)
    local def = targetLevel * 5
    local diff = def - skill
    local miss
    if diff > 10 then
        miss = 5 + diff * 0.2
        -- The first 1 % of hit is lost against these targets (Rules: table.hitSuppression).
        hit = max(0, (hit or 0) - (Rules.Get("table.hitSuppression") or 1))
    else
        miss = 5 + diff * 0.1
    end
    -- Dual wield: a flat 19 % more miss on white swings (the older 0.8 x + 20 % was replaced) [VERIFY].
    if kind == "white" and dw then miss = miss + 19 end
    miss = max(0, miss - (hit or 0))
    local dodge = max(0, 5 + diff * 0.1)
    -- Parry (from the front only): 5 % + 0.1 % per point; creatures 3+ levels
    -- above you parry about 14 % (measured, skill makes no clear difference) [VERIFY].
    local parry = 0
    if front then
        parry = (targetLevel - level >= 3 and not player) and 14 or max(0, 5 + diff * 0.1)
    end
    local block = front and max(0, min(5, 5 + diff * 0.1)) or 0
    local glance, low, high = 0, 1, 1
    if kind == "white" and targetLevel >= level then
        glance = max(0, 10 + (def - min(skill, level * 5)) * 2)
        low = max(0.01, min(0.91, 1.3 - 0.05 * diff))
        high = max(0.2, min(0.99, 1.2 - 0.03 * diff))
        if low > high then low = high end
    end
    -- Crit lost to a higher defense. Mobs: 0.2 % per point of defense above
    -- your skill, the skill counted up to level x 5 (skill above that never
    -- lowers it), plus 1.8 % from auras against targets 3+ levels above
    -- (4.8 % against a level 63 boss at 300 or 305 skill) [VERIFY].
    -- Players: 0.04 % per point of the gap.
    local critLoss
    if player then
        critLoss = max(0, diff) * 0.04
    else
        critLoss = max(0, def - min(skill, level * 5)) * 0.2 + (targetLevel - level >= 3 and 1.8 or 0)
    end
    return { miss = miss, dodge = dodge, parry = parry, glance = glance, block = block, critLoss = critLoss,
        glanceLow = low, glanceHigh = high }
end

-- Spell hit chance (%) by level difference (Classic): 96 / 95 / 94 for 0-2
-- levels above you, 83 for 3, 11 less per level after that; at most 99.
function Sim.SpellHitChance(level, targetLevel, hit)
    local d = targetLevel - level
    local base
    if d < 0 then base = 96 - d             -- lower targets: 97, 98, 99
    elseif d <= 2 then base = 96 - d
    else base = 83 - (d - 3) * 11 end
    -- At most 83 % + the hit cap against a boss: 99 (Rules: spell.hitCapBoss).
    return max(1, min(83 + (Rules.Get("spell.hitCapBoss") or 16), base + (hit or 0)))
end

-- Average share of a spell's damage resisted (Classic): 0.75 * R / (5 * caster level),
-- R = the target's resistance plus 8 per level it has above you, at most 75 %.
function Sim.AverageResist(level, targetLevel, resistance)
    local r = (resistance or 0) + max(0, targetLevel - level) * 8
    if r <= 0 then return 0 end
    return min(0.75, 0.75 * r / (5 * level))
end

-- Normalized weapon speeds for instant attacks (Classic): two-hand 3.3, one-hand 2.4, dagger 1.7.
Sim.NORMAL_SPEED = { ["2h"] = 3.3, ["1h"] = 2.4, dagger = 1.7, ranged = 2.8 }

-- Item subclass (weapon) -> kind and name. classID 2.
Sim.WEAPON_KIND = {
    [0] = { "1h", "axe" }, [1] = { "2h", "axe" }, [4] = { "1h", "mace" }, [5] = { "2h", "mace" },
    [6] = { "2h", "polearm" }, [7] = { "1h", "sword" }, [8] = { "2h", "sword" }, [10] = { "2h", "staff" },
    [13] = { "1h", "fist" }, [15] = { "dagger", "dagger" }, [2] = { "ranged", "bow" }, [3] = { "ranged", "gun" },
    [18] = { "ranged", "crossbow" }, [16] = { "ranged", "thrown" }, [19] = { "ranged", "wand" },
}

---------------------------------------------------------------------------
-- Models
---------------------------------------------------------------------------
local models = {}

-- model = {
--   class = "WARRIOR", version = n, specs = { key = label }, damageOnly = { key = true },
--   Spec(setup) -> key, ambiguous,        -- spec from talents (and weapons)
--   Variants(setup) -> { { key, label }, ... },   -- 1-3 priority lists
--   Prepare(setup, variant) -> plan,      -- per run: everything that does not change in a fight
--   Start(f),                             -- per fight: resources, timers
--   Act(f),                               -- after every event: use what the priority says
--   OnWeaponHit(f, hand, outcome, damage, yellow) (optional), Finish(f) (optional),
--   weightStats = { "ap", "crit", ... } or fn(setup) -> list,  -- stats for the weights (Sim.WEIGHT_STEP)
--   -- Optional hooks (the only ones the engine calls):
--   ReadGame(setup, read) -> true | false, why  -- class-only game reads (CurrentSetup; read = Sim.Reader)
--   StatMods(setup, key) -> multiplier          -- talents that scale a stat (AddStat)
--   OnStat(setup, key, amount)                  -- class-only conversions after the engine's (AddStat);
--                                               -- never Intellect / Spirit: the engine converts them once
--   OnItem(new, old, itemId, slot) -> true | false, why  -- adjust an item swap (WithItem)
--   BuffScale(setup, buffId) -> multiplier      -- a buff your talents enlarge (SubtractBuffs)
--   ProbeLine(call, setup) -> line | { lines }  -- /talod probe lines for the class
--   needsWeapon = true | fn(setup) -> bool      -- the rotation swings a main-hand weapon (setup.spec is
--                                               -- set when called): no readable one refuses ("nomh")
--   setup.extStacks = { shadowWeaving = n, improvedScorch = n }: a debuff the model stacks itself
--     kept at n stacks all fight by another player (buff switches, SimBuffs)
--   Prepare's plan.procs = { { key, hand, chance | ppm, icd, noExtra, fire }, ... }  -- own on-hit procs
-- }
function Sim.RegisterModel(model)
    models[model.class] = model
    return model
end

-- Does the model list rotation `key` for this setup (its spec, off hand, talents)? A saved pin
-- ("Played as", D-2022) that it does not (the talents or off hand changed) is not used: the best
-- rotation is picked instead. A run's own forced variant is not checked (tests force unlisted ones).
function Sim.HasVariant(setup, key)
    if key == nil or type(setup) ~= "table" or type(setup.model) ~= "table"
        or type(setup.model.Variants) ~= "function" then return false end
    local ok, list = pcall(setup.model.Variants, setup)
    if not ok or type(list) ~= "table" then return false end
    for _, v in ipairs(list) do if v[1] == key then return true end end
    return false
end

-- The model for a class (and spec), or nil: no model shows "?".
function Sim.ModelFor(class, spec)
    local m = class and models[class]
    if not m then return nil end
    if spec and m.specs and not m.specs[spec] then return nil end
    return m
end

function Sim.Models() return models end

-- A setup whose model swings a main-hand weapon (model.needsWeapon) with none
-- it can read (unarmed, a fishing pole, the game gave no damage) is refused
-- with "nomh": shown as ? + Sim.WHY.nomh, never a fight on a missing weapon.
Sim.WHY = { nomh = "no main-hand weapon" }
function Sim.MissingWeapon(setup)
    if type(setup) ~= "table" or setup.mh then return false end
    local need = setup.model and setup.model.needsWeapon
    if type(need) == "function" then
        local ok, v = pcall(need, setup)
        need = ok and v
    end
    return need and true or false
end

-- Extras: modifiers every class can have, outside the class models (SimSets.lua:
-- set bonuses, racials, enchant notes, rune / gem probes). Same hook style as
-- a model; each one optional:
--   ReadGame(setup, read) -> true | false, why    (CurrentSetup, after the model's)
--   Build(setup)                                  (end of BuildSetup: game and hand-built setups)
--   OnItem(new, old, itemId, slot) -> true | false, why   (WithItem, before the model's)
--   Prepare(setup, plan)                          (per run: plan.procs, plan.keyMul, plan.starts)
--   ProbeLine(call, setup) -> line | { lines }    (/talod probe)
-- In a fight: plan.keyMul = { [record key] = multiplier } scales what Record
-- books under that key (ability damage bonuses); plan.starts = { { fn = f(f, entry) }, ... }
-- run after the model's Start (cooldown timers). Setups may carry `statMul`
-- (stat key -> multiplier on what AddStat adds, e.g. a racial +5 % Intellect;
-- `mana` scales the mana from Intellect), `notes` (lines the result shows) and,
-- after WithItem, `gainNotes` / `gainFlags` (what the swap changed).
local extras = {}
function Sim.RegisterExtra(x)
    extras[#extras + 1] = x
    return x
end
function Sim.Extras() return extras end

-- The buff preset a setup runs with, as the results show it ("None (your own
-- gear)" without SimBuffs or switches).
function Sim.PresetLabel(setup)
    local m = setup and setup.mods
    if m and m.label then return m.label end
    return "None (your own gear)"
end

-- A model's version as stored with each result (engine + model).
local function ModelVersion(model) return Sim.ENGINE * 1000 + (model and model.version or 0) end
Sim.ModelVersion = ModelVersion

---------------------------------------------------------------------------
-- Reading the game (through ns.Secret)
---------------------------------------------------------------------------
-- Up to n returns of fn(...); `secret` is set when any of them was secret.
local function Read(state, n, fn, ...)
    if type(fn) ~= "function" then return end
    local r = { pcall(fn, ...) }
    if not r[1] then return end
    local out = {}
    for i = 1, n do
        local v = r[i + 1]
        if S.IsSecret(v) then state.secret = true out[i] = nil else out[i] = v end
    end
    return unpack(out, 1, n)
end

-- Like Read, with a first return: false when the getter is missing or
-- failed (unreadable: never taken as 0), true when it answered.
local function ReadOk(state, n, fn, ...)
    if type(fn) ~= "function" then return false end
    local r = { pcall(fn, ...) }
    if not r[1] then return false end
    local out = {}
    for i = 1, n do
        local v = r[i + 1]
        if S.IsSecret(v) then state.secret = true out[i] = nil else out[i] = v end
    end
    return true, unpack(out, 1, n)
end

-- A reader for model.ReadGame: read(n, fn, ...) -> up to n returns; a secret
-- return comes back nil and marks `state.secret`.
function Sim.Reader(state)
    return function(n, fn, ...) return Read(state, n, fn, ...) end
end

local function ItemIdOf(link)
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%-?%d+)"))
end
Sim.ItemIdOf = ItemIdOf

local function EnchantOf(link)
    if type(link) ~= "string" then return nil end
    local e = tonumber(link:match("item:%-?%d+:(%-?%d*)") or "")
    return e and e > 0 and e or nil
end

-- The random bonus a link carries ("... of the Bear": the suffix id, the link's 7th field after
-- the item id), or nil when it carries none. An item with a random bonus gets its stats from it.
local function LinkSuffix(link)
    if type(link) ~= "string" then return nil end
    local s = tonumber(link:match("item:%-?%d+:[^:|]*:[^:|]*:[^:|]*:[^:|]*:[^:|]*:(%-?%d+)") or "")
    if s and s ~= 0 then return s end
    return nil
end
Sim.LinkSuffix = LinkSuffix

-- (kind, name, equipLoc) of an item: "1h" / "2h" / "dagger" / "ranged",
-- "sword" ..., or nil when it is no weapon. Game (GetItemInfoInstant).
function Sim.WeaponKind(item)
    local fn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if type(fn) ~= "function" or not item then return nil end
    local ok, _, _, _, equipLoc, _, classID, subclassID = pcall(fn, item)
    if not ok then return nil end
    classID, subclassID, equipLoc = S.Value(classID), S.Value(subclassID), S.Value(equipLoc)
    if classID ~= 2 then
        if equipLoc == "INVTYPE_SHIELD" then return "shield", "shield", equipLoc end
        return nil, nil, equipLoc
    end
    -- A fishing pole (subclass 20) is held like a weapon but no model swings it.
    if subclassID == 20 then return "fishing", "fishing", equipLoc, subclassID end
    local k = Sim.WEAPON_KIND[subclassID]
    if not k then return "1h", "other", equipLoc, subclassID end
    return k[1], k[2], equipLoc, subclassID
end

-- Weapon subclass -> the skill line it trains (English client names, as the
-- Skills page reads them). A line that carries its skill line id is matched by
-- the id (SKILL_LINE_IDS) in any language; a line found by neither is not read.
Sim.SKILL_BY_SUBCLASS = {
    [0] = "Axes", [1] = "Two-Handed Axes", [2] = "Bows", [3] = "Guns", [4] = "Maces", [5] = "Two-Handed Maces",
    [6] = "Polearms", [7] = "Swords", [8] = "Two-Handed Swords", [10] = "Staves", [13] = "Fist Weapons",
    [15] = "Daggers", [16] = "Thrown", [18] = "Crossbows", [19] = "Wands",
}
local SKILL_NAMES, SKILL_LOWER = {}, {}
for _, name in pairs(Sim.SKILL_BY_SUBCLASS) do SKILL_NAMES[name], SKILL_LOWER[name:lower()] = true, name end
-- The same lines by skill line id (the client's SkillLine ids, the same in every language): a line
-- that carries its id is matched by it, never by its (localised) name.
Sim.SKILL_LINE_IDS = {
    [44] = "Axes", [172] = "Two-Handed Axes", [45] = "Bows", [46] = "Guns", [54] = "Maces", [160] = "Two-Handed Maces",
    [229] = "Polearms", [43] = "Swords", [55] = "Two-Handed Swords", [136] = "Staves", [473] = "Fist Weapons",
    [173] = "Daggers", [176] = "Thrown", [226] = "Crossbows", [228] = "Wands",
}

-- Item stats from the game (GetItemStats), as Sim's short keys. nil while
-- the item is not in the client's cache (asked for once, never in bulk).
local ITEM_KEYS = {
    ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STAMINA_SHORT = "sta",
    ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi", ITEM_MOD_ATTACK_POWER_SHORT = "ap",
    ITEM_MOD_RANGED_ATTACK_POWER_SHORT = "rap", ITEM_MOD_MELEE_ATTACK_POWER_SHORT = "ap",
    ITEM_MOD_CRIT_RATING_SHORT = "crit", ITEM_MOD_CRIT_MELEE_RATING_SHORT = "crit",
    ITEM_MOD_HIT_RATING_SHORT = "hit", ITEM_MOD_HIT_MELEE_RATING_SHORT = "hit",
    ITEM_MOD_SPELL_POWER_SHORT = "sp", ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = "sp",
    ITEM_MOD_CRIT_SPELL_RATING_SHORT = "scrit", ITEM_MOD_SPELL_CRIT_RATING_SHORT = "scrit",
    ITEM_MOD_HIT_SPELL_RATING_SHORT = "shit", ITEM_MOD_SPELL_HIT_RATING_SHORT = "shit",
    ITEM_MOD_DAMAGE_PER_SECOND_SHORT = "dps", RESISTANCE0_NAME = "armor", ITEM_MOD_MANA_REGENERATION_SHORT = "mp5",
}
Sim.ITEM_KEYS = ITEM_KEYS
local SHORT_KEYS = { str = 1, agi = 1, sta = 1, int = 1, spi = 1, ap = 1, rap = 1, crit = 1, hit = 1, sp = 1,
    scrit = 1, shit = 1, dps = 1, armor = 1, mp5 = 1, min = 1, max = 1, speed = 1 }

do -- item reading: its locals stay inside this block (a Lua 5.1 chunk holds at most 200)
-- The line the game's tooltip shows on an item whose stats come with a random bonus, before it
-- has one (the plain item: "<Random enchantment>").
local RANDOM_LINE = type(ITEM_RANDOM_ENCHANT) == "string" and ITEM_RANDOM_ENCHANT or "<Random enchantment>"

-- The item's tooltip lines ({ leftText, rightText } each): the game's C_TooltipInfo where
-- it has one (Forever), else the hidden scanning tooltip of Tooltip.lua (Era); nil when
-- neither reads, nil + true when a line was secret. The scanning tooltip's lines are kept
-- per item (one SetHyperlink each); C_TooltipInfo's are read again each time (as before).
local scanLines, tipFx = {}, {}
-- GET_ITEM_INFO_RECEIVED (the module's event route, below): the item is read again next time; what
-- was read stays until a read at least as full replaces it.
function Sim.ItemDataArrived(id)
    id = tonumber(id)
    if not id then return end
    if tipFx[id] then tipFx[id].stale = true end
    scanLines[id] = nil
    if Sim.ForgetGameStats then Sim.ForgetGameStats(id) end
    if Sim.ForgetWhy then Sim.ForgetWhy(id) end
    if ns.Loot and ns.Loot.ItemDataArrived then pcall(ns.Loot.ItemDataArrived, id) end
end
local function Watch() end
local function ScanLines(itemId)
    local hit = scanLines[itemId]
    if hit ~= nil then return hit or nil end
    local scan = ns.Tooltip and ns.Tooltip.ScanItemLines
    if type(scan) ~= "function" then return nil end
    local lines, hidden = scan(itemId)
    if hidden then return nil, true end
    if type(lines) ~= "table" then return nil end
    -- Only the name line: an item the client is still loading, read again next time.
    if #lines > 1 then
        scanLines[itemId] = lines
        Watch()
    end
    return lines
end

local function TooltipLines(itemId)
    if C_TooltipInfo and C_TooltipInfo.GetItemByID then
        local data, hidden = S.Call(C_TooltipInfo.GetItemByID, itemId)
        if hidden then return nil, true end
        if type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
        return data.lines
    end
    if ns.IS_FOREVER then return nil end
    return ScanLines(itemId)
end

-- "Equip:" line text -> stats (English client text [VERIFY other languages]: a line that
-- matches nothing here is an effect not counted, "?" on the gain, never 0). Captures:
-- the amount (and for `school` / `skill` a name first). Forever writes percents with a
-- decimal ("by 1.0%").
local Incomplete, GameKeysUnknown
local SCHOOL_OF = { Holy = 2, Fire = 3, Nature = 4, Frost = 5, Shadow = 6, Arcane = 7 }
local EQUIP_TEXT = {
    { "^Improves your chance to hit with spells by ([%d%.]+)%%", "shit" },
    { "^Improves your chance to get a critical strike with spells by ([%d%.]+)%%", "scrit" },
    { "^Improves your chance to hit by ([%d%.]+)%%", "hit" },
    { "^Improves your chance to get a critical strike by ([%d%.]+)%%", "crit" },
    { "^%+(%d+) ranged Attack Power%.?$", "rap" },
    { "^%+(%d+) Attack Power%.?$", "ap" },
    { "^Increases damage and healing done by magical spells and effects by up to (%d+)%.?$", "sp" },
    { "^Increases damage done by (%a+) spells and effects by up to (%d+)%.?$", "school" },
    { "^Restores (%d+) mana per 5 sec%.?$", "mp5" },
    { "^Increases healing done by spells and effects by up to (%d+)%.?$", "heal" },
    { "^Increased ([%a%- ]+) %+(%d+)%.?$", "skill" },
    { "^%+(%d+) Attack Power in Cat, Bear, and Dire Bear forms only%.?$", "feral" },
}
-- Lines with nothing to count against a dummy that never hits back (defense, avoidance,
-- resistances, speed out of combat, health regeneration, stealth ...).
local EQUIP_NONE = { "chance to dodge", "chance to parry", "chance to block", "block value", "[Dd]efense",
    "[Rr]esistance", "movement speed", "run speed", "[Mm]ounted", "swim speed", "health every", "health per 5",
    "[Ss]tealth", "Water Breathing", "[Ff]ishing", "[Ss]kinning", "[Mm]ining", "[Hh]erbalism" }

-- Conditions the dummy cannot meet or the simulator does not model, checked first
-- ("+36 Attack Power when fighting Undead", "Decreases the magical resistances of your spell targets").
local EQUIP_NC = { "when fighting", "against", "targets", "your pet" }

local function StripColors(text)
    if not text:find("|", 1, true) then return text end
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- One "Equip:" line (prefix removed) into info: { st, nc, proc, n }.
local function EquipLine(info, text)
    for _, m in ipairs(EQUIP_TEXT) do
        local a, b = text:match(m[1])
        if a then
            local key, v = m[2], tonumber(b or a)
            if key == "school" then
                local sch = SCHOOL_OF[a]
                if not sch then return false end
                key = "sp" .. sch
            elseif key == "skill" then
                if a == "Defense" then return true end
                -- "Increased Two-handed Axes +7": the skill line's name, any case.
                local name = SKILL_LOWER[a:lower()]
                if not name then return false end
                key = "skill:" .. name
            elseif key == "feral" then
                -- A druid's in those forms; 0 by rule for anyone else (known, not unknown).
                info.feral = info.feral or {}
                info.feral.ap = (info.feral.ap or 0) + (v or 0)
                return true
            elseif key == "heal" then
                -- Forever: bonus healing gear gives 1/3 as much spell damage (Blizzard)
                -- [VERIFY the text and the rounding]; Era: healing only, nothing here.
                if not ns.IS_FOREVER then return true end
                key, v = "sp", floor(v / 3 * 100 + 0.5) / 100
                info.rule = true
            end
            if not v then return false end
            info.st = info.st or {}
            info.st[key] = (info.st[key] or 0) + v
            -- The generic "+N Attack Power" is melee and ranged alike (RangedFromAP).
            if key == "ap" then info.st.rap = (info.st.rap or 0) + v end
            -- Forever's hit is one stat for attacks and spells (its client gives the
            -- "+1 % hit" spells a spell hit effect too) [VERIFY in game].
            return true
        end
    end
    for _, p in ipairs(EQUIP_NC) do
        if text:find(p) then return false end
    end
    for _, p in ipairs(EQUIP_NONE) do
        if text:find(p) then return true end
    end
    return false
end

local TRIGGER_EQUIP = type(ITEM_SPELL_TRIGGER_ONEQUIP) == "string" and ITEM_SPELL_TRIGGER_ONEQUIP or "Equip:"
local TRIGGER_USE = type(ITEM_SPELL_TRIGGER_ONUSE) == "string" and ITEM_SPELL_TRIGGER_ONUSE or "Use:"
local TRIGGER_HIT = type(ITEM_SPELL_TRIGGER_ONPROC) == "string" and ITEM_SPELL_TRIGGER_ONPROC or "Chance on hit:"

-- Reads one tooltip line's text into the effect info (n = effect lines seen).
local function EffectText(info, text)
    text = StripColors(text)
    local rest
    -- other: lines that are not a stat (a Use, a proc, an effect no pattern reads).
    if text:sub(1, #TRIGGER_USE) == TRIGGER_USE then
        info.n, info.nc, info.other = info.n + 1, info.nc or "use", (info.other or 0) + 1
        return
    end
    if text:sub(1, #TRIGGER_HIT) == TRIGGER_HIT then
        info.n, info.hitLine, info.other = info.n + 1, true, (info.other or 0) + 1
        return
    end
    if text:sub(1, #TRIGGER_EQUIP) ~= TRIGGER_EQUIP then return end
    info.n = info.n + 1
    rest = text:sub(#TRIGGER_EQUIP + 1):gsub("^%s+", "")
    if EquipLine(info, rest) then return end
    -- "2% chance on melee hit to gain 1 extra attack": a proc of the item's own.
    info.other = (info.other or 0) + 1
    if rest:find("[Cc]hance on") or rest:find("extra attack") then
        info.hitLine = true
        return
    end
    info.nc = info.nc or "equip"
end

-- Weapon damage and speed from the item's tooltip (TooltipLines), English
-- client text only [VERIFY other languages]; nil when unreadable, nil + true
-- when a line was secret. Third: true when the tooltip shows the random-bonus
-- line [VERIFY that Forever's tooltip of a plain random-bonus item shows it:
-- /dump C_TooltipInfo.GetItemByID(9872)]. Fourth: the item's effect lines
-- ({ st = stats, nc = why, hitLine, n = lines with an effect }), nil when no
-- tooltip was read.
local function TooltipRead(itemId)
    local lines, hidden = TooltipLines(itemId)
    if hidden then return nil, true end
    if type(lines) ~= "table" or not lines[1] then return nil end
    local lo, hi, speed, random
    local info = { n = 0, lines = #lines }
    for _, line in ipairs(lines) do
        for i = 1, 2 do
            local raw = line[i == 1 and "leftText" or "rightText"]
            if S.IsSecret(raw) then return nil, true end
            local text = raw
            if type(text) == "string" then
                local a, b = text:match("(%d+)%s*%-%s*(%d+)")
                if a and not lo and text:find("Damage") then lo, hi = tonumber(a), tonumber(b) end
                local sp = text:match("Speed%s*(%d+[%.,]%d+)")
                if sp then speed = tonumber((sp:gsub(",", "."))) end
                if text == RANDOM_LINE then random = true end
                if i == 1 then EffectText(info, text) end
            end
        end
    end
    if lo and hi and speed and speed > 0 then return { min = lo, max = hi, speed = speed }, nil, random, info end
    return nil, nil, random, info
end
local function TooltipWeapon(itemId) return TooltipRead(itemId) end

-- A loaded item's effect lines, kept per item: its tooltip does not change, and a gain asks
-- for the new item's and the worn item's every time (one C_TooltipInfo read each, else).
-- A read is never final: the game's tooltip of a loaded item can come back with only some of its
-- Equip lines, and an item's data can be dropped again later (Forever client, measured). So the
-- fullest read so far is kept (a read with fewer effect lines never replaces it), read again when
-- older than KEEP_SECONDS or when GET_ITEM_INFO_RECEIVED names the item.
Sim.KEEP_SECONDS = 5
local function Now() return type(GetTime) == "function" and (Num(GetTime()) or 0) or 0 end
-- The read to use: the fresh one, or the kept one when it is fuller; keeps a fuller fresh read
-- (and, keepEmpty, a full read with no effect line of an item that has none).
local function BestRead(itemId, eq, keepEmpty)
    local k = tipFx[itemId]
    if eq and (eq.n > 0 or keepEmpty) and (not k or eq.n >= k.eq.n) then
        tipFx[itemId] = { eq = eq, t = Now() }
        Watch()
        return eq
    end
    if k and (not eq or eq.n < k.eq.n) then
        k.t, k.stale = Now(), nil       -- the fuller read stands; read again after the window
        return k.eq
    end
    return eq
end
local function Keep(itemId, eq) BestRead(itemId, eq, true) end
local function TooltipEffects(itemId)
    local k = tipFx[itemId]
    if k and not k.stale and Now() - k.t < Sim.KEEP_SECONDS then return k.eq end
    local _, hidden, _, eq = TooltipRead(itemId)
    if hidden then return nil, true end
    -- Kept even with no effect line (a name-only read too): read again after KEEP_SECONDS or when the
    -- item's data arrives, never on every call; a fuller read always replaces it.
    return BestRead(itemId, eq, true)
end

-- Item data requests (C_Item.RequestLoadItemDataByID) for the items a run
-- needs, paced: at most REQUESTS_PER_FRAME a frame, each item once, never in
-- bulk; nothing else asks (tooltips and lists load what is on screen).
Sim.REQUESTS_PER_FRAME = 2
local requestList, requestSeen, requestFrame = {}, {}, nil
local function PumpRequests(frame)
    for _ = 1, Sim.REQUESTS_PER_FRAME do
        local id = table.remove(requestList, 1)
        if not id then break end
        if ns.RequestItem then ns.RequestItem(id) end
    end
    if not requestList[1] then frame:Hide() end
end
function Sim.RequestItem(itemId)
    if not itemId or requestSeen[itemId] then return end
    requestSeen[itemId] = true
    requestList[#requestList + 1] = itemId
    if not requestFrame and CreateFrame then
        requestFrame = CreateFrame("Frame")
        requestFrame:SetScript("OnUpdate", PumpRequests)
    end
    if requestFrame then requestFrame:Show() end
end
function Sim.PendingRequests() return #requestList end

-- "+N Attack Power" on an item (the generic equip effect) raises melee and
-- ranged attack power alike: its spell carries both auras in 1.12 / Classic
-- (melee AP aura 99 and ranged AP aura 124), so a hunter gains from it. When
-- the game reports a ranged attack power stat of its own for the item, that
-- is the ranged part and nothing is added [VERIFY in game: /dump
-- GetItemStats on a "+Attack Power" item]. Melee-only AP
-- (ITEM_MOD_MELEE_ATTACK_POWER_SHORT) never adds ranged AP.
local function RangedFromAP(out, generic, ranged)
    if generic ~= 0 and not ranged then out.rap = (out.rap or 0) + generic end
end

-- An item's stats: { str, agi, ..., weapon = { min, max, speed } }, source.
-- Game first (GetItemStats + the tooltip), then the Loot page's item table
-- (ns.Loot.Item(id).stats, short keys or the game's ITEM_MOD_* keys) marked
-- "generated". nil + "loading" while unknown (a paced request when `ask`,
-- i.e. a run or a single tooltip needs it), nil + "secret" when the game hid a
-- value: the gain shows "?", never a guess with a stat missing.
-- The client is asked only for an item it has (a worn item, by its link, or
-- one IsItemDataCachedByID says is cached): for one it lacks, GetItemStats
-- may be a server request, or an empty table that would read as 0 stats
-- [VERIFY which: /talod probe "GetItemStats uncached"]. Lists ask for
-- thousands of items.
local function ClientHas(itemId, link)
    if link then return true end
    local cached = C_Item and C_Item.IsItemDataCachedByID
    if type(cached) ~= "function" then return true end   -- no way to ask: as before
    return S.Call(cached, itemId) == true
end
Sim.ClientHas = ClientHas

-- Forever's C_Item.GetItemStats carries Equip effects as ratings (raw, below). Weapon skill keys
-- name the skill line.
local FOREVER_UNSCALED = {}
-- Forever's rating keys pass on RAW under keys of their own; the rating -> percent conversion lives
-- in the simulator's rules (one place: Rules.HitCrit through Sim.AddStats). Expertise is not modelled.
local RATING_KEYS = { ITEM_MOD_HIT_RATING_SHORT = "hitRating", ITEM_MOD_HIT_MELEE_RATING_SHORT = "hitRating",
    ITEM_MOD_CRIT_RATING_SHORT = "critRating", ITEM_MOD_CRIT_MELEE_RATING_SHORT = "critRating",
    ITEM_MOD_HIT_SPELL_RATING_SHORT = "spellHitRating", ITEM_MOD_SPELL_HIT_RATING_SHORT = "spellHitRating",
    ITEM_MOD_CRIT_SPELL_RATING_SHORT = "spellCritRating", ITEM_MOD_SPELL_CRIT_RATING_SHORT = "spellCritRating",
    ITEM_MOD_EXPERTISE_RATING_SHORT = "expertiseRating" }
-- School spell damage keys (Forever, measured: NATURE / FIRE / FROST_DAMAGE_DONE) -> that school.
local SCHOOL_KEYS = { ITEM_MOD_HOLY_DAMAGE_DONE_SHORT = "sp2", ITEM_MOD_FIRE_DAMAGE_DONE_SHORT = "sp3",
    ITEM_MOD_NATURE_DAMAGE_DONE_SHORT = "sp4", ITEM_MOD_FROST_DAMAGE_DONE_SHORT = "sp5",
    ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT = "sp6", ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT = "sp7" }
local SKILL_KEYS = { ITEM_MOD_AXES_SHORT = "skill:Axes", ITEM_MOD_SWORDS_SHORT = "skill:Swords",
    ITEM_MOD_DAGGERS_SHORT = "skill:Daggers", ITEM_MOD_MACES_SHORT = "skill:Maces", ITEM_MOD_BOWS_SHORT = "skill:Bows",
    ITEM_MOD_GUNS_SHORT = "skill:Guns", ITEM_MOD_CROSSBOWS_SHORT = "skill:Crossbows", ITEM_MOD_POLEARMS_SHORT = "skill:Polearms",
    ITEM_MOD_STAVES_SHORT = "skill:Staves", ITEM_MOD_FIST_WEAPONS_SHORT = "skill:Fist Weapons" }
-- Keys with nothing to count against a dummy that never hits back (or held elsewhere).
local IGNORED_KEYS = { ITEM_MOD_HEALTH_SHORT = true, ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = true,
    ITEM_MOD_DODGE_RATING_SHORT = true, ITEM_MOD_PARRY_RATING_SHORT = true, ITEM_MOD_BLOCK_RATING_SHORT = true,
    ITEM_MOD_BLOCK_VALUE_SHORT = true, ITEM_MOD_EXTRA_ARMOR_SHORT = true, RESISTANCE1_NAME = true, RESISTANCE2_NAME = true,
    RESISTANCE3_NAME = true, RESISTANCE4_NAME = true, RESISTANCE5_NAME = true, RESISTANCE6_NAME = true }

-- Is the key one the simulator reads on this client?
local function KeyOf(k)
    if ns.IS_FOREVER and RATING_KEYS[k] then return RATING_KEYS[k] end
    if ns.IS_FOREVER and FOREVER_UNSCALED[k] then return nil end
    return ITEM_KEYS[k] or (ns.IS_FOREVER and (SKILL_KEYS[k] or SCHOOL_KEYS[k])) or nil
end

-- The game's stats table (GetItemStats) as Sim's short keys, or nil + "secret". Second: true when
-- it holds a stat the simulator does not read (the gain is then marked).
local function GameStats(t)
    local out = {}
    local generic, ranged = 0, false
    local unknown, healing = false, nil
    for k, v in pairs(t) do
        if S.IsSecret(k) or S.IsSecret(v) then return nil, "secret" end
        local key, n = KeyOf(k), Num(v)
        if k == "ITEM_MOD_SPELL_HEALING_DONE_SHORT" then healing, key = Num(v), nil end
        if key and n then out[key] = (out[key] or 0) + n end
        if ns.IS_FOREVER and (not key or key == "expertiseRating") and not IGNORED_KEYS[k] and k ~= "ITEM_MOD_SPELL_HEALING_DONE_SHORT"
            and type(k) == "string" and not k:find("^EMPTY_SOCKET") and not k:find("_RESISTANCE_SHORT$") then unknown = true end
        if k == "ITEM_MOD_ATTACK_POWER_SHORT" and n then generic = generic + n end
        if k == "ITEM_MOD_RANGED_ATTACK_POWER_SHORT" then ranged = true end
    end
    RangedFromAP(out, generic, ranged)
    -- A rating counted at a guessed scale (Rules.RatingGuess: spell crit while its conversion is a
    -- range): counted, the gain marked.
    if ns.IS_FOREVER and out.spellCritRating and Rules.RatingGuess(out) then unknown = true end
    -- Healing: its spell damage is the game's own key when it gives one (SPELL_DAMAGE_DONE /
    -- SPELL_POWER); healing alone on Forever gives 1/3 as much spell damage (counted, the gain marked).
    if healing and healing > 0 and out.sp == nil then
        if ns.IS_FOREVER then
            out.sp = floor(healing / 3 * 100 + 0.5) / 100
            -- Counted, and said in a plain note (a real item confirmed the 1/3): not marked.
            out.healingThird = true
        end
    end
    -- Forever: one hit stat for attacks and spells: the item's spell hit is its hit.
    if ns.IS_FOREVER and out.hit and out.shit == nil then out.shit = out.hit end
    return out, nil, unknown
end

-- Does a read hold stat `k` (Sim's short key)? Forever's ratings stay raw (hitRating ...) until
-- Rules.HitCrit converts them, so a row's "hit" is there as the raw rating.
local RAW_OF = { hit = "hitRating", crit = "critRating", shit = "spellHitRating", scrit = "spellCritRating" }
local function Has(t, k)
    if type(t) ~= "table" then return false end
    if t[k] ~= nil then return true end
    local r = RAW_OF[k]
    if r and t[r] ~= nil then return true end
    -- Forever: one hit stat, the item's hit rating is its spell hit too.
    return k == "shit" and ns.IS_FOREVER and t.hitRating ~= nil or false
end
-- Does the game's stats table of a loaded item hold a stat the simulator does not read?
local EFFECT_KEYS = { ap = true, rap = true, hit = true, crit = true, sp = true, shit = true, scrit = true, mp5 = true,
    hitRating = true, critRating = true, spellHitRating = true, spellCritRating = true }
-- Do the game's stats hold Equip effects of their own (Forever gives its values as keys: measured on
-- every loaded item with stats)? Then those are the item's, complete: no row fill, no Classic mark.
local function HasEffectKeys(out)
    if not ns.IS_FOREVER or type(out) ~= "table" then return false end
    for k in pairs(out) do
        if EFFECT_KEYS[k] or (type(k) == "string" and k:find("^skill:")) or (type(k) == "string" and k:find("^sp%d")) then return true end
    end
    return false
end

-- The game's stats of a loaded item: unknown (a key not modelled), effects (keys of its own), the
-- stats. Kept KEEP_SECONDS (as the tooltip's read), forgotten when the item's data arrives.
local gameKept = {}
-- Complete reads kept for the session (Sim.ItemStats, Sim.ItemEffects); items seen loaded; EffectWhy's
-- answer for a loaded item until its data arrives.
local completeKept, effectsKept, seenLoaded, whyKept = {}, {}, {}, {}
GameKeysUnknown = function(itemId)
    local k = gameKept[itemId]
    local now = type(GetTime) == "function" and (Num(GetTime()) or 0) or 0
    if k and now - k.t < Sim.KEEP_SECONDS then return k.unknown, k.own, k.out end
    local fn = C_Item and C_Item.GetItemStats or GetItemStats
    if type(fn) ~= "function" then return false end
    local ok, t = pcall(fn, "item:" .. itemId)
    if not ok or type(t) ~= "table" then return false end
    local out, _, unknown = GameStats(t)
    k = { t = now, unknown = unknown == true, own = HasEffectKeys(out), out = out }
    gameKept[itemId] = k
    return k.unknown, k.own, k.out
end
Sim.ForgetGameStats = function(id) if id then gameKept[id] = nil else wipe(gameKept) end end
Sim.ForgetWhy = function(id) whyKept[id] = nil end
-- The game's stats table (raw ITEM_MOD_* keys) as the simulator reads it (ratings converted where the
-- rules convert them): Loot's predicted sheet change goes through the same point.
Sim.GameStatsOf = function(t) return GameStats(t) end

-- Do two of the game's stats tables hold the same stats? nil + "secret" when one hides a value.
local function SameGameStats(a, b)
    for k, v in pairs(a) do
        if S.IsSecret(k) or S.IsSecret(v) then return nil, "secret" end
        local w = b[k]
        if S.IsSecret(w) then return nil, "secret" end
        if w ~= v then return false end
    end
    for k in pairs(b) do
        if S.IsSecret(k) then return nil, "secret" end
        if a[k] == nil then return false end
    end
    return true
end

-- The stats of an item with a random bonus, by the link that carries the bonus: the game's
-- answer for that link, when it differs from the plain item's. A client that leaves the bonus
-- out answers the plain item's stats [VERIFY whether Forever and Era count the bonus:
-- /dump GetItemStats(<link of a worn "of the Bear" item>)]: then nil + "suffix" (unknown, "?").
-- Never the plain item's stats, the game's or the generated row's.
local function SuffixStats(itemId, link)
    local fn = (C_Item and C_Item.GetItemStats) or GetItemStats
    if type(fn) ~= "function" then return nil, "suffix" end
    local ok, t = pcall(fn, link)
    if ok and S.IsSecret(t) then return nil, "secret" end
    if not ok or type(t) ~= "table" then return nil, "suffix" end
    local okBase, base = pcall(fn, "item:" .. itemId)
    if okBase and S.IsSecret(base) then return nil, "secret" end
    if not okBase or type(base) ~= "table" then return nil, "suffix" end
    local same, why = SameGameStats(t, base)
    if same == nil then return nil, why end
    if same then return nil, "suffix" end
    local out, owhy = GameStats(t)
    if not out then return nil, owhy end
    local w, hidden = TooltipWeapon(itemId)
    if hidden then return nil, "secret" end
    if w then out.weapon = w end
    -- Only an item with spell crit asks (no new key, no call, on every other item).
    local guess = out.spellCritRating and Rules.RatingGuess(out)
    if guess then out.ratingGuess = guess end
    return out, "game"
end

---------------------------------------------------------------------------
-- Item effects: Equip, Chance on hit and Use spells
---------------------------------------------------------------------------
-- What the client tables say an item's effect spells do (SimData fx / itemFx,
-- tools/gen_sim.py, sources in docs/DATA.md), for an item the client has not
-- loaded: its generated row keeps them as spell ids ("e9333 e15464"), never as
-- stats. { st = stats, proc = true (a proc the engine runs), nc = why (an
-- effect not counted), ncSpell }, or nil without the item's row.
-- fx codes: "s:ap=48,rap=48" stats, "n" nothing to count, "p" the item's proc
-- (counted when procs["i<item>"] holds it), "x:why" not counted; ";" between parts.
local fxDecoded, itemFxCache = {}, {}
local NO_FX = { st = {}, count = 0 }   -- shared, never written
local EFFECT_KIND = { e = "equip", p = "hit", u = "use" }

local function DecodeFx(code)
    local hit = fxDecoded[code]
    if hit then return hit end
    local d = {}
    for part in code:gmatch("[^;]+") do
        local kind, rest = part:match("^(%a):?(.*)$")
        if kind == "s" then
            d.st = d.st or {}
            for k, v in rest:gmatch("([^,=]+)=([^,]+)") do d.st[k] = (d.st[k] or 0) + (tonumber(v) or 0) end
        elseif kind == "f" then
            -- Feral attack power ("in Cat, Bear, and Dire Bear forms only"): a druid's alone.
            d.feral = d.feral or {}
            for k, v in rest:gmatch("([^,=]+)=([^,]+)") do d.feral[k] = (d.feral[k] or 0) + (tonumber(v) or 0) end
        elseif kind == "p" then
            d.proc = true
        elseif kind == "m" then
            d.mark = rest
        elseif kind == "x" then
            d.nc = d.nc or rest
        end
    end
    fxDecoded[code] = d
    return d
end

function Sim.ItemFx(itemId, row)
    if not itemId then return nil end
    local hit = itemFxCache[itemId]
    if hit ~= nil then return hit or nil end
    local c = Data()
    if not (c and c.fx) then return nil end
    local list, statsUnknown, classic, expect
    local over = c.itemFx and c.itemFx[itemId]
    if type(over) == "string" then
        list = {}
        -- Whole tokens only (a letter and digits between spaces: "x:ap.mp5" holds no spell 5), read in
        -- place (no token strings made).
        for k, sp in over:gmatch("%f[%w:.](%a)(%d+)%f[^%w:.]") do list[#list + 1] = { kind = EFFECT_KIND[k], spell = tonumber(sp) } end
        expect = over:match("x:([%w%.]+)")
        local fz = over:find("%f[%w:.]z%f[^%w:.]") ~= nil
        local fx = expect ~= nil or over:find("%f[%w:.]x%f[^%w:.]") ~= nil
        local fw = over:find("%f[%w:.]w%f[^%w:.]") ~= nil
        local fy = over:find("%f[%w:.]y%f[^%w:.]") ~= nil
        -- Flags (tools/gen_sim.py): x = stats of Forever's own, values the tables do not state; w = the
        -- client's list points at no effect row; y = the client's list drops a stat spell of the row;
        -- z = not in the client's item table: the generated (Classic) row's spells, its stats counted
        -- and marked as Classic values.
        if fz then
            classic = true
            if ns.Loot and ns.Loot.Item then
                local ok, it = pcall(ns.Loot.Item, itemId)
                if ok and type(it) == "table" and it.invType and type(it.effects) == "table" then list = it.effects end
            end
        end
        statsUnknown = (fx or fw or fy) and true or nil
        -- The stats Forever's own item table says the item has (x:ap.hit.mp5): a loaded item's read is
        -- complete only once the game's stats hold each of them.
    else
        if row == nil and ns.Loot and ns.Loot.Item then
            local ok, it = pcall(ns.Loot.Item, itemId)
            row = ok and it or nil
        end
        -- Only a generated row knows the effects (invType comes from the row alone).
        if not (type(row) == "table" and row.invType and type(row.effects) == "table") then
            -- No generated row (it never comes later): remembered, lists ask for many items.
            if row == nil or type(row) == "table" then itemFxCache[itemId] = false end
            return nil
        end
        list = row.effects
    end
    -- An item with no effect at all (most of them): one shared answer, nothing made per item.
    if not list[1] and not statsUnknown and not classic and not (c.procs and c.procs["i" .. itemId]) then
        itemFxCache[itemId] = NO_FX
        return NO_FX
    end
    local out = { st = {}, count = #list }
    if expect then
        out.expect = {}
        for k in expect:gmatch("[^%.]+") do out.expect[#out.expect + 1] = k end
    end
    if statsUnknown then out.nc = "stats" end
    if classic then out.nc = out.nc or "classic" end
    out.classic = classic or nil
    local procKnown = c.procs and c.procs["i" .. itemId] ~= nil
    out.lines = 0
    for _, e in ipairs(list) do
        local why
        if e.kind == "use" then
            why = "use"
            out.lines = out.lines + 1
        else
            local code = c.fx[e.spell]
            if type(code) ~= "string" then
                why = "no data"
            else
                local d = DecodeFx(code)
                -- An effect that is not a stat (a proc, something with nothing to count) keeps its line
                -- in the tooltip even where Forever made the item's stats its own.
                if e.kind == "hit" or not (d.st or d.feral) then out.lines = out.lines + 1 end
                for k, v in pairs(d.st or {}) do out.st[k] = (out.st[k] or 0) + v end
                if d.feral then
                    out.feral = out.feral or {}
                    for k, v in pairs(d.feral) do out.feral[k] = (out.feral[k] or 0) + v end
                end
                if d.proc then
                    if procKnown then out.proc = true else why = "rate" end
                end
                why = why or d.nc or d.mark
            end
        end
        if why and not out.nc then out.nc, out.ncSpell = why, e.spell end
        -- A Use effect or a proc with no rate: not counted whatever the stats are (Forever's own
        -- keys give the stats, never these).
        if (why == "use" or why == "rate") and not out.ncEffect then out.ncEffect, out.ncEffectSpell = why, e.spell end
    end
    -- A hand-modelled proc item (procs["i<item>"]) counts its proc whatever the spell says.
    if procKnown then out.proc = true end
    -- A Classic-row item (z): once a loaded read holds effect keys of its own, its row's stats are
    -- the least it must hold (one key is not all of them).
    if classic and not out.expect then
        for k in pairs(out.st) do
            out.expectMin = out.expectMin or {}
            out.expectMin[#out.expectMin + 1] = k
        end
        if out.expectMin then table.sort(out.expectMin) end
    end
    itemFxCache[itemId] = out
    return out
end

-- Does feral attack power count: a druid in Cat or Bear form (GetShapeshiftFormID 1, 5, 8; the
-- druid model's own ids [VERIFY Forever])? The game's class token and form.
local FERAL_FORMS = { [1] = true, [5] = true, [8] = true }
local function IsDruid()
    if type(UnitClass) ~= "function" then return false end
    local ok, _, cls = pcall(UnitClass, "player")
    if not (ok and cls == "DRUID") then return false end
    if type(GetShapeshiftFormID) ~= "function" then return false end
    local okF, form = pcall(GetShapeshiftFormID)
    return okF and FERAL_FORMS[S.Value(form)] == true
end
Sim.IsDruid = IsDruid

-- Does the generated row hold any effect (stats, a proc, an uncounted effect)?
local function RowHasEffects(fx)
    return fx ~= nil and (next(fx.st) ~= nil or fx.feral ~= nil or fx.nc ~= nil or fx.proc == true)
end

-- A read with fewer effect lines than the item has effect spells (the generated row's, or the
-- client's list where it differs) is not complete [the game can return one: measured].
Incomplete = function(eq, fx)
    return RowHasEffects(fx) and eq.n < (fx.count or 0)
end

-- Stats the game left out: each key of `extra` the game's table lacks.
local function AddAbsent(out, extra)
    if type(extra) ~= "table" then return end
    for k, v in pairs(extra) do
        if not Has(out, k) then out[k] = v end   -- a raw rating is that stat (Has)
    end
end

-- Forgets what was read of items' effects (the client tables changed: tests, a reload).
function Sim.ResetItemFx()
    wipe(itemFxCache)
    wipe(fxDecoded)
    wipe(scanLines)
    wipe(tipFx)
    if Sim.ForgetGameStats then Sim.ForgetGameStats() end
    wipe(completeKept)
    wipe(effectsKept)
    wipe(seenLoaded)
    wipe(whyKept)
end

-- Stats that are armor and nothing else (or none): what the plain item of a random bonus has.
local function ArmorOnly(out)
    for k in pairs(out) do
        if k ~= "armor" then return false end
    end
    return true
end

-- The session's complete reads: an item's data can drop again seconds after a full read (a zone
-- change, login, level-up, gear change) [VERIFY timing]; its complete read stands for the session,
-- never dropped or marked by a later "not loaded" (no new request while one is kept). Incomplete
-- reads are never kept; a later complete read replaces it (completeKept, effectsKept: declared above).
local function CopyStats(t)
    local c = {}
    for k, v in pairs(t) do
        if type(v) == "table" then
            local w = {}
            for k2, v2 in pairs(v) do w[k2] = v2 end
            c[k] = w
        else
            c[k] = v
        end
    end
    return c
end

function Sim.ItemStats(itemId, link, ask)
    if not itemId then return nil end
    if LinkSuffix(link) then return SuffixStats(itemId, link) end
    local out, source, random, row = nil, nil, nil, nil
    local fn = (C_Item and C_Item.GetItemStats) or GetItemStats
    local loaded = ClientHas(itemId, link)
    if not loaded and completeKept[itemId] then return CopyStats(completeKept[itemId]), "game" end
    if type(fn) == "function" and loaded then
        local ok, t = pcall(fn, link or ("item:" .. itemId))
        if ok and S.IsSecret(t) then return nil, "secret" end
        if ok and type(t) == "table" then
            local why
            out, why = GameStats(t)
            if not out then return nil, why end
            source = "game"
        end
    end
    if out then
        local w, hidden, rand, eqNow = TooltipRead(itemId)
        if hidden then return nil, "secret" end
        if w then out.weapon = w end
        random = rand
        local eq = BestRead(itemId, eqNow)
        -- Equip effects the game's stats leave out [VERIFY per client whether GetItemStats
        -- lists "+1% hit" / "+48 Attack Power"]: the game's number when it has one, else the
        -- tooltip's "Equip:" lines; with no tooltip to read, the client tables (Sim.ItemFx).
        -- A read with no effect line while the generated row holds effects is not complete
        -- [VERIFY whether a loaded item's tooltip can come back so]: the row's stats are counted
        -- and the gain marked (Sim.ItemEffects).
        local fx = Sim.ItemFx(itemId)
        if eq then
            AddAbsent(out, eq.st)
            if eq.feral and IsDruid() then AddAbsent(out, eq.feral) end
        end
        -- Not complete: the game's stats lack a stat Forever's item table names, or the read has fewer
        -- Equip lines than the item has (the row fills in). Said on the stats (partial): a worn
        -- item's memo is not kept, a simulation with it is marked.
        if fx and fx.expect then
            for _, key in ipairs(fx.expect) do if not Has(out, key) then out.partial = true end end
        end
        if fx and fx.expectMin and HasEffectKeys(out) then
            for _, key in ipairs(fx.expectMin) do if not Has(out, key) then out.partial = true end end
        end
        if fx and not HasEffectKeys(out) and eq and Incomplete(eq, fx) then out.partial = true end
        if fx and not HasEffectKeys(out) and (not eq or Incomplete(eq, fx)) then
            -- No read, or fewer effect lines than the item has: the row's stats fill what is missing.
            AddAbsent(out, fx.st)
            if fx.feral and IsDruid() then AddAbsent(out, fx.feral) end
        end
        -- Forever: one hit stat for attacks and spells (its client gives the "+1% hit" spells a
        -- spell hit effect too) [VERIFY]: the item's spell hit is its hit when the game gives none.
        if ns.IS_FOREVER and eq and eq.st and eq.st.hit and out.shit == nil then out.shit = out.hit end
    elseif ns.Loot and ns.Loot.Item then
        -- Loot's item: only stats it really knows (its generated row, or the
        -- client's loaded data: statsSource set). An item it only knows the slot
        -- of (instant client data) has no stats yet: "loading", never 0.
        local ok, it = pcall(ns.Loot.Item, itemId)
        if ok and type(it) == "table" and type(it.stats) == "table" and it.statsSource then
            out, source, row = {}, "generated", it
            local generic, ranged = 0, false
            for k, v in pairs(it.stats) do
                local key = SHORT_KEYS[k] and k or ITEM_KEYS[k]
                if key and Num(v) then out[key] = (out[key] or 0) + v end
                if (k == "ap" or k == "ITEM_MOD_ATTACK_POWER_SHORT") and Num(v) then generic = generic + v end
                if k == "rap" or k == "ITEM_MOD_RANGED_ATTACK_POWER_SHORT" then ranged = true end
            end
            RangedFromAP(out, generic, ranged)
            -- The row's effect spells (Equip: "+48 Attack Power", "+1% hit") as stats (Sim.ItemFx).
            local fx = Sim.ItemFx(itemId, it)
            if fx then
                AddAbsent(out, fx.st)
                -- Feral attack power: a druid's (in those forms); 0 by rule for anyone else, not unknown.
                if fx.feral and IsDruid() then AddAbsent(out, fx.feral) end
            end
            local dmg = type(it.damage) == "table" and it.damage or {}
            local lo, hi, sp = Num(dmg.min or it.dmgMin or it.min), Num(dmg.max or it.dmgMax or it.max), Num(it.speed)
            if lo and hi and sp and sp > 0 then out.weapon = { min = lo, max = hi, speed = sp } end
        end
    end
    -- A link reads the game even when the item has dropped: nothing, the generated row, a partial or an
    -- empty read never replaces the session's complete one.
    local kept = completeKept[itemId]
    if kept and (not out or source ~= "game" or out.partial or not next(out)) then return CopyStats(kept), "game" end
    if not out then
        if ask then Sim.RequestItem(itemId) end
        return nil, "loading"
    end
    -- The plain item of a random bonus ("... of the Bear"): its stats come with the bonus it
    -- drops with, so by its id they are unknown ("?"), never the plain item's armor alone. The
    -- game's tooltip says so when it has the item; else the item's shape (Loot.RandomBonus: the
    -- Loot item already read, or its generated row). A link with no bonus is that item as it is.
    if not link and (random or (ArmorOnly(out) and ns.Loot and ns.Loot.RandomBonus and ns.Loot.RandomBonus(row or itemId))) then
        return nil, "suffix"
    end
    if not out.weapon and out.dps and Sim.WeaponKind(itemId) then
        -- A weapon whose damage line was unreadable: its speed is unknown, so is its damage.
        out.weaponUnknown = true
    end
    -- Its spell crit at a guessed scale: the gain is marked (Rules.RatingGuess).
    -- Only an item with spell crit asks (no new key, no call, on every other item).
    local guess = out.spellCritRating and Rules.RatingGuess(out)
    if guess then out.ratingGuess = guess end
    -- An item proc the simulator runs (procs["i<item>"]): the stat weights cannot value it.
    local c = Data()
    if c and c.procs and c.procs["i" .. itemId] then out.proc = true end
    -- Kept by reference (no copy per read); served as a copy once the item has dropped.
    -- A copy (callers may change the table they get), made once per item: the first complete read stands.
    if source == "game" and not out.partial and not completeKept[itemId] then completeKept[itemId] = CopyStats(out) end
    -- Third: the generated row read (the client lacked the item), for its effects.
    return out, source, source == "generated" and row or nil
end

-- row: the generated row the caller already read (Sim.ItemStats' third), else it is read here.
-- A loaded item's effect kind: the client's Use / Equip spell against the row's rule
-- (rowKind, n: Sim.RowUncounted's kind and effect count). false: no spell from the client, or the
-- row's rule finds nothing of its effects that may count; nil: a spell the row has no effect
-- for, or unreadable (not counted, its kind not known); else the row's kind.
function Sim.ClientEffectKind(itemId, link, rowKind, n)
    local fn = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    if type(fn) ~= "function" then return rowKind end
    local ok, name = pcall(fn, link or itemId)
    if ok and name == nil then return false end
    if not ok or S.IsSecret(name) or (n or 0) == 0 then return rowKind or nil end
    return rowKind
end

-- The effect answer in the shape the gains read (Loot.MarkEffects): Sim.ItemEffects' (every
-- effect, the client's tooltip first, the client tables for an item not loaded), then true when
-- the client lacks the item (the gain is worked out again once it has it), then the row rule's
-- kind of an uncounted effect ("equip", "use", "proc", "stat"; Sim.RowUncounted) when it has one.
function Sim.ItemEffect(itemId, row)
    if not itemId then return "none" end
    local e, spell = Sim.ItemEffects(itemId, row)
    local fromRow = not ClientHas(itemId) or nil
    local kind
    if e == "uncounted" and Sim.RowUncounted then kind = (Sim.RowUncounted(itemId)) end
    -- The row's Forever stats on an item the client has: the client's answer names the kind.
    if kind == "stat" and not fromRow and Sim.ItemGuess then kind = Sim.ItemGuess(itemId) or kind end
    return e, spell, fromRow, kind
end

-- What the simulator makes of every effect an item has (Equip, Chance on hit, Use):
-- "none" (no effect, or only what it counts as stats), "counted" (a proc it runs),
-- "uncounted" (+ the spell, when known: an effect it does not count), "unknown" (the game
-- hid the answer or cannot give one: never read as "no effect"), "pending" (an item the
-- client has not loaded and the data has no row for). Every effect is looked at, not
-- only the first. A loaded item: the game's tooltip lines (an "Equip:" line no stat
-- pattern reads is not counted); with no tooltip to read, the client tables, then the
-- game's GetItemSpell. An item not loaded: the client tables (Sim.ItemFx).
local ItemEffectsRead
function Sim.ItemEffects(itemId, row)
    if not itemId then return "none" end
    local loaded = ClientHas(itemId)
    -- Dropped again after a complete read: what that read said stands.
    if not loaded and effectsKept[itemId] then return effectsKept[itemId][1], effectsKept[itemId][2] end
    local e, spell, provisional = ItemEffectsRead(itemId, row, loaded)
    -- Kept only from a complete read (a partial or unread tooltip's answer is never final).
    if loaded and completeKept[itemId] and e ~= "unknown" and e ~= "pending" and not provisional then
        local k = effectsKept[itemId]
        if not k then effectsKept[itemId] = { e, spell } elseif k[1] ~= e or k[2] ~= spell then k[1], k[2] = e, spell end
    end
    return e, spell
end

ItemEffectsRead = function(itemId, row, cached)
    if not itemId then return "none" end
    local c = Data()
    local unread, read = false, false
    if cached then
        local eq, hidden = TooltipEffects(itemId)
        if hidden then return "unknown" end
        -- A tooltip the game would not give (no lines at all): what it holds is unknown.
        unread = eq == nil and ((C_TooltipInfo and C_TooltipInfo.GetItemByID) ~= nil)
        read = eq ~= nil
        -- Stats the game gives under keys the simulator does not read (Forever ratings it has no
        -- scale for, weapon skill keys ...): not counted.
        local unknownKeys, ownKeys, game = GameKeysUnknown(itemId)
        if unknownKeys then return "uncounted" end
        -- The game's stats can come back partial while the item's data arrives, as its tooltip can:
        -- each stat Forever's item table names must be there, else the read is not complete (marked;
        -- read again on GET_ITEM_INFO_RECEIVED, the game's stats are never kept).
        local fxExp = Sim.ItemFx(itemId, row)
        if fxExp and fxExp.expect then
            for _, k in ipairs(fxExp.expect) do
                if not Has(game, k) then return "uncounted" end
            end
        end
        if fxExp and fxExp.expectMin and ownKeys then
            for _, k in ipairs(fxExp.expectMin) do
                if not Has(game, k) then return "uncounted" end
            end
        end
        -- Forever's own keys: the stats are the item's, but its procs and Use effects still have lines;
        -- a read with fewer such lines than the row has is not complete (marked, never kept).
        if ownKeys then
            local fxL = Sim.ItemFx(itemId, row)
            if fxL and (fxL.lines or 0) > ((eq and eq.other) or 0) then
                if fxL.ncEffect then return "uncounted", fxL.ncEffectSpell, true end
                return "uncounted", nil, true
            end
        end
        -- Forever's own keys for the item (a loaded item): its effects are those, whatever the row says.
        if ownKeys and (not eq or eq.n == 0) then
            local fxOwn = Sim.ItemFx(itemId, row)
            if fxOwn and fxOwn.ncEffect then return "uncounted", fxOwn.ncEffectSpell end
            -- No tooltip read at all: not final (never kept as the item's answer).
            return (c and c.procs and c.procs["i" .. itemId]) and "counted" or "none", nil, not eq
        end
        local fxRow = eq and Sim.ItemFx(itemId, row)
        if eq and not ownKeys and Incomplete(eq, fxRow) then
            -- Fewer effect lines than the item has: not a complete read (the row fills it in).
            return "uncounted", nil, true
        end
        if eq and eq.n == 0 and not RowHasEffects(fxRow) and (eq.lines or 0) > 1 then
            -- A full read with no effect, of an item whose row has none either: kept for the
            -- lists (read again after KEEP_SECONDS or when the item's data arrives).
            Keep(itemId, eq)
        end
        if eq and eq.n > 0 then
            if eq.nc or eq.rule then return "uncounted" end
            if eq.hitLine and not (c and c.procs and c.procs["i" .. itemId]) then return "uncounted" end
            return eq.hitLine and "counted" or "none"
        end
    end
    local fx = Sim.ItemFx(itemId, row)
    if fx then
        if fx.nc then return "uncounted", fx.ncSpell end
        return fx.proc and "counted" or "none"
    end
    if not cached then return "pending" end
    if unread then return "unknown" end
    -- A loaded item with no row and no effect line read: the game's item spell. A missing
    -- GetItemSpell is "unknown", never "no effect", unless the tooltip was read and shows none.
    local fn = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    if type(fn) ~= "function" then return read and "none" or "unknown" end
    local ok, name, spellId = pcall(fn, itemId)
    if not ok or S.IsSecret(name) then return "unknown" end
    if name == nil then return read and "none" or "unknown" end
    if c and c.procs and c.procs["i" .. itemId] then return "counted", S.Value(spellId) end
    return "uncounted", S.Value(spellId)
end

-- Why an item's gain is partly unknown, when the client tables say: "classic" (a Forever item its
-- client's tables do not hold, counted with the Classic row's stats), else nil.
-- Also "partial" (a loaded item whose read is not complete yet) and "stats" (a Forever item with
-- stats of its own, not loaded: their values are not known yet).
-- A Forever item its client's tables do not hold, not loaded: one load request a session
-- (C_Item.RequestLoadItemDataByID); unanswered after UNRELEASED_SECONDS it "may not be in the game yet"
-- for the rest of the session (never saved; its data arriving ends it).
Sim.UNRELEASED_SECONDS = 10
local loadAsked = {}
-- Lists ask about many such items: at most one request a second over all of them (no request storm);
-- an item not asked yet is "classic" until its turn comes.
Sim.UNRELEASED_ASK_EVERY = 1
local lastAsk = nil
local unreleasedWatch, watching = {}, false
local WatchUnreleased
local function Sweep()
    watching = false
    local crossed
    for id in pairs(unreleasedWatch) do
        if ClientHas(id) then
            unreleasedWatch[id] = nil
        elseif Sim.Unreleased(id) then
            unreleasedWatch[id] = nil
            crossed = crossed or {}
            crossed[#crossed + 1] = id
        end
    end
    if crossed and ns.Loot and ns.Loot.ItemsReasonChanged then pcall(ns.Loot.ItemsReasonChanged, crossed) end
    if next(unreleasedWatch) then WatchUnreleased() end
end
WatchUnreleased = function()
    if watching then return end
    local after = ns.After or (C_Timer and C_Timer.After)
    if not after then return end
    watching = true
    after(Sim.UNRELEASED_SECONDS, Sweep)
end
function Sim.Unreleased(itemId)
    local t = loadAsked[itemId]
    local now = type(GetTime) == "function" and (Num(GetTime()) or 0) or 0
    if not t then
        if lastAsk and now - lastAsk < Sim.UNRELEASED_ASK_EVERY then return false end
        lastAsk, loadAsked[itemId] = now, now
        -- Asked only for an id the client says exists [VERIFY whether a request for a missing id is harmless].
        local exists = true
        if C_Item and C_Item.DoesItemExistByID then
            local v, hidden = S.Call(C_Item.DoesItemExistByID, itemId)
            exists = hidden or v ~= false
        end
        if exists and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemId) end
        -- Once the time is up and it is still not there, its reason changes: the gains read of it
        -- (cached with "Classic stats used") are read again. One sweep over every item waiting, at most
        -- every UNRELEASED_SECONDS, and one change of the gains for all it found (Loot.ItemsReasonChanged).
        unreleasedWatch[itemId] = true
        WatchUnreleased()
        return false
    end
    return now - t >= Sim.UNRELEASED_SECONDS
end

-- stats: the item's Sim.ItemStats when the caller has them (no second read).
function Sim.EffectWhy(itemId, stats)
    if not itemId then return nil end
    if ClientHas(itemId) or completeKept[itemId] then
        seenLoaded[itemId] = true
        -- Kept until the item's data arrives or the tables change (Sim.ItemDataArrived, ResetItemFx).
        local w = whyKept[itemId]
        if w ~= nil and type(stats) ~= "table" then return w or nil end
        local st = type(stats) == "table" and stats or Sim.ItemStats(itemId)
        w = type(st) == "table" and (st.partial and "partial" or st.ratingGuess and "rating" or st.healingThird and "healing") or nil
        whyKept[itemId] = w or false
        return w
    end
    local fx = Sim.ItemFx(itemId)
    -- Seen loaded once: it is in the game (its data dropped again), Classic stats meanwhile.
    if fx and fx.classic then return (not seenLoaded[itemId] and Sim.Unreleased(itemId)) and "unreleased" or "classic" end
    if fx and fx.nc == "stats" then return "stats" end
    return nil
end

-- An effect the simulator does not count besides what its stats say (a Use effect, a proc it does not
-- run): "use", "proc" or nil. The row's own (Sim.ItemFx), else the tooltip's lines of a loaded item.
function Sim.EffectExtra(itemId)
    if not itemId then return nil end
    local fx = Sim.ItemFx(itemId)
    if fx and fx.ncEffect then return fx.ncEffect == "use" and "use" or "proc" end
    if ClientHas(itemId) then
        local eq = TooltipEffects(itemId)
        local c = Data()
        if eq and eq.nc == "use" then return "use" end
        if eq and eq.hitLine and not (c and c.procs and c.procs["i" .. itemId]) then return "proc" end
    end
    return nil
end

-- The kind of a loaded item's uncounted tooltip line: "use", "equip" (an Equip line no stat pattern
-- reads) or "proc" (a "Chance on hit" the simulator does not run); nil when not loaded or none.
function Sim.TooltipEffectKind(itemId)
    if not itemId or not ClientHas(itemId) then return nil end
    local eq = TooltipEffects(itemId)
    if not eq then return nil end
    if eq.nc == "use" or eq.nc == "equip" then return eq.nc end
    local c = Data()
    if eq.hitLine and not (c and c.procs and c.procs["i" .. itemId]) then return "proc" end
    return nil
end

-- Does the item have an effect the simulator does not count? Then its gain says
-- "effect not counted" (partly unknown, never a firm figure): true (+ spell id),
-- "unknown" (the game hid or could not give the answer), or false.
function Sim.EffectNotCounted(itemId)
    local e, spellId = Sim.ItemEffects(itemId)
    if e == "uncounted" then return true, spellId end
    if e == "unknown" then return "unknown" end
    return false
end


end -- item reading
---------------------------------------------------------------------------
-- Talents and spells known (game first)
---------------------------------------------------------------------------
-- Does the game say you know spell `id`? true / false, source; nil, nil when
-- no API answers. A secret answer from IsPlayerSpell falls back to
-- IsSpellKnown (another client read, source "game (IsSpellKnown)"); when every
-- answer is secret, `st.secret` is set and the run is refused (never a guess).
local function Known(id, st)
    local secret = false
    if type(IsPlayerSpell) == "function" then
        local v, hidden = S.Call(IsPlayerSpell, id)
        if hidden then secret = true
        elseif v ~= nil then return v == true, "game" end
    end
    if type(IsSpellKnown) == "function" then
        local v, hidden = S.Call(IsSpellKnown, id)
        if hidden then secret = true
        elseif v ~= nil then return v == true, secret and "game (IsSpellKnown)" or "game" end
    end
    if secret then
        if st then st.secret = true end
        return nil, "secret"
    end
    return nil, nil
end
Sim.Known = Known

-- Forever's talents are traits: spellID -> active rank, read once per setup.
-- A secret answer anywhere sets `st.secret` (the run is refused).
local function TraitRanks(st)
    if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits and C_Traits.GetConfigInfo) then return nil end
    local function C(fn, ...)
        local v, hidden = S.Call(fn, ...)
        if hidden and st then st.secret = true end
        return v
    end
    local function V(v)
        if S.IsSecret(v) then
            if st then st.secret = true end
            return nil
        end
        return v
    end
    local configID = C(C_ClassTalents.GetActiveConfigID)
    if type(configID) ~= "number" then return nil end
    local info = C(C_Traits.GetConfigInfo, configID)
    if type(info) ~= "table" or type(V(info.treeIDs)) ~= "table" then return nil end
    local out = {}
    for _, treeID in ipairs(info.treeIDs) do
        local nodes = C(C_Traits.GetTreeNodes, treeID)
        for _, nodeID in ipairs(type(nodes) == "table" and nodes or {}) do
            local node = C(C_Traits.GetNodeInfo, configID, nodeID)
            local rank = type(node) == "table" and Num(V(node.activeRank)) or nil
            if rank and rank > 0 then
                local active = V(node.activeEntry)
                local entryID = (type(active) == "table" and V(active.entryID))
                    or (type(V(node.entryIDs)) == "table" and V(node.entryIDs[1])) or nil
                local entry = entryID and C(C_Traits.GetEntryInfo, configID, entryID)
                local defID = type(entry) == "table" and V(entry.definitionID)
                local def = defID and C(C_Traits.GetDefinitionInfo, defID)
                local spellID = type(def) == "table" and Num(V(def.spellID))
                if spellID then out[spellID] = rank end
            end
        end
    end
    return out
end

-- The value a talent gives at a rank (see tools/gen_sim.py: TALENTS).
local function TalentValue(class, key, t, rank)
    if not rank or rank <= 0 then return 0 end
    local _, all = Data()
    local hand = all and all.talentValues and all.talentValues[class] and all.talentValues[class][key]
    if t.values then                                     -- Era: one spell per rank
        if hand then return hand[min(rank, #hand)] or 0 end
        return t.values[min(rank, #t.values)] or 0
    end
    local maxRank = t.max or 1                           -- Forever: one trait spell
    if hand then return (hand[#hand] or 0) * rank / max(1, maxRank) end
    local v = t.value or 0
    if t.per == "rank" then return v * rank end
    return v * rank / max(1, maxRank)
end
Sim.TalentValue = TalentValue

-- { [key] = rank }, { [key] = value }, source ("game" or nil when unreadable).
-- st (optional): a secret read sets st.secret (CurrentSetup refuses the run).
function Sim.ReadTalents(class, st)
    local c = Data()
    local list = c and c.talents and c.talents[class]
    if not list then return {}, {}, nil end
    local ranks, values, source = {}, {}, nil
    local traits = TraitRanks(st)
    local picks
    for key, t in pairs(list) do
        local rank
        if traits then
            rank = traits[t.ranks[1]] or 0
            source = "game"
        else
            -- Highest rank first: a secret answer above the first known rank
            -- leaves the rank uncertain.
            local hidden = false
            for i = #t.ranks, 1, -1 do
                local known, src = Known(t.ranks[i])
                if src == "secret" then hidden = true elseif src then source = src end
                if known then rank = i break end
            end
            if (rank == nil or hidden) and ns.Conditions then
                -- The talent trees by name (the game's own, localized, names):
                -- a client fallback, labelled when it stands in for a secret.
                if picks == nil then
                    local tree = ns.Conditions.ReadTalents()
                    picks = type(tree) == "table" and type(tree.picks) == "table" and tree.picks or false
                end
                local name = ns.Conditions.SpellName(t.ranks[1])
                if picks and name and picks[name] then
                    rank = picks[name]
                    source = hidden and "game (talent tree)" or "game"
                    hidden = false
                elseif picks and hidden then
                    rank, source, hidden = 0, "game (talent tree)", false
                end
            end
            if hidden then
                if st then st.secret = true end
                rank = nil
            end
        end
        ranks[key] = rank or 0
        values[key] = TalentValue(class, key, t, rank or 0)
    end
    return ranks, values, source
end

---------------------------------------------------------------------------
-- A spell's own numbers from the game's text (game first)
---------------------------------------------------------------------------
-- The client tables hold an ability's base points, but Forever's differ from
-- Era's by 20-65 % for the same spell IDs, and how its engine scales them
-- (variance, levels) is not in the tables. The game's own description of
-- the spell (C_Spell.GetSpellDescription / GetSpellDescription) is the
-- number it uses: when its English text reads, it wins over the table;
-- when it does not (another language, a secret, a form the parser does not
-- know), the table's value stands and a Forever result is an estimate (≈).
-- [VERIFY on Forever: /talod probe prints each damage spell's text next to
-- the table's value, and whether the text already holds your spell power.]
Sim.APPROX = "\226\137\136"   -- ≈
local SCHOOL_INDEX = { [1] = 1, [2] = 2, [4] = 3, [8] = 4, [16] = 5, [32] = 6, [64] = 7 }
local WEAPON_EFFECT = { [17] = true, [58] = true, [121] = true }   -- weapon damage + N (no school, plain, normalized)
local function IsDotEffect(x) return x[1] == 6 and (x[2] == 3 or x[2] == 53) end

-- Does a spell entry deal damage the simulator reads from its effects?
function Sim.IsDamageSpell(e)
    if type(e) ~= "table" or type(e.eff) ~= "table" then return false end
    for _, x in ipairs(e.eff) do
        if x[1] == 2 and (x[3] or 0) + (x[4] or 0) > 0 then return true end
        if IsDotEffect(x) and (x[3] or 0) > 0 and (x[10] or 0) > 0 then return true end
        if WEAPON_EFFECT[x[1]] and (x[3] or 0) > 0 then return true end
        if x[1] == 6 and x[2] == 23 and e.tr then return true end
    end
    return false
end

-- The spell's description as the game writes it now, or nil (+ "secret").
function Sim.SpellText(id)
    local fn = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    if type(fn) ~= "function" or not id then return nil end
    local v, hidden = S.Call(fn, id)
    if hidden then return nil, "secret" end
    if type(v) ~= "string" or v == "" then return nil end
    return v
end

-- The numbers an (English) description gives: { lo, hi } (direct damage),
-- dot + dotSec (periodic total and its length), each (per missile / second),
-- bonus (weapon damage plus N). Anything not found stays nil.
function Sim.ParseSpellText(text)
    if type(text) ~= "string" then return {} end
    local t = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("(%d),(%d%d%d)", "%1%2")
    local out = {}
    local dn, ds = t:match("(%d+) %a+ damage over (%d+%.?%d*) sec")
    if dn then out.dot, out.dotSec = tonumber(dn), tonumber(ds) end
    local each = t:match("(%d+) %a+ damage each second")
    if each then out.each = tonumber(each) end
    local a, b = t:match("(%d+) to (%d+) %a+ damage")
    if a then
        out.lo, out.hi = tonumber(a), tonumber(b)
    else
        local init = 1
        while true do
            local s, e, n = t:find("(%d+) %a+ damage", init)
            if not s then break end
            local after = t:sub(e + 1, e + 5)
            if after ~= " over" and after ~= " each" then
                out.lo = tonumber(n)
                out.hi = out.lo
                break
            end
            init = e + 1
        end
    end
    local w = t:match("weapon damage plus (%d+)") or t:match("damage plus (%d+)") or t:match("additional (%d+) damage")
        or t:match("(%d+) additional damage") or t:match("(%d+) damage in addition") or t:match("damage by (%d+)%f[^%d%%]")
        or t:match("by (%d+) damage")
    if w then out.bonus = tonumber(w) end
    return out
end

-- The value a text gives, taken over the table's `gen` when it is plausible:
-- as written, or minus your spell power's share when that lands nearer the
-- table (a client whose text already holds your spell power). nil when the
-- text is far from the table (a misread: more than 3x either way).
local function Plausible(v, gen, spShare)
    if not v or not gen or gen <= 0 then return nil end
    local function Off(x) return x > 0 and math.abs(math.log(x / gen)) or huge end
    local best, withSP = v, false
    if spShare and spShare > 0 and Off(v - spShare) < Off(v) then best, withSP = v - spShare, true end
    if Off(best) > math.log(3) then return nil end
    return best, withSP
end

-- Applies the text to a copied entry: its effects copied before a change
-- (the generated table is shared). sp = spell power per school (the sheet's).
-- Returns "game text" when a number was taken, else nil + why.
local function ApplyText(e, sp)
    local text, why = Sim.SpellText(e.id)
    if not text then return nil, why or "no text" end
    local p = Sim.ParseSpellText(text)
    local power = sp and (sp[SCHOOL_INDEX[e.school or 0] or 0] or sp.max) or 0
    local eff, used, withSP = {}, false, false
    for i, x in ipairs(e.eff or {}) do
        local y = x
        local function Own()
            if y == x then
                y = {}
                for k, v in pairs(x) do y[k] = v end
            end
            return y
        end
        if x[1] == 2 and p.lo and (x[3] or 0) + (x[4] or 0) > 0 then
            local gen = ((x[3] or 0) + (x[4] or 0)) / 2
            local v, s = Plausible((p.lo + p.hi) / 2, gen, (x[6] or 0) * power)
            if v then
                local half = (p.hi - p.lo) / 2
                Own()[3], Own()[4] = v - half, v + half
                used, withSP = true, withSP or s
            end
        elseif IsDotEffect(x) and p.dot and (x[3] or 0) > 0 and (x[10] or 0) > 0 and (e.dur or 0) > 0 then
            local ticks = math.floor(e.dur / x[10] + 1e-6)
            if ticks > 0 then
                local v, s = Plausible(p.dot / ticks, x[3], (x[6] or 0) * power)
                if v then
                    Own()[3], Own()[4] = v, v
                    used, withSP = true, withSP or s
                end
            end
        elseif WEAPON_EFFECT[x[1]] and p.bonus and (x[3] or 0) > 0 then
            local v = Plausible(p.bonus, x[3])
            if v then
                Own()[3], Own()[4] = v, v
                used = true
            end
        end
        eff[i] = y
    end
    -- Missiles (Arcane Missiles): the triggered spell's damage per missile.
    if p.each and type(e.tr) == "table" then
        local tr = {}
        for i, x in ipairs(e.tr) do
            local y = x
            if x[1] == 2 and (x[3] or 0) > 0 then
                local v, s = Plausible(p.each, ((x[3] or 0) + (x[4] or 0)) / 2, (x[6] or 0) * power)
                if v then
                    y = {}
                    for k, w in pairs(x) do y[k] = w end
                    y[3], y[4] = v, v
                    used, withSP = true, withSP or s
                end
            end
            tr[i] = y
        end
        e.tr = tr
    end
    if not used then return nil, "unparsed" end
    e.eff = eff
    e.textSP = withSP or nil
    return "game text"
end
Sim.ApplySpellText = ApplyText

-- /talod probe: each damage spell you know, the table's numbers next to the
-- game's text and what was read from it [VERIFY on Forever, every class:
-- that the text's numbers are the damage (not level-scaled twice, not with
-- your spell power), that the parser reads each one].
function Sim.SpellTextLines(setup)
    local out = {}
    if type(setup) ~= "table" or type(setup.spells) ~= "table" then return out end
    local c = Data()
    local keys = {}
    for key, e in pairs(setup.spells) do if Sim.IsDamageSpell(e) then keys[#keys + 1] = key end end
    table.sort(keys)
    out[1] = string.format("spell text [VERIFY]: %d damage spells, %s", #keys,
        setup.estimate and (Sim.APPROX .. " estimate") or "all read from the game's text")
    local function Values(e)
        local parts = {}
        for _, x in ipairs(e and e.eff or {}) do
            if x[1] == 2 or IsDotEffect(x) or WEAPON_EFFECT[x[1]] then
                parts[#parts + 1] = string.format("%s:%g-%g+%g/lvl %g", IsDotEffect(x) and "dot" or (x[1] == 2 and "hit" or "wpn"),
                    x[3] or 0, x[4] or 0, x[8] or 0, x[6] or 0)
            end
        end
        return table.concat(parts, " ")
    end
    for _, key in ipairs(keys) do
        local e = setup.spells[key]
        local gen
        for _, r in ipairs(c and c.spells and c.spells[setup.class] and c.spells[setup.class][key] or {}) do
            if r.id == e.id then gen = r end
        end
        local text, why = Sim.SpellText(e.id)
        if text and not e.text then why = "unparsed" end
        out[#out + 1] = string.format("  %s %d: table %s; used %s (%s%s); text: %s", key, e.id or 0, Values(gen), Values(e),
            e.text and "game text" or "generated", e.textSP and ", spell power taken off" or (not e.text and (", " .. (why or "no text")) or ""),
            text and text:sub(1, 160) or "none")
    end
    return out
end

-- Forever: a damage spell whose values the game's text did not give makes the
-- whole result an estimate (setup.estimate, the note starts with ≈); Era's
-- tables are the game's own numbers (checked against its text).
Sim.ESTIMATE_NOTE = Sim.APPROX .. " estimate: spell values from the data tables (the game's text did not read; the probe lists them)"
function Sim.MarkEstimate(setup)
    setup.estimate = nil
    if not ns.IS_FOREVER then return nil end
    for _, e in pairs(setup.spells or {}) do
        if not e.text and Sim.IsDamageSpell(e) then
            -- The note joins the run's result (Execute), not the setup: a setup is
            -- read on every gear change and most are never run.
            setup.estimate = true
            return true
        end
    end
    return nil
end

-- The best rank you know of each of a model's spells: { [key] = entry }
-- (entries copied with game-first cast time, cooldown, cost and, when the
-- game's text reads, its damage numbers), sources.
-- st (optional): a secret read with no readable client fallback sets
-- st.secret (CurrentSetup refuses the run: "?", never a guess).
-- sp (optional): the sheet's spell power per school (a text that holds it).
-- Base mana of a class at a level, and where it came from. Your own character: the game's maximum
-- mana less what Intellect gives (the first 20 points 1 mana each, every further point 15); a Forever
-- level-17 priest with 844 mana and 53 Intellect has 329, as the game's Arcane Shot cost (36 = 11 %)
-- shows. Otherwise SimData baseMana (levels 1-60, the Classic 1.12 values: 389 for that priest).
-- The client's own constants; the bare values (mana = 0, Intellect = 4) only where a client has no such
-- constant (both are those values on every client this addon runs on).
local function PowerMana() return (Enum and Enum.PowerType and Num(Enum.PowerType.Mana)) or 0 end
local function StatIntellect() return Num(rawget(_G, "LE_UNIT_STAT_INTELLECT")) or 4 end

-- Maximum mana your worn gear adds: the items' own "+N mana" (C_Item.GetItemStats on Forever, the
-- global GetItemStats elsewhere) and their "+N mana" enchants (SimData manaEnchants). nil (unknown)
-- when an equipped item, its mana stat or its enchant cannot be read: a secret, an item not loaded,
-- an enchant ID the client's table does not list (SimData enchantIds: ID ranges "a-b,c,..."). Never a guessed 0.
local function EnchantListed(ranges, id)
    if type(id) ~= "number" or type(ranges) ~= "string" then return false end
    for a, b in ranges:gmatch("(%d+)%-?(%d*)") do
        a = tonumber(a)
        if id < a then return false end
        if id <= (tonumber(b) or a) then return true end
    end
    return false
end
Sim.EnchantListed = EnchantListed

local function EquippedMana()
    local statsFn = (C_Item and C_Item.GetItemStats) or GetItemStats
    if type(GetInventoryItemLink) ~= "function" or type(statsFn) ~= "function" then return nil end
    local c = Data()
    local ench, known = c and c.manaEnchants or {}, c and c.enchantIds
    if type(known) ~= "string" then return nil end
    local total = 0
    for slot = 1, 19 do
        local ok, link = pcall(GetInventoryItemLink, "player", slot)
        if not ok or S.IsSecret(link) then return nil end
        if type(link) == "string" then
            local okS, stats = pcall(statsFn, link)
            if not okS or S.IsSecret(stats) or type(stats) ~= "table" then return nil end
            local mana = stats.ITEM_MOD_MANA_SHORT
            if S.IsSecret(mana) or (mana ~= nil and not Num(mana)) then return nil end
            total = total + (mana or 0)
            local e = link:match("item:%-?%d+:(%d+)")
            if e and e ~= "0" then
                if not EnchantListed(known, tonumber(e)) then return nil end
                total = total + (ench[tonumber(e)] or 0)
            end
        end
    end
    return total
end

local function GameBaseMana(class, level)
    if type(UnitPowerMax) ~= "function" or type(UnitStat) ~= "function" or type(UnitClass) ~= "function"
        or type(UnitLevel) ~= "function" then return nil end
    local ok, _, cls = pcall(UnitClass, "player")
    local okL, lvl = pcall(UnitLevel, "player")
    if not (ok and okL) or S.IsSecret(cls) or S.IsSecret(lvl) or cls ~= class or Num(lvl) ~= Num(level) then return nil end
    local okM, mana = pcall(UnitPowerMax, "player", PowerMana())
    local okI, _, int = pcall(UnitStat, "player", StatIntellect())
    if not (okM and okI) or S.IsSecret(mana) or S.IsSecret(int) or not Num(mana) or not Num(int) then return nil end
    -- Gear that adds maximum mana is no base mana: taken off; unreadable gear: not from the game.
    local gear = EquippedMana()
    if not gear then return nil end
    local base = mana - gear - min(20, int) - 15 * max(0, int - 20)
    return base > 0 and base or nil
end

function Sim.BaseMana(class, level)
    local game = GameBaseMana(class, level)
    if game then return game, "game" end
    local _, all = Data()
    local t = all and all.baseMana and all.baseMana[class]
    if not t or #t == 0 then return nil end
    local v = t[max(1, min(#t, floor(tonumber(level) or #t)))]
    if v and v > 0 then return v, "table" end
    return nil
end

-- Forever talent values come from the client's trait curves, which the game's talent text has not
-- confirmed yet (SimData `verify`): a setup that has any such talent lists them in its notes
-- ("talent values from the client's curve, to check: ..."). The gains' marks come from the rules
-- (Rules.TalentEntry: each such talent is a ranged rule; "±?" where a gain flips between its ends).
function Sim.NoteCurveTalents(setup)
    if not ns.IS_FOREVER or type(setup) ~= "table" or not setup.class then return end
    local c = Data()
    local list = c and c.talents and c.talents[setup.class]
    if not list then return end
    local seen, names = {}, {}
    for key, rank in pairs(setup.talents or {}) do
        local t = list[key]
        rank = tonumber(rank) or 0
        -- Only values the run takes from the curve: not a hand-table key (`handWins`: the Classic value
        -- is used), not a rank the game has confirmed.
        local firm = false
        for _, r in ipairs(t and t.confirmed and t.confirmed.ranks or {}) do if r == rank then firm = true end end
        if t and t.verify and t.values and not t.handWins and not firm and rank > 0 then
            local name = t.name or key
            if not seen[name] then seen[name] = true names[#names + 1] = name end
        end
    end
    if #names == 0 then return end
    table.sort(names)
    Sim.Note(setup, "talent values from the client's curve, to check: " .. table.concat(names, ", "))
end

-- What a run took from a stand-in instead of the game (setup.derived, a list of "what:source"):
-- "baseMana:table" when a spell's cost is a share of base mana taken from the Classic table
-- (a Forever level-17 priest's real base mana was 18 % below it). Read by the plan's rules
-- (EngineRules: "derived.baseMana", a guess carried by every gain of the run and saved with it).
function Sim.RecordDerived(setup)
    if type(setup) ~= "table" then return end
    for _, e in pairs(setup.spells or {}) do
        if type(e) == "table" and e.costFrom == "table" then
            setup.derived = setup.derived or {}
            for _, d in ipairs(setup.derived) do if d == "baseMana:table" then return end end
            setup.derived[#setup.derived + 1] = "baseMana:table"
            return
        end
    end
end

function Sim.ReadSpells(class, level, st, sp)
    local c = Data()
    local list = c and c.spells and c.spells[class]
    local out, sources = {}, {}
    local textApi = type((C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription) == "function"
    local function Secret()
        if st then st.secret = true end
    end
    for key, ranks in pairs(list or {}) do
        local pick, src
        for i = #ranks, 1, -1 do
            local known, s = Known(ranks[i].id, st)
            if s == "secret" then src = src or s
            elseif s then src = s end
            if known then pick = ranks[i] break end
        end
        if not pick and not src then
            -- No spellbook API: the best rank your level can know.
            for i = #ranks, 1, -1 do
                if (ranks[i].level or 0) <= level then pick = ranks[i] break end
            end
            src = "generated"
        end
        if pick then
            local e = {}
            for k, v in pairs(pick) do e[k] = v end
            e.source = src
            -- Cast time and cost as the game reports them now (talents included), the base cooldown.
            -- A secret answer falls back to the other client read (labelled
            -- e.castFrom); with none readable the run is refused.
            local castHidden = false
            local info, hidden = nil, false
            if C_Spell and C_Spell.GetSpellInfo then info, hidden = S.Call(C_Spell.GetSpellInfo, pick.id) end
            if type(info) == "table" and S.IsSecret(info.castTime) then hidden = true end
            if type(info) == "table" and Num(S.Value(info.castTime)) then
                e.cast, e.castGame = S.Value(info.castTime), true
            else
                castHidden = hidden
                if type(GetSpellInfo) == "function" then
                    local r = { pcall(GetSpellInfo, pick.id) }
                    local cast = r[1] and r[5] or nil
                    if S.IsSecret(cast) then castHidden = true
                    elseif Num(cast) then
                        e.cast, e.castGame = cast, true
                        if castHidden then e.castFrom = "game (GetSpellInfo)" end
                        castHidden = false
                    end
                end
            end
            if castHidden then Secret() end
            -- GetSpellBaseCooldown is the unmodified cooldown (talents NOT included):
            -- e.cd is the game's base and the models still apply cooldown talents.
            -- e.cdGame (a talent-aware cooldown) is set by no read today.
            if type(GetSpellBaseCooldown) == "function" then
                local ok, cd, gcd = pcall(GetSpellBaseCooldown, pick.id)
                if ok and (S.IsSecret(cd) or S.IsSecret(gcd)) then Secret()
                elseif ok then
                    if Num(cd) then e.cd, e.cdFrom = cd, "game (base)" end
                    if Num(gcd) then e.gcd = gcd end
                end
            end
            local costFn = (C_Spell and C_Spell.GetSpellPowerCost) or GetSpellPowerCost
            if type(costFn) == "function" then
                local costs, costHidden = S.Call(costFn, pick.id)
                local first = type(costs) == "table" and costs[1]
                if costHidden or S.IsSecret(first) or (type(first) == "table" and S.IsSecret(first.cost)) then
                    Secret()
                    first = nil
                end
                if type(first) == "table" and Num(S.Value(first.cost)) then
                    -- The game gives whole points (rage, not tenths).
                    e.cost = S.Value(first.cost) * (e.power == 1 and 10 or 1)
                    e.costGame = true
                end
            end
            -- A cost the client gives only as a share of base mana (SpellPower.PowerCostPct:
            -- Forever's Arcane Shot 11 %): when the game reported no cost, costPct x base mana
            -- at your level (SimData baseMana, CMaNGOS player_classlevelstats), labelled derived.
            -- Never left at the table's flat 0 (an unread cost is not a free spell).
            if not e.costGame and (e.costPct or 0) > 0 and (e.power or 0) == 0 then
                local base, from = Sim.BaseMana(class, level)
                if base then
                    e.cost = (e.cost or 0) + floor(e.costPct / 100 * base + 0.5)
                    e.costFrom = from              -- "game" / "table": where the base mana came from
                end
            end
            -- Damage numbers: the game's text first (a secret text is only
            -- unread here: the table's value stands, labelled an estimate).
            -- e.text: true when its numbers came from the text.
            if textApi and Sim.IsDamageSpell(e) and ApplyText(e, sp) then e.text = true end
            out[key] = e
            sources[key] = src
        end
    end
    return out, sources
end

---------------------------------------------------------------------------
-- The setup: your character as the simulator sees it
---------------------------------------------------------------------------
-- A setup from plain fields (tests, the planner): fills what is missing.
function Sim.BuildSetup(f)
    local s = f or {}
    s.level = s.level or 60
    s.stats = s.stats or {}
    local st = s.stats
    st.ap, st.crit, st.hit = st.ap or 0, st.crit or 0, st.hit or 0
    st.spell = st.spell or {}
    st.sp = st.sp or 0
    st.scrit, st.shit = st.scrit or 0, st.shit or 0
    st.haste = st.haste or 0
    s.skill = s.skill or {}
    s.skill.mh = s.skill.mh or s.level * 5
    s.skill.oh = s.skill.oh or s.level * 5
    s.skill.ranged = s.skill.ranged or s.level * 5
    s.target = s.target or {}
    local tg = s.target
    tg.level = tg.level or s.level
    tg.armor = tg.armor or Sim.TargetArmor(tg.level)
    tg.resist = tg.resist or {}
    s.talents = s.talents or {}
    s.tv = s.tv or {}
    s.spells = s.spells or {}
    s.procs = s.procs or {}
    s.items = s.items or {}
    s.links = s.links or {}
    s.sources = s.sources or {}
    s.length = s.length or 180
    if s.mh and s.oh and s.oh.speed then s.dw = true end
    if s.mh and s.mh.kind == "2h" then s.twoHand = true end
    for _, x in ipairs(extras) do if x.Build then x.Build(s) end end
    return s
end

-- Every percent that scales a stat point as it lands on the sheet, multiplied
-- together once (the game multiplies its percent stat modifiers):
--   1. the model's talents (StatMods: Divine Strength, Heart of the Wild ...);
--   2. racials (setup.statMul, SimSets: Expansive Mind +5 % Int, The Human
--      Spirit +5 / +10 % Spi);
--   3. percent buffs switched on for the run (setup.statPct, SimBuffs: Kings,
--      Spirit of Zandalar, a Darkmoon fortune).
-- AddStat multiplies by it; SubtractBuffs and SimBuffs divide a share that is
-- already on the sheet by it, so nothing is counted twice. `statMul.mana`
-- (mana from Intellect) is applied in CasterStat, not here.
local function StatMul(setup, key)
    local m = 1
    local mods = setup.model and setup.model.StatMods
    if mods then m = m * (mods(setup, key) or 1) end
    local r = setup.statMul and setup.statMul[key]
    if r then m = m * r end
    local p = setup.statPct and setup.statPct[key]
    if p then m = m * p end
    return m
end
Sim.StatMul = StatMul

-- Intellect and Spirit onto the sheet of every mana class (CLASS_STATS:
-- manaPerInt, intPerCrit60 scaled by level, spiRegen = mana per Spirit per
-- 2 s tick). The one place these are converted (AddStat, SubtractBuffs).
-- Casting regen keeps the share of your regen the game reported (talents
-- like Meditation let part of it run while casting).
local function CasterStat(setup, key, amount)
    local st, cs = setup.stats, setup.classStats or {}
    if key == "int" then
        if cs.manaPerInt and st.mana then
            st.mana = st.mana + amount * cs.manaPerInt * (setup.statMul and setup.statMul.mana or 1)
        end
        local per = setup.intPerCrit or (cs.intPerCrit60 and cs.intPerCrit60 * max(1, setup.level or 60) / 60)
        if per and per > 0 then
            local c = amount / per
            st.scrit = (st.scrit or 0) + c
            if st.scrits then for school in pairs(st.scrits) do st.scrits[school] = st.scrits[school] + c end end
        end
    elseif key == "spi" then
        if cs.spiRegen and st.regen then
            local add = amount * cs.spiRegen / 2
            local share = st.regen > 0 and (st.regenCast or 0) / st.regen or 0
            st.regen = st.regen + add
            st.regenCast = (st.regenCast or 0) + add * share
        end
    end
end

-- A copy of a notes list with one more line (the list itself unchanged).
function Sim.NotesWith(notes, text)
    local out = {}
    for _, n in ipairs(notes or {}) do
        if n == text then return notes end
        out[#out + 1] = n
    end
    out[#out + 1] = text
    return out
end

-- Adds a line to the notes a run shows (result.notes), once.
function Sim.Note(setup, text)
    setup.notes = setup.notes or {}
    for _, n in ipairs(setup.notes) do if n == text then return end end
    setup.notes[#setup.notes + 1] = text
end

-- A hand-built setup (the planner) without mana for a mana user: the models
-- run it with unlimited mana and the result says so.
Sim.MANA_UNKNOWN_NOTE = "mana unknown: the run assumes unlimited mana"

-- The note a run carries when an attack power buff's live value could not be
-- read (its caster's talents, e.g. Improved Battle Shout, may stay on the sheet).
Sim.BUFF_POINTS_NOTE = "a buff's live value was unreadable: its base value was taken off (its caster's talents may remain)"

-- The live first value of an aura you have (C_UnitAuras.GetPlayerAuraBySpellID
-- points[1]: the attack power of Battle Shout / Blessing of Might with the
-- caster's talents in it), or nil when the client has no such call, the aura
-- has no points or a value is secret (then the table's base is used).
local function AuraPoints(id)
    local fn = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn, id)
    if not ok or type(a) ~= "table" or not S.IsReadable(a) then return nil end
    local pts = a.points
    if type(pts) ~= "table" or not S.IsReadable(pts) then return nil end
    local v = pts[1]
    if S.IsSecret(v) or type(v) ~= "number" or v <= 0 then return nil end
    return v
end
Sim.AuraPoints = AuraPoints

-- Buffs you have that the simulator can name are taken out of your sheet;
-- any other buff labels the run "with your current buffs".
local INERT = {}   -- a known aura with nothing to take off (SubtractBuffs)
-- Might of Stormwind (Forever): the aura whose hidden answer leaves the sheet's speed a guess.
Sim.SPEED_BUFF = 460939
-- A buff the subtraction table does not hold may be one of the buff switches (SimBuffs:
-- consumables, world buffs): Sim.Buffs.AsBuff(id) gives it in the same shape, so it leaves the
-- sheet the same way. An aura with no effect where you are (Might of Stormwind inside a raid
-- instance) put nothing on the sheet: it is known, and nothing of it is taken off. A plain
-- function, not a closure per call (SubtractBuffs runs with every setup read).
local function BuffOf(table_, id)
    local b = table_[id]
    if b then return b end
    local B = Sim.Buffs
    b = B and B.AsBuff and B.AsBuff(id) or nil
    if b and B.Inert and B.Inert(id) then return INERT end
    return b
end
local function SubtractBuffs(setup, buffIds)
    local c = Data()
    local table_ = c and c.buffs or {}
    local cs = setup.classStats or {}
    local st = setup.stats
    local unknown, subtracted = 0, {}
    local pct = 0
    local pcts = {}
    for _, id in ipairs(buffIds) do
        local b = BuffOf(table_, id)
        if b and b.pct then pct = pct + b.pct end
        if b and b.pcts then
            for key, v in pairs(b.pcts) do pcts[key] = (pcts[key] or 1) * (1 + v / 100) end
        end
    end
    -- Everything leaves the sheet through Sim.AddStat, so the class hooks
    -- apply as they do for an item: talent multipliers (StatMods) and what
    -- only the class derives (OnStat: a hunter's ranged crit, no Agility AP
    -- out of Cat Form). `sheet` = the amount is already on the sheet with the
    -- talent multiplier in it (the percent buffs' share), so it is divided back.
    local function Primary(key, amount, sheet)
        if not st[key] or amount == 0 then return end
        if sheet then
            local m = StatMul(setup, key)
            if m > 0 then amount = amount / m end
        end
        Sim.AddStat(setup, key, -amount)
    end
    if pct > 0 or next(pcts) then
        for _, key in ipairs({ "str", "agi", "sta", "int", "spi" }) do
            local m = (1 + pct / 100) * (pcts[key] or 1)
            if st[key] and m ~= 1 then Primary(key, st[key] - st[key] / m, true) end
        end
    end
    -- model.BuffScale(setup, id) -> multiplier on the buff's flat values when your
    -- own talents make it bigger than the table's base (a warrior's Improved
    -- Battle Shout on the shout it casts), so what leaves the sheet is what the
    -- model puts back.
    -- An attack power buff (Battle Shout, Blessing of Might) carries its
    -- caster's talents: the live aura's value wins for every class; unread ->
    -- the model's own scale (a warrior's own shout) or the base, noted.
    local scale = setup.model and setup.model.BuffScale
    for _, id in ipairs(buffIds) do
        local b = BuffOf(table_, id)
        if b then
            subtracted[#subtracted + 1] = id
            local m = scale and scale(setup, id) or 1
            local apOnly = b.ap and b.ap > 0
            if apOnly then
                for k, v in pairs(b) do
                    if k ~= "ap" and k ~= "rap" and k ~= "model" and type(v) ~= "nil" then apOnly = false end
                end
            end
            if apOnly then
                local live = AuraPoints(id)
                if live then
                    m = live / b.ap
                elseif not scale then
                    Sim.Note(setup, Sim.BUFF_POINTS_NOTE)
                end
            end
            for _, key in ipairs({ "str", "agi", "sta", "int", "spi" }) do
                if b[key] then Primary(key, b[key] * m) end
                if b.all then Primary(key, b.all * m) end
            end
            if b.ap then Sim.AddStat(setup, "ap", -b.ap * m) end
            if b.rap then Sim.AddStat(setup, "rap", -b.rap * m) end
            if b.crit then Sim.AddStat(setup, "crit", -b.crit * m) end
            if b.spell then Sim.AddStat(setup, "sp", -b.spell * m) end
            if b.haste then st.haste = (1 + st.haste / 100) / (1 + b.haste / 100) * 100 - 100 end
            -- Cast speed the sheet's cast times hold (the game's cast times): taken off the same way.
            if b.castHaste then st.castHaste = (1 + (st.castHaste or 0) / 100) / (1 + b.castHaste / 100) * 100 - 100 end
            if b.scrit then Sim.AddStat(setup, "scrit", -b.scrit) end
            for school, v in pairs(b.spells or {}) do
                st.spell[school] = (st.spell[school] or st.sp or 0) - v
            end
            for school, v in pairs(b.scrits or {}) do
                if st.scrits and st.scrits[school] then st.scrits[school] = st.scrits[school] - v end
            end
            if b.mana and st.mana then st.mana = max(0, st.mana - b.mana) end
            if b.mp5 and st.regen then
                -- The game's regen holds the mana per 5 s (it runs while casting too).
                st.regen = max(0, st.regen - b.mp5 / 5)
                st.regenCast = max(0, (st.regenCast or 0) - b.mp5 / 5)
            end
        else
            unknown = unknown + 1
        end
    end
    setup.buffs = { subtracted = subtracted, unknown = unknown,
        label = unknown > 0 and "with your current buffs" or nil }
end

-- Crit per Agility below 60 scales with level [VERIFY]: hand table at 60.
local function AgiPerCrit(cs, level)
    if not cs or not cs.agiPerCrit60 then return nil end
    return cs.agiPerCrit60 * max(1, level) / 60
end

local function ActiveBuffIds()
    local ids = {}
    if not ns.Conditions then return ids end
    local text = ns.Conditions.ReadBuffs()
    for id in tostring(text or ""):gmatch("(%d+)") do ids[#ids + 1] = tonumber(id) end
    return ids
end

local function Hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 2147483647 end
    return string.format("%08x", h)
end

-- The fingerprint of a setup: items + enchants + talents + level + spec, and
-- the run's options (target level above yours, front / behind, fight length,
-- temporary weapon enchants), so results for different options never share
-- a record (the model version is kept with each result, see the header).
function Sim.SetupPrint(setup)
    local tg = setup.target or {}
    local te = setup.tempEnchants or {}
    local parts = { setup.class or "?", tostring(setup.level), setup.spec or "?",
        "t" .. tostring((tg.level or setup.level or 0) - (setup.level or 0)) .. (tg.front and "f" or "b")
            .. (tg.player and "p" or "") .. ":" .. tostring(setup.length or 180),
        "te" .. tostring(te.mh or 0) .. ":" .. tostring(te.oh or 0), "v" .. tostring(setup.variant or "") }
    for slot = 1, 19 do
        local id = setup.items[slot]
        if id then parts[#parts + 1] = slot .. ":" .. id .. ":" .. tostring(setup.enchants and setup.enchants[slot] or 0) end
    end
    local keys = {}
    for k, r in pairs(setup.talents or {}) do if r > 0 then keys[#keys + 1] = k .. "=" .. r end end
    table.sort(keys)
    parts[#parts + 1] = table.concat(keys, ",")
    -- The buff preset and its switches (none: nothing added, the same prints as before).
    if setup.mods and setup.mods.print then parts[#parts + 1] = "m" .. setup.mods.print end
    -- A weapon skill read from the skill lines (it rises as you level it: a new print).
    if setup.sources and setup.sources.skill == "game (skill lines)" and setup.skill then
        parts[#parts + 1] = "sk" .. tostring(setup.skill.mh) .. ":" .. tostring(setup.skill.oh)
    end
    return Hash(table.concat(parts, "|"))
end

-- Your character now, or nil + reason: "combat" (refused in combat),
-- "secret" (the game hides a value: "?"), "model" (no model for your class),
-- "spec" (which spec?), "unreadable" (the game gave no stats).
-- opts: targetOffset (0-3), length (s), spec (override), front (attack from the front).
function Sim.CurrentSetup(opts)
    opts = opts or {}
    if (InCombatLockdown and InCombatLockdown()) or ns.InCombat() then return nil, "combat" end
    local st = {}
    local _, class = Read(st, 2, UnitClass, "player")
    local level = Num((Read(st, 1, UnitLevel, "player")))
    if st.secret then return nil, "secret" end
    local model = Sim.ModelFor(class)
    if not model then return nil, "model" end
    if not level then return nil, "unreadable" end
    local _, all = Data()
    local cs = all and all.classStats and all.classStats[class] or {}
    local setup = { class = class, level = level, model = model, classStats = cs, sources = {} }
    local src = setup.sources
    -- Stats (game).
    local stats = {}
    for i, key in ipairs({ "str", "agi", "sta", "int", "spi" }) do
        local _, eff = Read(st, 2, UnitStat, "player", i)
        stats[key] = Num(eff)
    end
    local ap, pos, neg = Read(st, 3, UnitAttackPower, "player")
    stats.ap = Num(ap) and (ap + (Num(pos) or 0) + (Num(neg) or 0)) or nil
    local rap, rpos, rneg = Read(st, 3, UnitRangedAttackPower, "player")
    stats.rap = Num(rap) and (rap + (Num(rpos) or 0) + (Num(rneg) or 0)) or nil
    stats.crit = Num((Read(st, 1, GetCritChance)))
    -- Hit, spell power, spell crit, spell hit: a getter that is missing, fails
    -- or answers nothing is "unknown", never 0 (refused below when the model
    -- uses it).
    local unread = {}
    local okHit, hit = ReadOk(st, 1, GetHitModifier)
    if not okHit or Num(hit) == nil then unread.hit = true end
    stats.hit = Num(hit) or 0
    stats.spell, stats.scrits = {}, {}
    stats.sp, stats.scrit = 0, 0
    for school = 2, 7 do
        local okD, d = ReadOk(st, 1, GetSpellBonusDamage, school)
        local okC, c = ReadOk(st, 1, GetSpellCritChance, school)
        d, c = Num(d), Num(c)
        if not okD or not d then unread.sp = true end
        if not okC or not c then unread.scrit = true end
        stats.spell[school] = d or 0
        stats.scrits[school] = c or 0
        if d and d > stats.sp then stats.sp = d end
        if c and c > stats.scrit then stats.scrit = c end
    end
    local okShit, shit = ReadOk(st, 1, GetSpellHitModifier)
    if not okShit or Num(shit) == nil then unread.shit = true end
    stats.shit = Num(shit) or 0
    for _, k in ipairs({ "hit", "sp", "scrit", "shit" }) do src[k] = unread[k] and "unknown" or "game" end
    local ptype = Num((Read(st, 1, UnitPowerType, "player")))
    if ptype == 0 then
        stats.mana = Num((Read(st, 1, UnitPowerMax, "player", 0)))
        local base, casting = Read(st, 2, GetManaRegen)
        stats.regen, stats.regenCast = Num(base), Num(casting)
        -- A mana user whose mana the game did not give: refused, never 0 or unlimited.
        if not st.secret and not stats.mana then return nil, "unreadable" end
    elseif ptype == nil and not st.secret and cs.manaPerInt then
        return nil, "unreadable"                     -- a mana class whose power type is unknown
    end
    stats.haste = 0
    if st.secret then return nil, "secret" end
    if not (stats.ap and stats.crit and stats.str) then return nil, "unreadable" end
    src.stats = "game"
    setup.stats = stats
    setup.agiPerCrit = AgiPerCrit(cs, level)
    if cs.intPerCrit60 then setup.intPerCrit = cs.intPerCrit60 * max(1, level) / 60 end
    -- Weapons: damage from the sheet (game), the weapon's own numbers worked back from it.
    local mhSpeed, ohSpeed = Read(st, 2, UnitAttackSpeed, "player")
    local lo, hi, olo, ohi, dpos, dneg, pct = Read(st, 7, UnitDamage, "player")
    if st.secret then return nil, "secret" end
    setup.items, setup.enchants, setup.links = {}, {}, {}
    for slot = 1, 19 do
        local link = Read(st, 1, GetInventoryItemLink, "player", slot)
        if type(link) == "string" then
            setup.links[slot] = link
            setup.items[slot] = ItemIdOf(link)
            setup.enchants[slot] = EnchantOf(link)
        end
    end
    pct = Num(pct) or 1
    if pct <= 0 then pct = 1 end
    local flat = (Num(dpos) or 0) + (Num(dneg) or 0)
    local function Weapon(slot, dlo, dhi, speed, factor)
        local link = setup.links[slot]
        if not link or not Num(dlo) or not Num(dhi) or not Num(speed) or speed <= 0 then return nil end
        local kind, wtype, _, subclass = Sim.WeaponKind(link)
        if not kind or kind == "shield" or kind == "ranged" or kind == "fishing" then return nil end
        local item, iwhy = Sim.ItemStats(setup.items[slot], link)
        local base = item and item.weapon and item.weapon.speed or speed
        local apPart = stats.ap / 14 * base
        local w = { kind = kind, type = wtype, speed = base, id = setup.items[slot], skillName = Sim.SKILL_BY_SUBCLASS[subclass],
            min = max(1, dlo / pct / factor - apPart - flat), max = max(1, dhi / pct / factor - apPart - flat) }
        if item and item.weapon then
            w.min, w.max, w.source = item.weapon.min, item.weapon.max, "game"
        else
            -- The sheet (UnitDamage) is the client fallback; labelled when the item's own numbers were secret.
            w.source = iwhy == "secret" and "game (sheet, item secret)" or "game (sheet)"
        end
        -- Haste on your sheet: the sheet's speed against the weapon's own.
        if base > 0 and speed > 0 then w.haste = base / speed end
        return w
    end
    setup.mh = Weapon(16, lo, hi, mhSpeed, 1)
    if Num(ohSpeed) and Num(olo) then setup.oh = Weapon(17, olo, ohi, ohSpeed, 0.5) end
    if setup.mh and setup.mh.haste and setup.mh.haste > 1.0001 then stats.haste = (setup.mh.haste - 1) * 100 end
    -- Weapon skill (game where the client has it, else level x 5).
    local mb, mm, ob, om = Read(st, 4, UnitAttackBothHands, "player")
    setup.skill = {}
    if Num(mb) then
        setup.skill.mh, setup.skill.oh = mb + (Num(mm) or 0), (Num(ob) or mb) + (Num(om) or 0)
        src.skill = "game"
    else
        src.skill = "level"
    end
    if st.secret then return nil, "secret" end
    -- Skill per weapon type, for a weapon of another type in WithItem: the
    -- skill lines (Skills.ReadLines: rank + modifier), the sheet's numbers for
    -- the weapons you hold (racials and items included) winning.
    local skills = {}
    if ns.Skills and ns.Skills.ReadLines then
        local okL, lines, collapsed, ids = pcall(ns.Skills.ReadLines)
        if okL and type(lines) == "table" then
            -- Every line listed (no collapsed header, no weapon line with a hidden rank): a weapon
            -- line not among them is not learned (SkillAtMax's "unlearned"); else it is unknown.
            local full = type(collapsed) == "table" and next(collapsed) == nil
            for name, line in pairs(lines) do
                -- By the line's id where the client gives one, else by the English name.
                local key
                local id = type(ids) == "table" and ids[name]
                if Num(id) then key = Sim.SKILL_LINE_IDS[id]
                elseif SKILL_NAMES[name] then key = name end
                if key and type(line) == "table" and Num(line.rank) then
                    skills[key] = line.rank + (Num(line.mod) or 0)
                elseif key then
                    full = false
                end
            end
            setup.skillLinesFull = full or nil
        end
    end
    if src.skill == "game" then
        if setup.mh and setup.mh.skillName then skills[setup.mh.skillName] = setup.skill.mh end
        if setup.oh and setup.oh.skillName then skills[setup.oh.skillName] = setup.skill.oh end
    else
        -- No sheet numbers (Forever has no UnitAttackBothHands): the skill lines of the weapons you
        -- hold (C_SkillInfo, count first then 1..count: Skills.ReadLines), rank + modifier. A line
        -- not listed (a collapsed header hides its children, or no such line) is not read: that
        -- hand stays assumed maxed (level x 5) and the source says so.
        local mhLine = setup.mh and setup.mh.skillName and skills[setup.mh.skillName]
        local ohLine = setup.oh and setup.oh.skillName and skills[setup.oh.skillName]
        if mhLine and (not setup.oh or ohLine) then
            setup.skill.mh = mhLine
            setup.skill.oh = ohLine or mhLine
            src.skill = "game (skill lines)"
        elseif ns.IS_FOREVER and setup.mh then
            -- Not found: the skill is unknown; the run takes the maximum and lists that it assumes it
            -- (derived.weaponSkill, with every gain's assumptions).
            setup.derived = setup.derived or {}
            setup.derived[#setup.derived + 1] = "weaponSkill:assumed"
        end
    end
    setup.weaponSkills = skills
    -- No skill on the sheet (Forever has no UnitAttackBothHands): a weapon you hold takes its own
    -- type's skill line when the client gives one (that hand is read, not assumed); else it stays
    -- at level x 5 (the most it can be). Which hands were read: SkillReadBits, below (worked out
    -- from the weapons and their skill lines when asked: the setup keeps no field for it).
    if src.skill == "level" then
        local w = setup.mh
        local v = w and w.skillName and skills[w.skillName]
        if v then setup.skill.mh = v end
        w = setup.oh
        v = w and w.skillName and skills[w.skillName]
        if v then setup.skill.oh = v end
    end
    -- Talents and spells (game first).
    setup.talents, setup.tv, src.talents = Sim.ReadTalents(class, st)
    setup.spells, src.spells = Sim.ReadSpells(class, level, st, stats.spell)
    if st.secret then return nil, "secret" end
    Sim.MarkEstimate(setup)
    -- Target.
    -- Target: the options' level, else by context (boss level in a dungeon or raid; Sim.TargetOf).
    local off, known = Sim.TargetOf(opts)
    setup.target = { level = level + off, front = opts.front and true or false, resist = {} }
    if not known then setup.targetUnknown = true end
    setup.target.armor = Sim.TargetArmor(setup.target.level)
    src.armor = "generated"
    setup.length = opts.length or 180
    -- Temporary weapon enchants (imbues, poisons, oils): game (GetWeaponEnchantInfo), enchant IDs.
    setup.tempEnchants = {}
    if type(GetWeaponEnchantInfo) == "function" then
        local hasMH, _, _, mhId, hasOH, _, _, ohId = Read(st, 8, GetWeaponEnchantInfo)
        if hasMH and Num(mhId) then setup.tempEnchants.mh = mhId end
        if hasOH and Num(ohId) then setup.tempEnchants.oh = ohId end
        if st.secret then return nil, "secret" end
    end
    -- Procs and imbues you wear: enchants on weapons, items with a known proc.
    local c = Data()
    setup.procs = {}
    for hand, e in pairs(setup.tempEnchants) do
        if c and c.procs and c.procs["e" .. e] then setup.procs[#setup.procs + 1] = { key = "e" .. e, hand = hand } end
    end
    for slot, id in pairs(setup.items) do
        local e = setup.enchants[slot]
        local hand = slot == 16 and "mh" or slot == 17 and "oh" or nil
        if e and hand and c and c.procs and c.procs["e" .. e] then setup.procs[#setup.procs + 1] = { key = "e" .. e, hand = hand } end
        if c and c.procs and c.procs["i" .. id] then setup.procs[#setup.procs + 1] = { key = "i" .. id, hand = hand } end
    end
    -- What only one class needs from the game (a ranged weapon, a pet, a
    -- shapeshift form): model.ReadGame(setup, read) with read(n, fn, ...) = up
    -- to n returns through ns.Secret (Sim.Reader). A secret value refuses the
    -- run ("secret"); the hook may refuse too: return false, why.
    if model.ReadGame then
        local ok, why = model.ReadGame(setup, Sim.Reader(st))
        if st.secret then return nil, "secret" end
        if ok == false then return nil, why or "unreadable" end
    end
    for _, x in ipairs(extras) do
        if x.ReadGame then
            local ok, why = x.ReadGame(setup, Sim.Reader(st))
            if st.secret then return nil, "secret" end
            if ok == false then return nil, why or "unreadable" end
        end
    end
    Sim.BuildSetup(setup)
    -- Buff switches (SimBuffs, opts.mods): "none" (the default) and every
    -- preset but "current" take your buffs off first; "current" keeps what
    -- the game reports.
    local mods = Sim.Buffs and Sim.Buffs.Normalize(opts.mods)
    if mods then
        local fac = Read(st, 1, UnitFactionGroup, "player")
        if st.secret then return nil, "secret" end
        setup.faction = type(fac) == "string" and fac or nil
    end
    if mods and mods.preset == "current" then
        Sim.Buffs.KeepCurrent(setup, ActiveBuffIds())
    else
        SubtractBuffs(setup, ActiveBuffIds())
    end
    -- Might of Stormwind's 15 % haste is on the sheet while it is up (taken off above, kept once
    -- under "current"); a hidden answer for it (your own aura by its spell id) leaves the speed a guess
    -- (derived.speedBuff: its other end is played, EndPlan). Inside a raid instance it does nothing.
    if ns.IS_FOREVER and C_UnitAuras and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function"
        and not (Sim.Buffs and Sim.Buffs.InRaid and Sim.Buffs.InRaid()) then
        local okA, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, Sim.SPEED_BUFF)
        if not okA or (aura ~= nil and not S.IsReadable(aura)) then
            setup.derived = setup.derived or {}
            setup.derived[#setup.derived + 1] = "speedBuff:hidden"
        end
    end
    -- Spec: your talents decide; an override wins; "which spec?" when unclear.
    local spec, ambiguous = model.Spec(setup)
    if opts.spec and model.specs[opts.spec] then spec, ambiguous = opts.spec, false end
    if not spec then return nil, "spec" end
    setup.spec, setup.ambiguous = spec, ambiguous
    if Sim.MissingWeapon(setup) then return nil, "nomh" end
    -- An unreadable getter the model needs refuses the run (its weight stats name what it uses).
    local need = model.weightStats
    if type(need) == "function" then
        local okN, list = pcall(need, setup)
        need = okN and list or nil
    end
    for _, stat in ipairs(type(need) == "table" and need or {}) do
        local key = (stat == "int" and "scrit") or stat
        if unread[key] then return nil, "unreadable" end
    end
    -- A pinned rotation ("Played as") the model does not list for this setup is dropped (D-2022).
    setup.variant = Sim.HasVariant(setup, opts.variant) and opts.variant or nil
    if mods then Sim.Buffs.Apply(setup, mods) end
    setup.fp = Sim.SetupPrint(setup)
    return setup
end

---------------------------------------------------------------------------
-- Changing a setup: an item in a slot, a stat
---------------------------------------------------------------------------
local function Copy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = (type(v) == "table" and k ~= "model" and k ~= "classStats") and Copy(v) or v end
    return o
end
Sim.Copy = Copy

-- A weapon of another type than the one you hold is counted at its skill line's maximum (your
-- level x 5), never at a lower skill and never "?". When your skill on that line is lower
-- ("low"), the line is not learned ("unlearned": every line was listed and it was not among
-- them) or it could not be read ("unknown"), the gain is marked: one flag word
-- "wsk=<state>/<weapon subclass>/<maximum>/<your skill or empty>" (Sim.SkillMark reads it back),
-- and the run lists the assumption (derived.skillAtMax). At or above the maximum: as read, no mark.
local function SkillAtMax(setup, s, skillName, subclass)
    local v = setup.weaponSkills and skillName and setup.weaponSkills[skillName]
    local cap = Num(s.level) and s.level * 5
    if not cap or not skillName then
        if not v and cap and setup.sources and setup.sources.skill == "level" then v = cap end
        return v
    end
    if v and v >= cap then return v end
    local state = v and "low" or (setup.skillLinesFull and "unlearned") or "unknown"
    s.gainFlags = (s.gainFlags and (s.gainFlags .. ";") or "") .. "wsk=" .. state .. "/" .. tostring(subclass) .. "/" .. cap
        .. "/" .. (v and tostring(v) or "")
    s.derived = s.derived or {}
    local listed = false
    for _, d in ipairs(s.derived) do if d == "skillAtMax:assumed" then listed = true end end
    if not listed then s.derived[#s.derived + 1] = "skillAtMax:assumed" end
    return cap
end

-- A gain's weapon skill mark from its flags (SkillAtMax): state ("low", "unlearned", "unknown"),
-- the skill line's name, the maximum it was counted at, and your skill (nil unless "low"); nil
-- when the gain has none. Read once per flags string (kept), so a gain read allocates nothing.
local skillMarks = {}   -- flags -> { state, line, max, real } or false
local function SkillMarkOf(flags)
    local m = skillMarks[flags]
    if m == nil then
        m = false
        local state, sub, cap, real = flags:match("wsk=(%a+)/(%-?%d+)/(%d+)/(%d*)")
        local line = sub and Sim.SKILL_BY_SUBCLASS[tonumber(sub)]
        if line and (state == "low" or state == "unlearned" or state == "unknown") then
            m = { state, line, tonumber(cap), tonumber(real) }
        end
        skillMarks[flags] = m
    end
    return m
end
function Sim.SkillMark(flags)
    if type(flags) ~= "string" or not flags:find("wsk=", 1, true) then return nil end
    local m = SkillMarkOf(flags)
    if not m then return nil end
    return m[1], m[2], m[3], m[4]
end

-- Moves `amount` of a stat onto a setup, with the class's conversions.
-- The engine converts every class the same way from CLASS_STATS: Strength /
-- Agility -> attack power, ranged attack power, melee crit; Intellect / Spirit
-- -> mana, spell crit, regen (CasterStat: the only place they are converted,
-- so a model must not convert them again).
-- Model hooks (optional):
--   StatMods(setup, key) -> multiplier for a stat a talent scales before it
--     lands (Divine Strength, Lightning Reflexes, Heart of the Wild); the "ap"
--     multiplier (Deadliness) also scales the AP from Strength and Agility.
--   OnStat(setup, key, amount) after the engine's conversions, with the scaled
--     amount: what only the class derives (ranged crit, no Agility AP out of form).
local SKILL_HANDS = { "mh", "oh", "ranged" }
function Sim.AddStat(setup, key, amount)
    local st, cs = setup.stats, setup.classStats or {}
    if not amount or amount == 0 then return end
    local model = setup.model
    local mods = model and model.StatMods
    local apMul = 1
    -- The one stat-multiplier path (StatMul): talents, racials, percent buffs.
    amount = amount * StatMul(setup, key)
    if mods then
        apMul = mods(setup, "ap") or 1
        if key == "ap" then apMul = 1 end                 -- already scaled above
    end
    if key == "str" then
        st.str = (st.str or 0) + amount
        st.ap = st.ap + amount * (cs.apPerStr or 0) * apMul
        -- Base attack power (UnitAttackPower's first return) follows Strength / Agility.
        if st.apBase then st.apBase = st.apBase + amount * (cs.apPerStr or 0) * apMul end
    elseif key == "agi" then
        st.agi = (st.agi or 0) + amount
        st.ap = st.ap + amount * (cs.apPerAgi or 0) * apMul
        if st.apBase then st.apBase = st.apBase + amount * (cs.apPerAgi or 0) * apMul end
        st.rap = (st.rap or 0) + amount * (cs.rapPerAgi or 0)
        if setup.agiPerCrit and setup.agiPerCrit > 0 then st.crit = st.crit + amount / setup.agiPerCrit end
    elseif key == "sp" then
        st.sp = st.sp + amount
        for school = 2, 7 do st.spell[school] = (st.spell[school] or 0) + amount end
    elseif key == "scrit" then
        st.scrit = (st.scrit or 0) + amount
        if st.scrits then for school in pairs(st.scrits) do st.scrits[school] = st.scrits[school] + amount end end
    elseif key == "int" or key == "spi" then
        st[key] = (st[key] or 0) + amount
        CasterStat(setup, key, amount)
    elseif key == "skill" then
        setup.skill.mh, setup.skill.oh = setup.skill.mh + amount, setup.skill.oh + amount
    elseif key:find("^sp%d$") then
        -- One school's spell power (an item's "+20 Fire damage"): that school only.
        local school = tonumber(key:sub(3))
        st.spell[school] = (st.spell[school] or 0) + amount
    elseif key:find("^skill:") then
        -- One weapon skill ("Increased Swords +7"): the hands holding that type, and the
        -- type's entry in your skills (a swap to such a weapon reads it there).
        local name = key:sub(7)
        for _, hand in ipairs(SKILL_HANDS) do
            local w = hand == "ranged" and setup.ranged or setup[hand]
            local wname = w and w.skillName
            if hand == "ranged" and w and not wname then
                local _, _, _, sub = Sim.WeaponKind(setup.items and setup.items[18])
                wname = Sim.SKILL_BY_SUBCLASS[sub]
            end
            if wname == name and setup.skill[hand] then setup.skill[hand] = setup.skill[hand] + amount end
        end
        if setup.weaponSkills and setup.weaponSkills[name] then
            setup.weaponSkills[name] = setup.weaponSkills[name] + amount
        end
    elseif key == "haste" then
        st.haste = st.haste + amount
    elseif key == "dps" then
        -- Weapon DPS steps are applied with the weapon itself.
        return
    else
        st[key] = (st[key] or 0) + amount
    end
    if model and model.OnStat then model.OnStat(setup, key, amount) end
end

-- An item's stats (Sim's short keys) onto a setup (sign 1) or off it (-1). Hit and crit go
-- through Rules.HitCrit: on a client with one hit stat an item's hit is also spell hit (and its
-- spell hit melee hit), an item listing both keys counts once; its hit is rating (Forever: 10 to a
-- percent) unless `pct` (a weight's step, in percent). The rules read are kept on the setup
-- (setup.rules) and reach the run's plan (Prepare).
local HIT_KEYS = { hit = true, shit = true, crit = true, scrit = true, hitRating = true, critRating = true,
    spellHitRating = true, spellCritRating = true }
function Sim.AddStats(setup, stats, sign, pct)
    sign = sign or 1
    local any = false
    for k, v in pairs(stats) do
        if type(v) == "number" then
            if HIT_KEYS[k] then any = true else Sim.AddStat(setup, k, v * sign) end
        end
    end
    if not any then return end
    -- pct: the hit is already in percent (a weight's step); else an item's (rating).
    local h, sh, c, sc = Rules.HitCrit(stats, nil, not pct)
    Sim.AddStat(setup, "hit", h * sign)
    Sim.AddStat(setup, "shit", sh * sign)
    Sim.AddStat(setup, "crit", c * sign)
    Sim.AddStat(setup, "scrit", sc * sign)
    local used = setup.rules
    if not used then used = {} setup.rules = used end
    if (stats.hit or stats.shit or stats.hitRating or stats.spellHitRating) and not used["stats.unifiedHit"] then
        used["stats.unifiedHit"] = true used[#used + 1] = "stats.unifiedHit"
        if not pct then used[#used + 1] = "stats.hitRatingPerPct" end
    end
    if (stats.crit or stats.scrit or stats.critRating or stats.spellCritRating) and not used["stats.unifiedCrit"] then
        used["stats.unifiedCrit"] = true used[#used + 1] = "stats.unifiedCrit"
        if not pct then
            used[#used + 1] = "stats.critRatingPerPct" used["stats.critRatingPerPct"] = true
            if stats.scrit or stats.spellCritRating then
                used[#used + 1] = "stats.spellCritRatingPerPct" used["stats.spellCritRatingPerPct"] = true
            end
        end
    end
end

local SLOT_HAND = { [16] = "mh", [17] = "oh", [18] = "ranged" }

-- The setup with `itemId` in `slot` (Gear slot numbers), or nil + why:
-- "loading" (the item's stats are not known yet), "weapon" (a weapon's
-- damage is unreadable), "slot" (it cannot go there with what you wear).
-- "secret" (the game hid one of its values: "?").
function Sim.WithItem(setup, itemId, slot)
    local new, nwhy = Sim.ItemStats(itemId, nil, true)
    if not new then return nil, nwhy or "loading" end
    local s = Copy(setup)
    s.model, s.classStats = setup.model, setup.classStats
    -- The flags say what this swap changed: none carried over from the setup it starts from.
    s.gainFlags = nil
    local oldPartial = false
    local function Remove(sl)
        local id = s.items[sl]
        if not id then return true end
        local old, why = Sim.ItemStats(id, setup.links and setup.links[sl], true)
        if not old then return false, why end
        if old.partial then oldPartial = true end
        Sim.AddStats(s, old, -1)
        return true
    end
    -- Procs follow the items: the one leaving takes its proc (and, from a
    -- weapon slot, its enchant's proc) with it; the new one brings its own.
    s.procs = s.procs or {}
    local enchantLeft   -- a weapon's proc enchant that leaves with it (said on the gain)
    local function DropProcs(sl)
        local procs, id = s.procs, setup.items[sl]
        local ench = setup.enchants and setup.enchants[sl]
        local h = sl == 16 and "mh" or sl == 17 and "oh" or nil
        for i = #procs, 1, -1 do
            local p = procs[i]
            -- A weapon slot's item proc is that hand's (two copies of one proc
            -- weapon: each hand keeps its own); other slots match the item alone.
            if (id and p.key == "i" .. id and (not h or p.hand == nil or p.hand == h))
                or (h and ench and p.key == "e" .. ench and p.hand == h) then
                if p.key ~= "i" .. tostring(id) then enchantLeft = true end
                table.remove(procs, i)
            end
        end
    end
    local okRemove, rwhy = Remove(slot)
    if not okRemove then return nil, rwhy or "loading" end
    DropProcs(slot)
    local rateGuess
    do
        local c = Data()
        local p = c and c.procs and c.procs["i" .. itemId]
        if p then
            s.procs[#s.procs + 1] = { key = "i" .. itemId, hand = slot == 16 and "mh" or slot == 17 and "oh" or nil }
            -- Forever: a rate the client does not hold (Classic data, a guide, by hand) is counted and
            -- the gain says so.
            rateGuess = ns.IS_FOREVER and p.src ~= "client"
        end
    end
    Sim.AddStats(s, new, 1)
    s.items[slot] = itemId
    if s.links then s.links[slot] = nil end
    if s.enchants then s.enchants[slot] = nil end
    local hand = SLOT_HAND[slot]
    if hand == "ranged" then
        -- The ranged slot: a bow, gun, crossbow or thrown weapon keeps your
        -- ammunition and quiver haste; anything else only moves stats.
        local kind, wtype, _, subclass = Sim.WeaponKind(itemId)
        if kind == "ranged" and setup.ranged then
            if not new.weapon then return nil, "weapon" end
            local old = setup.ranged
            s.ranged = { kind = "ranged", type = wtype, min = new.weapon.min, max = new.weapon.max,
                speed = new.weapon.speed, id = itemId, haste = old.haste or 1, ammo = old.ammo or 0, source = "item" }
            -- Ranged skill is per weapon type too (a Troll's bow skill, a Dwarf's gun
            -- skill are in the game's numbers for that type only): another type
            -- is counted at its line's maximum, a lower, unlearned or unread skill
            -- marking the gain (SkillAtMax).
            local skillName = Sim.SKILL_BY_SUBCLASS[subclass]
            local _, _, _, wornSub = Sim.WeaponKind(setup.items and setup.items[18])
            local worn = Sim.SKILL_BY_SUBCLASS[wornSub]
            if setup.weaponSkills and worn and skillName ~= worn then
                local v = SkillAtMax(setup, s, skillName, subclass)
                if not v then return nil, "skill" end
                s.skill.ranged = v
            end
        end
    elseif hand then
        local kind, wtype, _, subclass = Sim.WeaponKind(itemId)
        if kind == "shield" or not kind then
            if hand == "mh" then return nil, "slot" end
            s.oh, s.dw = nil, false
        elseif kind == "fishing" then
            -- Two-handed and no weapon to a model: the main hand empties ("nomh" below
            -- for a model that swings one), the off hand comes off.
            if hand ~= "mh" then return nil, "slot" end
            if s.items[17] then
                local ok17, why17 = Remove(17)
                if not ok17 then return nil, why17 or "loading" end
                DropProcs(17)
                s.items[17] = nil
                if s.enchants then s.enchants[17] = nil end
            end
            s.mh, s.oh, s.dw, s.twoHand = nil, nil, false, false
        else
            if not new.weapon then return nil, "weapon" end
            if hand == "oh" and (kind == "2h" or (setup.mh and setup.mh.kind == "2h")) then return nil, "slot" end
            local haste = setup[hand] and setup[hand].haste or 1
            local skillName = Sim.SKILL_BY_SUBCLASS[subclass]
            s[hand] = { kind = kind, type = wtype, min = new.weapon.min, max = new.weapon.max, speed = new.weapon.speed,
                id = itemId, haste = haste, source = "item", skillName = skillName }
            -- Weapon skill is per weapon type: another type is counted at its line's
            -- maximum, a lower, unlearned or unread skill marking the gain (SkillAtMax).
            local worn = setup[hand] and setup[hand].skillName
            if setup.weaponSkills and skillName ~= worn then
                local v = SkillAtMax(setup, s, skillName, subclass)
                if not v then return nil, "skill" end
                -- The sheet's melee crit holds the worn main hand's skill (stats.sheetCritPerSkill).
                if hand == "mh" and s.skill.mh and s.level then
                    local per = Rules.Get("stats.sheetCritPerSkill") or 0
                    local cap = s.level * 5
                    s.stats.crit = s.stats.crit + (min(v, cap) - min(s.skill.mh, cap)) * per
                    s.rules = s.rules or {}
                    if not s.rules["stats.sheetCritPerSkill"] then
                        s.rules["stats.sheetCritPerSkill"] = true
                        s.rules[#s.rules + 1] = "stats.sheetCritPerSkill"
                    end
                end
                s.skill[hand] = v
            end
            if hand == "mh" and kind == "2h" and s.items[17] then
                local ok17, why17 = Remove(17)
                if not ok17 then return nil, why17 or "loading" end
                DropProcs(17)
                s.items[17], s.oh = nil, nil
                if s.enchants then s.enchants[17] = nil end
            end
            s.dw = s.mh ~= nil and s.oh ~= nil
            s.twoHand = s.mh ~= nil and s.mh.kind == "2h"
        end
    end
    -- Extras (set bonuses gained or lost) and the model may adjust the new setup
    -- (a druid's paws do not change with the staff): OnItem(new, old, itemId,
    -- slot) -> true, or false + why to refuse.
    for _, x in ipairs(extras) do
        if x.OnItem then
            local ok, why = x.OnItem(s, setup, itemId, slot)
            if ok == false then return nil, why end
        end
    end
    local hook = s.model and s.model.OnItem
    if hook then
        local ok, why = hook(s, setup, itemId, slot)
        if ok == false then return nil, why end
    end
    -- Buff switches on a weapon (a stone's damage) go onto the new weapon (SimBuffs).
    if s.mods and Sim.Buffs and hand and hand ~= "ranged" and s[hand] then Sim.Buffs.OnWeapon(s, hand) end
    if Sim.MissingWeapon(s) then return nil, "nomh" end
    -- A permanent enchant's proc (Crusader) stays on the weapon that leaves:
    -- the new one is rated without it, and the gain says so. Stat enchants
    -- stay on the sheet (the game's item stats hold no enchant).
    if enchantLeft then
        s.gainFlags = (s.gainFlags and (s.gainFlags .. ";") or "") .. "enc"
        s.gainNotes = s.gainNotes or {}
        s.gainNotes[#s.gainNotes + 1] = Sim.FLAG_TEXT.enc
    end
    if new.partial or oldPartial then
        s.gainFlags = (s.gainFlags and (s.gainFlags .. ";") or "") .. "partial"
        s.gainNotes = s.gainNotes or {}
        s.gainNotes[#s.gainNotes + 1] = Sim.FLAG_TEXT.partial
    end
    if rateGuess then
        s.gainFlags = (s.gainFlags and (s.gainFlags .. ";") or "") .. "prate"
        s.gainNotes = s.gainNotes or {}
        s.gainNotes[#s.gainNotes + 1] = Sim.FLAG_TEXT.prate
    end
    s.fp = nil
    return s
end

-- Gain flags beyond the sets' ("b3;c4x"), one word each (older readers skip them):
-- enc = the old weapon's proc enchant left with it; spec = your spec was guessed;
-- rcrit = your ranged crit was unreadable (melee crit stood in); est = Forever spell
-- values not read from the game's text.
Sim.FLAG_TEXT = {
    enc = "its proc enchant stays on your old weapon (not counted here)",
    prate = "its proc rate is assumed",
    partial = "its stats are not fully loaded yet",
    spec = "which spec? (guessed from your talents)",
    rcrit = "ranged crit unknown (your melee crit stood in)",
    est = Sim.APPROX .. " estimate (spell values not read from the game)",
}

-- What every gain of a setup carries: "spec", "rcrit", "est" and its guessed inputs (or nil).
local SETUP_FLAGS = {}   -- the 8 combinations, built once
for i = 0, 7 do
    local parts = {}
    if i % 2 == 1 then parts[#parts + 1] = "spec" end
    if floor(i / 2) % 2 == 1 then parts[#parts + 1] = "rcrit" end
    if i >= 4 then parts[#parts + 1] = "est" end
    SETUP_FLAGS[i] = parts[1] and table.concat(parts, ";") or nil
end
function Sim.SetupGainFlags(setup)
    if type(setup) ~= "table" then return nil end
    local i = (setup.ambiguous and 1 or 0) + ((setup.sources and setup.sources.rcrit == "melee crit") and 2 or 0)
        + (setup.estimate and 4 or 0)
    -- Its guessed inputs too (Sim.GuessWords, below).
    local g = Sim.GuessBits and Sim.GuessBits(setup) or 0
    if g > 0 then return Sim.FlagsFor(i + 8 * g) end
    return SETUP_FLAGS[i]
end

-- A gain's flags: the swap's own (sets, a proc enchant left behind) and the setup's
-- (`words`: SetupGainFlags of the run's setup, when the caller has it).
function Sim.GainFlags(swapped, base, words)
    local a, b = swapped and swapped.gainFlags, words or Sim.SetupGainFlags(base)
    if a and b then return a .. ";" .. b end
    return a or b
end

-- Gain flags -> readable notes (the set bonuses' and these words).
function Sim.FlagNotes(flags)
    local out = {}
    if ns.SimSets and ns.SimSets.SetFlagNotes then
        local ok, sets = pcall(ns.SimSets.SetFlagNotes, flags)
        if ok and type(sets) == "table" then for _, t in ipairs(sets) do out[#out + 1] = t end end
    end
    for part in tostring(flags or ""):gmatch("[^;]+") do
        if Sim.FLAG_TEXT[part] then out[#out + 1] = Sim.FLAG_TEXT[part] end
    end
    return out
end

---------------------------------------------------------------------------
-- Guessed inputs: what a gain stands on that the game did not say
---------------------------------------------------------------------------
-- An input the game did not give (unread talents, weapon skill taken as level x 5)
-- never reaches you as a firm figure: the setup's guesses are gain flags, one word
-- each (Sim.GuessWords, carried with the setup's other words by SetupGainFlags),
-- and Loot marks a gain that carries one "partly unknown". Sim.GUESS: the words,
-- each with its mark ("±": the guess may move the gain either way; false: a stated
-- condition, said on the gain but no "?"). The rules' own unconfirmed values are
-- not guesses of an input: they are marked by the rules, not here.
Sim.GUESS = { spec = "\194\177", rcrit = "\194\177", tal = "\194\177", skill = "\194\177", spl = "\194\177",
    wpn = "\194\177", regen = "\194\177", pet = "\194\177", tgt = false }
Sim.FLAG_TEXT.tal = "your talents can't be read (counted as none)"
Sim.FLAG_TEXT.skill = "weapon skill assumed maxed (yours may be lower)"
Sim.FLAG_TEXT.spl = "spell ranks assumed (the best your level can know)"
Sim.FLAG_TEXT.wpn = "weapon damage taken from your character sheet"
Sim.FLAG_TEXT.regen = "mana regen can't be read (counted as none)"
Sim.FLAG_TEXT.pet = "pet not out (a stand-in pet counted)"
-- A word only said (GUESS false): never a gain note (lists), only the item detail and the hover.
Sim.SAID_TEXT = { tgt = "against a typical target of your level" }
-- The marked words by how much each may move a gain, most first (the roll note's line 2
-- names the first): unread talents and a guessed spec change the whole rotation; a weapon
-- worked back from the sheet changes every swing; weapon skill moves hit, glancing and
-- crit; spell ranks one ability each; a stand-in pet the pet's share; an unread ranged crit
-- a hunter's shots; unread regen only a mana user running dry. Item effects the gain does
-- not count rank after talents and spec, the first two (Loot.RollAdvice).
Sim.GUESS_BY_RANK = { "tal", "spec", "wpn", "skill", "spl", "pet", "rcrit", "regen" }

local function SheetWeapon(w)
    return type(w) == "table" and type(w.source) == "string" and w.source:find("sheet", 1, true) ~= nil
end

-- The setup's guessed inputs as bits of GUESS_ORDER (0: none). Only a setup read from
-- the game (sources.stats == "game") has any: a hand-built one says what it is.
local GUESS_ORDER = { "tal", "skill", "spl", "wpn", "regen", "pet", "tgt" }
-- Bits of a setup whose skill is level x 5 (no sheet skill): 1 main hand read (its type's skill
-- line), 2 main hand assumed, 4 off hand read, 8 off hand assumed; nil for any other setup.
local function SkillReadBits(setup)
    local src = type(setup) == "table" and setup.sources
    if type(src) ~= "table" or src.skill ~= "level" then return nil end
    local lines = type(setup.weaponSkills) == "table" and setup.weaponSkills or nil
    local bits, w = 0, setup.mh
    if type(w) == "table" then bits = bits + ((w.skillName and lines and lines[w.skillName]) and 1 or 2) end
    w = setup.oh
    if type(w) == "table" then bits = bits + ((w.skillName and lines and lines[w.skillName]) and 4 or 8) end
    return bits
end
Sim.SkillReadBits = SkillReadBits
-- Is the skill of a weapon you hold assumed (no sheet skill, no skill line for its type)?
function Sim.SkillAssumed(setup)
    local read = SkillReadBits(setup)
    if type(read) ~= "number" then return true end
    return read % 4 >= 2 or read % 16 >= 8
end

function Sim.GuessBits(setup)
    local src = type(setup) == "table" and setup.sources
    if type(src) ~= "table" or src.stats ~= "game" then return 0 end
    local b = 0
    local c = Data()
    local list = c and c.talents and c.talents[setup.class]
    if src.talents == nil and type(list) == "table" and next(list) then b = b + 1 end
    if (src.skill == "level" and Sim.SkillAssumed(setup)) or src.rangedSkill == "level" then b = b + 2 end
    if type(src.spells) == "table" then
        for _, s in pairs(src.spells) do
            if s == "generated" then b = b + 4 break end
        end
    end
    if SheetWeapon(setup.mh) or SheetWeapon(setup.oh) or SheetWeapon(setup.ranged) then b = b + 8 end
    -- A mana user's regen the game did not give (counted as 0).
    local st = setup.stats
    if src.regen == "unknown" or (type(st) == "table" and st.mana and st.regen == nil
        and type(setup.classStats) == "table" and setup.classStats.manaPerInt) then b = b + 16 end
    -- A stand-in pet, or the pet's damage percent unread (anything but the game's own read).
    if src.pet ~= nil and src.pet ~= "game" then b = b + 32 end
    -- The target at your own level (no other chosen: the gains' default); no field of its
    -- own, so the setup's tables keep their size.
    local tg = setup.target
    if type(tg) == "table" and tg.level == setup.level then b = b + 64 end
    return b
end

-- A flags string by index (SetupGainFlags' 3 bits + 8 x the guess bits), built once:
-- a character read again makes no new strings.
local flagsMemo = {}
function Sim.FlagsFor(i)
    local v = flagsMemo[i]
    if v == nil then
        local parts = {}
        if i % 2 == 1 then parts[#parts + 1] = "spec" end
        if floor(i / 2) % 2 == 1 then parts[#parts + 1] = "rcrit" end
        if floor(i / 4) % 2 == 1 then parts[#parts + 1] = "est" end
        for k, word in ipairs(GUESS_ORDER) do
            if floor(i / (8 * 2 ^ (k - 1))) % 2 == 1 then parts[#parts + 1] = word end
        end
        v = parts[1] and table.concat(parts, ";") or false
        flagsMemo[i] = v
    end
    return v or nil
end

-- The setup's guessed inputs as gain words ("tal;skill"), or nil.
function Sim.GuessWords(setup)
    local b = Sim.GuessBits(setup)
    return b > 0 and Sim.FlagsFor(8 * b) or nil
end

-- What of an item a gain does not count, for its mark: "equip", "use" or "proc" (an
-- effect: every effect its generated row lists is checked, not the first alone; a
-- proc in the simulator's table counts for one of them),
-- "stat" (a stat key the simulator does not know), "rating" (+ the stat's name, or nil: a
-- rating it counts at an assumed rate),
-- with `est` (a stat-weights estimate) also "proc" for a proc the simulator models
-- (a simulation counts it, the weights do not) and "set" for a set piece; nil when
-- all of it counts. Kept per item once the client has it (the answer does not change).
local GUESS_SAFE_KEYS = {    -- the game's stat keys that never move damage
    RESISTANCE1_NAME = true, RESISTANCE2_NAME = true, RESISTANCE3_NAME = true, RESISTANCE4_NAME = true,
    RESISTANCE5_NAME = true, RESISTANCE6_NAME = true, ITEM_MOD_HEALTH_SHORT = true,
    ITEM_MOD_HEALTH_REGEN_SHORT = true, ITEM_MOD_HEALTH_REGENERATION_SHORT = true,
    ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = true, ITEM_MOD_DODGE_RATING_SHORT = true,
    ITEM_MOD_PARRY_RATING_SHORT = true, ITEM_MOD_BLOCK_RATING_SHORT = true, ITEM_MOD_BLOCK_VALUE_SHORT = true,
    ITEM_MOD_SPELL_HEALING_DONE_SHORT = true,
}
-- A rating the simulator counts as a percent (ITEM_KEYS): "rating" (the conversion is
-- assumed; it may move the gain either way), named by its stat for the gain's words.
local RATING_NAMES = { hit = "hit", crit = "crit", shit = "spell hit", scrit = "spell crit" }
local guessKind, guessEst, guessName = {}, {}, {}
-- Which of an item's generated effects the simulator does not count: the one rule for the
-- generated rows (Sim.ItemGuess's "equip" / "use" / "proc" marks). kind: the first effect not
-- counted (false: none); extra: what only a simulation counts ("proc": a modelled proc, which
-- the stat weights leave out) or "set" (a set piece), else false. When the simulator learns more
-- effects (its counted-effects table), this function is the place that changes.
-- With the client tables' decode of each effect spell (SimData fx, itemFx: "s:ap=30,rap=30"
-- stats, "n" nothing to count against a dummy, "p" a proc the engine runs, "x:why" not counted)
-- an effect is marked only when it may move your class's damage: one with nothing to count,
-- or stats your class's model never reads (spell power for a warrior, attack power for a mage),
-- is not. Without that decode every effect is marked (never shown firm by accident).
-- Third: the item's set id; fourth: how many effects its row lists.
local fxParts = {}      -- decode string -> { none = true } | { stats = { key = true } } | { nc = true } | { proc = true }
local function FxParts(code)
    local d = fxParts[code]
    if d then return d end
    d = {}
    for part in code:gmatch("[^;]+") do
        local k, rest = part:match("^(%a):?(.*)$")
        if k == "s" or k == "f" then
            d.stats = d.stats or {}
            for key in rest:gmatch("([^,=]+)=[^,]+") do d.stats[(k == "f" and "feral:" or "") .. key] = true end
        elseif k == "p" then d.proc = true
        elseif k == "x" then d.nc = true
        elseif k ~= "n" and k ~= "m" then d.nc = true end
    end
    fxParts[code] = d
    return d
end
-- Stat keys a class's model never reads (its damage against a dummy): a melee model skips the
-- caster's, a caster's skips the melee ones. Hybrids (paladin, shaman, druid) and hunters may read
-- either: nothing skipped (feral attack power aside, a druid's alone).
local CASTER_KEYS = { sp = true, sp1 = true, sp2 = true, sp3 = true, sp4 = true, sp5 = true, sp6 = true,
    heal = true, mp5 = true, scrit = true, shit = true, int = true, spi = true, spen = true }
local MELEE_KEYS = { ap = true, rap = true, crit = true, hit = true, str = true, agi = true }
local SKIP_KEYS = { WARRIOR = CASTER_KEYS, ROGUE = CASTER_KEYS, MAGE = MELEE_KEYS, PRIEST = MELEE_KEYS, WARLOCK = MELEE_KEYS }
local function Counts(parts, class)
    if parts.nc or parts.proc then return true end
    if not parts.stats then return false end           -- "n": nothing to count
    local skip = SKIP_KEYS[class or ""]
    for key in pairs(parts.stats) do
        local feral = key:match("^feral:(.+)$")
        if feral then
            if class == "DRUID" then return true end
        elseif not (skip and skip[key]) then
            return true
        end
    end
    return false
end
-- Kept per item for the session (the row, your class and the effect decode do not change; a
-- test that swaps them calls Sim.ResetRowUncounted): every gain asks it for the item you wear too.
local rcKind, rcExtra, rcSet, rcN = {}, {}, {}, {}
function Sim.ResetRowUncounted() wipe(rcKind) wipe(rcExtra) wipe(rcSet) wipe(rcN) end
local RowUncountedRead
function Sim.RowUncounted(itemId)
    local id = tonumber(itemId)
    if not id then return false, false, nil, 0 end
    if rcN[id] == nil then
        local k, x, s, n = RowUncountedRead(id)
        rcKind[id], rcExtra[id], rcSet[id], rcN[id] = k, x, s or false, n or 0
    end
    return rcKind[id], rcExtra[id], rcSet[id] or nil, rcN[id]
end
RowUncountedRead = function(itemId)
    local kind, extra = false, false
    local c = Data()
    local procs = c and c.procs
    local L = ns.Loot
    local ok, effects, set = false, nil, nil
    if L and L.RowEffects then ok, effects, set = pcall(L.RowEffects, itemId) end
    local n = ok and type(effects) == "table" and #effects or 0
    if ok and type(effects) == "table" then
        local fx = c and c.fx
        local class
        if fx then
            local okC, _, file = pcall(UnitClass, "player")
            class = okC and S.Value(file) or nil
            -- The client's own list where it differs from the row (Forever, Era).
            local over = c.itemFx and c.itemFx[itemId]
            if type(over) == "string" and not over:find("z", 1, true) then
                effects = {}
                for tok in over:gmatch("%S+") do
                    local k, sp = tok:match("^(%a)(%d+)$")
                    if k then effects[#effects + 1] = { kind = (k == "e" and "equip") or (k == "u" and "use") or "hit", spell = tonumber(sp) }
                    elseif tok:sub(1, 1) == "x" or tok == "w" or tok == "y" then kind = kind or "stat" end
                end
            end
        end
        -- A proc the simulator models is one of the item's effects (its trigger may be
        -- listed as an equip spell: Hand of Justice): every other one is not counted.
        local skip = procs and procs["i" .. itemId] and #effects > 0 and 1 or 0
        if skip == 1 then
            extra = "proc"                           -- a simulation counts it, the weights do not
            for i, e in ipairs(effects) do if e.kind == "hit" then skip = i break end end
        end
        for i, e in ipairs(effects) do
            if i ~= skip and not kind then
                local code = fx and e.kind ~= "use" and fx[e.spell]
                if type(code) ~= "string" or Counts(FxParts(code), class) then
                    kind = (e.kind == "equip" or e.kind == "use") and e.kind or "proc"
                end
            end
        end
        if not extra and set then extra = "set" end
    end
    return kind, extra, set, n
end

local guessSet = {}
-- worn: the item is one you wear (its set's extra needs another piece of the set worn).
function Sim.ItemGuess(itemId, link, est, worn)
    itemId = tonumber(itemId)
    if not itemId then return nil end
    local key = link or itemId
    local kind, extra = guessKind[key], guessEst[key]
    if kind == nil then
        local rating, set, n
        kind, extra, set, n = Sim.RowUncounted(itemId)
        guessSet[key] = set or false
        local fn = (C_Item and C_Item.GetItemStats) or GetItemStats
        local settled = type(fn) ~= "function"
        if not settled and Sim.ClientHas(itemId, link) then
            settled = true
            local okS, t = pcall(fn, link or ("item:" .. itemId))
            -- The client has loaded the item (its stats table came back): its own answer wins over
            -- the generated row (Forever turned many Equip spells into stats GetItemStats gives).
            if okS and type(t) == "table" then
                -- The row's Forever stats ("x" tokens: effects the game gives as stats): the client's own
                -- stat table says them (below), its spell says the rest.
                if kind == "stat" then kind = nil end
                local ck = Sim.ClientEffectKind(itemId, link, kind, n)
                if ck == nil then kind = kind or "equip" else kind = ck end
            end
            if okS and type(t) == "table" and not S.IsSecret(t) then
                for k in pairs(t) do
                    if type(k) == "string" and not GUESS_SAFE_KEYS[k] then
                        if not ITEM_KEYS[k] then
                            kind = kind or "stat"
                        elseif k:find("_RATING", 1, true) then
                            local name = RATING_NAMES[ITEM_KEYS[k]] or false
                            -- Two different ratings: named by neither.
                            if rating == nil then rating = name elseif rating ~= name then rating = false end
                        end
                    end
                end
            end
        end
        if not kind and rating ~= nil then kind = "rating" end
        if settled then guessKind[key], guessEst[key], guessName[key] = kind, extra, rating or nil end
    end
    if kind then return kind, guessName[key] end
    -- A set's bonus needs other pieces: with none of that set worn besides this one, the
    -- weights' figure is the item's whole gain.
    if est and extra == "set" and Sim.SetWorn(guessSet[key] or nil) < (worn and 2 or 1) then return nil end
    -- A modelled proc: the estimate counts its share (Sim.ProcEstimate); one it could not count is
    -- marked by the gain itself (Loot's procMissed).
    if est and extra == "proc" and Sim.ProcEstimate then return nil end
    if est and extra then return extra end
    return nil
end


---------------------------------------------------------------------------
-- The fight
---------------------------------------------------------------------------
-- f = {
--   t, len, setup, plan, model, n (events),
--   r = { streams }, timers = { ... }, gcdEnd, castEnd, cd = { key = ready at },
--   ap, crit, physMul, hasteMul, armorMul, ...      -- live values (auras change them)
--   rage / energy / mana / cp, dmg = { key = total }, hits = { key = { counts by outcome } },
-- }
local fightPool = {}

-- A timer the model or the engine schedules: f.timers[i] = { at, fn, arg }.
-- Timer tables are reused from fight to fight (f.spare): no garbage per fight.
function Sim.Timer(f, fn, arg)
    local spare = f.spare
    local n = spare and #spare or 0
    local t
    if n > 0 then
        t = spare[n]
        spare[n] = nil
        t.at, t.fn, t.arg = huge, fn, arg
    else
        t = { at = huge, fn = fn, arg = arg }
    end
    f.timers[#f.timers + 1] = t
    return t
end

function Sim.At(timer, at) timer.at = at end
function Sim.Cancel(timer) timer.at = huge end

-- Wake the priority list at `at` (a cooldown coming back, the GCD ending).
-- Every wake asked is kept (a short sorted list, reused from fight to fight):
-- a cooldown's wake asked while the GCD's earlier one is pending must still
-- come, or the ability waits for the next unrelated event (a swing, a regen tick).
local MAX_WAKES = 16
function Sim.WakeAt(f, at)
    if not (at > f.t) then return end
    local w, n = f.wakes, f.nWakes
    -- Sorted ascending; equal times kept once.
    local i = n
    while i > 0 and w[i] > at do i = i - 1 end
    if i > 0 and w[i] == at then return end
    if n >= MAX_WAKES then
        -- Full (a runaway model): the latest wake gives way, never an earlier one.
        if i >= n then return end
        n = n - 1
    end
    for j = n, i + 1, -1 do w[j + 1] = w[j] end
    w[i + 1] = at
    f.nWakes = n + 1
    f.wake.at = w[1]
end

-- The wake timer fired: drop the wakes now due, set the next one.
local function Wake(f, tm)
    local w, n, t = f.wakes, f.nWakes, f.t
    local k = 0
    while k < n and w[k + 1] <= t do k = k + 1 end
    if k > 0 then
        for j = 1, n - k do w[j] = w[j + k] end
        for j = n - k + 1, n do w[j] = nil end
        n = n - k
        f.nWakes = n
    end
    tm.at = n > 0 and w[1] or huge
end

local function Record(f, key, outcome, amount)
    -- Damage bonuses on named abilities (set bonuses, a racial's pet damage): plan.keyMul.
    local km = f.keyMul
    if km then
        local m = km[key]
        if m then amount = amount * m end
    end
    local d = f.dmg
    d[key] = (d[key] or 0) + amount
    local h = f.hits[key]
    if not h then
        -- Outcome rows are reused from fight to fight (f.rows).
        local rows = f.rows
        local n = #rows
        if n > 0 then
            h = rows[n]
            rows[n] = nil
            for j = 1, 8 do h[j] = 0 end
        else
            h = { 0, 0, 0, 0, 0, 0, 0, 0 }
        end
        f.hits[key] = h
    end
    h[outcome] = h[outcome] + 1
    f.total = f.total + amount
end
Sim.Record = Record

-- Ready to use a key that has a cooldown?
function Sim.Ready(f, key) return (f.cd[key] or 0) <= f.t end
function Sim.Cooldown(f, key, seconds)
    f.cd[key] = f.t + seconds
    Sim.WakeAt(f, f.t + seconds)
end

-- The global cooldown: free when both the GCD and any cast are over.
function Sim.Free(f) return f.t >= f.gcdEnd and f.t >= f.castEnd end
function Sim.UseGCD(f, seconds)
    f.gcdEnd = f.t + (seconds or 1.5)
    Sim.WakeAt(f, f.gcdEnd)
end

-- Weapon damage roll: min..max plus attack power / 14 x the weapon's speed
-- (normalized speed for instant attacks when `normal`).
function Sim.WeaponDamage(f, w, normal, r)
    local roll = w.min + (w.max - w.min) * Rand(r or f.r[R_DAMAGE])
    local speed = normal and (Sim.NORMAL_SPEED[w.kind] or w.speed) or w.speed
    return roll + f.ap / 14 * speed
end

-- Average weapon damage (no roll), for bleeds and closed forms.
function Sim.WeaponAverage(f, w, normal)
    local speed = normal and (Sim.NORMAL_SPEED[w.kind] or w.speed) or w.speed
    return (w.min + w.max) / 2 + f.ap / 14 * speed
end

-- One white swing roll (single table): returns the outcome and, for a
-- glancing blow, its damage factor.
function Sim.WhiteRoll(f, hand, r)
    local tb = f.tables[hand]
    local x = Rand(r) * 100
    local c = tb.miss
    if x < c then return MISS end
    c = c + tb.dodge
    if x < c then return DODGE end
    c = c + tb.parry
    if x < c then return PARRY end
    c = c + tb.glance
    if x < c then
        return GLANCE, tb.glanceLow + (tb.glanceHigh - tb.glanceLow) * Rand(r)
    end
    c = c + tb.block
    if x < c then return BLOCK end
    c = c + max(0, f.crit + f.critBonus - tb.critLoss)
    if x < c then return CRIT end
    return HIT
end

-- A special attack (two rolls): the first for miss / dodge / parry / block,
-- the second for the crit. opts: noDodge, noParry, noBlock, critBonus.
function Sim.YellowRoll(f, hand, r, critBonus, noDodge)
    local tb = f.ytables[hand]
    local x = Rand(r) * 100
    local c = tb.miss
    if x < c then return MISS end
    if not noDodge then
        c = c + tb.dodge
        if x < c then return DODGE end
    end
    c = c + tb.parry
    if x < c then return PARRY end
    c = c + tb.block
    if x < c then return BLOCK end
    if Rand(r) * 100 < max(0, f.crit + f.critBonus + (critBonus or 0) - tb.critLoss) then return CRIT end
    return HIT
end

-- Physical damage after the target's armor and your damage multipliers.
function Sim.Mitigate(f, amount, bleed)
    if bleed then return amount * f.physMul end
    return amount * f.physMul * f.armorMul
end

-- A white swing with `hand` ("mh" / "oh"): rolls, deals, records. Returns
-- outcome, damage. The model adds rage, procs and the like in OnWeaponHit.
-- tableKey: another attack table of the plan (e.g. "ohQueued").
function Sim.WhiteSwing(f, hand, key, tableKey)
    local w = hand == "mh" and f.setup.mh or f.setup.oh
    local r = hand == "mh" and f.r[R_MH] or f.r[R_OH]
    local outcome, glance = Sim.WhiteRoll(f, tableKey or hand, r)
    local dmg = 0
    if outcome ~= MISS and outcome ~= DODGE and outcome ~= PARRY then
        dmg = Sim.WeaponDamage(f, w, false, r)
        if hand == "oh" then dmg = dmg * f.ohMul end
        dmg = Sim.Mitigate(f, dmg)
        if outcome == GLANCE then dmg = dmg * glance
        elseif outcome == CRIT then dmg = dmg * 2
        elseif outcome == BLOCK then dmg = max(0, dmg - (f.setup.target.blockValue or 0)) end
    end
    Record(f, key or (hand == "mh" and "white" or "whiteOH"), outcome, dmg)
    local hook = f.model.OnWeaponHit
    if hook then hook(f, hand, outcome, dmg, false) end
    Sim.Procs(f, hand, outcome)
    return outcome, dmg
end

-- A special melee attack: `base` is its damage before armor (weapon damage
-- plus bonus, or a flat amount). opts: critMul (default 2), critBonus (%),
-- noDodge, bleed, noProc. Returns outcome, damage.
function Sim.YellowHit(f, key, hand, base, opts)
    local r = f.r[R_YELLOW]
    local outcome = Sim.YellowRoll(f, hand, r, opts and opts.critBonus, opts and opts.noDodge)
    local dmg = 0
    if outcome == HIT or outcome == CRIT or outcome == BLOCK then
        dmg = Sim.Mitigate(f, base, opts and opts.bleed)
        if outcome == CRIT then dmg = dmg * (opts and opts.critMul or 2) end
        if outcome == BLOCK then dmg = max(0, dmg - (f.setup.target.blockValue or 0)) end
    end
    Record(f, key, outcome, dmg)
    local hook = f.model.OnWeaponHit
    if hook then hook(f, hand, outcome, dmg, true) end
    if not (opts and opts.noProc) then Sim.Procs(f, hand, outcome) end
    return outcome, dmg
end

-- A spell: hit roll, crit (x1.5, or opts.critMul), partial resists in steps
-- of 25 % around the average. base and coef: damage = base + coef x spell power.
-- opts.hitBonus: hit only this spell gets (talents), still capped at 99 %.
function Sim.SpellHit(f, key, school, base, coef, opts)
    local setup = f.setup
    local r = f.r[R_SPELL]
    local sp = (setup.stats.spell[school] or setup.stats.sp or 0) + (f.spBonus or 0)
    local hit = f.spellHit
    if opts and opts.hitBonus then hit = min(99, hit + opts.hitBonus) end
    if Rand(r) * 100 >= hit then
        Record(f, key, RESIST, 0)
        return RESIST, 0
    end
    -- Target debuffs per school (SimBuffs; neutral tables without them).
    local dmg = (base + f.takenFlat[school] + coef * sp) * (f.spellMul or 1) * f.taken[school]
    local outcome = HIT
    local scrits = setup.stats.scrits
    local crit = scrits and scrits[school] or setup.stats.scrit or 0
    if not (opts and opts.noCrit) and Rand(r) * 100 < crit + (f.scritBonus or 0) + (opts and opts.critBonus or 0) then
        outcome = CRIT
        dmg = dmg * (opts and opts.critMul or 1.5)
    end
    if not (opts and opts.binary) then
        local avg = Sim.AverageResist(setup.level, setup.target.level, setup.target.resist[school])
        if avg > 0 then
            local steps = avg / 0.25
            local lower = floor(steps)
            local part = (Rand(r) < steps - lower) and (lower + 1) or lower
            dmg = dmg * (1 - min(0.75, part * 0.25))
        end
    end
    Record(f, key, outcome, dmg)
    return outcome, dmg
end

-- Damage that cannot miss (DoT ticks, bleeds): recorded as a hit.
-- A key with a school (plan.dealSchool: a spell's DoT ticks) takes the
-- target's debuffs for that school (Curse of Shadow on Corruption's ticks).
function Sim.Deal(f, key, amount, outcome)
    local school = f.dealSchool[key]
    if school then amount = (amount + f.takenFlat[school]) * f.taken[school] end
    Record(f, key, outcome or HIT, amount)
end

-- Procs on a weapon hit: the hand table's (Crusader, extra attacks, ...) and
-- the model's own (plan.model.procs: seals, weapon imbues). A proc may have an
-- internal cooldown (`icd`, s: no roll while it runs) and may refuse to fire
-- from an extra attack (`noExtra`); `fire` returning false starts no cooldown.
function Sim.Procs(f, hand, outcome)
    if outcome == MISS or outcome == DODGE or outcome == PARRY then return end
    if hand == "mh" then f.landMH = (f.landMH or 0) + 1 elseif hand == "oh" then f.landOH = (f.landOH or 0) + 1 end
    local list = f.procs
    if not list[1] then return end
    local r = f.r[R_PROC]
    for i = 1, #list do
        local p = list[i]
        if (p.hand == nil or p.hand == hand) and not (p.noExtra and f.extraDepth) and (p.ready or 0) <= f.t then
            local chance = p.chance or (p.ppm and p.ppm * ((hand == "oh" and f.setup.oh or f.setup.mh).speed) / 60 * 100) or 0
            if Rand(r) * 100 < chance and p.fire(f, p, hand) ~= false and p.icd then p.ready = f.t + p.icd end
        end
    end
end

-- Builds the procs of a setup for a fight (functions once per run).
local function BuildProcs(setup)
    local c = Data()
    local out = {}
    for _, worn in ipairs(setup.procs or {}) do
        local p = c and c.procs and c.procs[worn.key]
        if p then
            local e = { key = worn.key, label = p.label, hand = worn.hand, ppm = p.ppm, chance = p.chance, icd = Num(p.icd) }
            if p.kind == "stat" then
                -- Strength / Agility (as attack power, Agility's crit), attack power, melee haste.
                local cs = setup.classStats or {}
                local ap, crit, haste = 0, 0, 1
                for _, eff in ipairs(p.eff or {}) do
                    local aura, v = eff[2], eff[3] or 0
                    if aura == 29 and eff[5] == 0 then ap = ap + v * (cs.apPerStr or 0)
                    elseif aura == 29 and eff[5] == 1 then
                        ap = ap + v * (cs.apPerAgi or 0)
                        if setup.agiPerCrit and setup.agiPerCrit > 0 then crit = crit + v / setup.agiPerCrit end
                    elseif aura == 99 then ap = ap + v
                    elseif aura == 52 then crit = crit + v
                    elseif aura == 138 or aura == 319 then haste = haste * (1 + v / 100) end
                end
                local function Ends(ff, t)
                    ff.ap, ff.crit, ff.hasteMul = ff.ap - ap, ff.crit - crit, ff.hasteMul / haste
                    t.arg.up = false
                end
                e.fire = function(f, me)
                    if not me.timer then me.timer = Sim.Timer(f, Ends, me) end
                    if not me.up then
                        f.ap, f.crit, f.hasteMul = f.ap + ap, f.crit + crit, f.hasteMul * haste
                        me.up = true
                    end
                    Sim.At(me.timer, f.t + (p.dur or 15))
                end
            elseif p.kind == "extra" then
                local n = 1
                for _, eff in ipairs(p.eff or {}) do if eff[1] == 19 then n = max(1, eff[3]) end end
                e.fire = function(f)
                    if f.extraDepth then return false end     -- an extra attack never procs another (no cooldown)
                    f.extraDepth = true
                    -- Extra attacks are main-hand swings, whichever hand procced (Hand of Justice, Thrash Blade).
                    for _ = 1, n do Sim.WhiteSwing(f, "mh", "extra") end
                    f.extraDepth = nil
                end
            elseif p.kind == "damage" then
                -- School damage (effect 2) or a health leech (9, Lifestealing), in the
                -- proc spell's own school (p.sch, from the client; Fire when unknown).
                local lo, hi = 0, 0
                for _, eff in ipairs(p.eff or {}) do if eff[1] == 2 or eff[1] == 9 then lo, hi = eff[3], eff[4] break end end
                local school = (p.sch and p.sch >= 2) and p.sch or 3
                e.fire = function(f)
                    local base = lo + (hi - lo) * Rand(f.r[R_PROC])
                    Sim.SpellHit(f, "proc", school, base, 0)
                end
            end
            if e.fire then out[#out + 1] = e end
        end
    end
    return out
end

-- The engine's own rules a run reads (the attack table, spells, class rules the models leave to
-- the engine), recorded like a model's (Rules.Use) so a result that rests on one is marked.
local function WeightList(model, setup)
    local ws = model.weightStats
    if type(ws) == "function" then
        local ok, list = pcall(ws, setup)
        ws = ok and list or nil
    end
    local out = {}
    for _, k in ipairs(type(ws) == "table" and ws or {}) do out[k] = true end
    return out
end
-- A spell rank's max level when it has one: nil for a rank without a cap (the client's max level 0
-- or none: a top rank, never downranked).
function Sim.DownrankCap(sp)
    local m = type(sp) == "table" and sp.maxLevel
    if type(m) ~= "number" or m <= 0 then return nil end
    return m
end
local CLASS_RULES = {
    WARRIOR = { "weaponType.critSpec", "haste.rescaleSwing" },
    ROGUE = { "weaponType.critSpec", "finisher.apScaling", "modifiers.samePercentAdd" },
    DRUID = { "finisher.apScaling" },
    PALADIN = { "judgement.consumesSeal", "sealOfCommand.table" },
    SHAMAN = { "windfury.table", "windfury.icd", "haste.rescaleSwing" },
}
local function EngineRules(setup, plan)
    local e = {}
    local ws = WeightList(setup.model, setup)
    local lvl, tl = setup.level or 60, setup.target.level or setup.level or 60
    local boss = tl - lvl >= 3
    if ws.ap or ws.rap or ws.hit or ws.skill then
        Rules.Use(e, "table.meleeCritMul")
        if setup.dw then Rules.Use(e, "table.dwMiss") end
        if tl * 5 - (setup.skill and setup.skill.mh or lvl * 5) > 10 then Rules.Use(e, "table.hitSuppression") end
        if tl >= lvl then Rules.Use(e, "table.glanceChanceBoss") Rules.Use(e, "table.glanceDamageBoss") end
        if boss then Rules.Use(e, "table.critSuppressionBoss") end
        if boss and setup.target.front then Rules.Use(e, "table.parryBoss") end
        if setup.target.front then Rules.Use(e, "table.blockedCanCrit") end
        if setup.skill and setup.skill.mh and setup.skill.mh > tl * 5 then Rules.Use(e, "table.skillAbovePerPoint") end
        if setup.dw and setup.class == "WARRIOR" then
            Rules.Use(e, "table.hsQueuedOffHand")
            Rules.Use(e, "offhand.furiousPrecision")
        end
        if setup.procs and setup.procs[1] then Rules.Use(e, "proc.physicalUsesArmor") end
        Rules.Use(e, "speed.baseline")
    end
    if ws.sp or ws.shit or ws.scrit or ws.int then
        Rules.Use(e, "spell.critMul")
        Rules.Use(e, "spell.partialBands")
        if tl > lvl then Rules.Use(e, "spell.levelResist") end
        if boss then Rules.Use(e, "spell.hitCapBoss") end
        if (setup.stats.mana or 0) > 0 then Rules.Use(e, "spell.fiveSecondRule") Rules.Use(e, "stats.manaPerInt") end
        Rules.Use(e, "spell.rankPenalty")
        if setup.class == "WARLOCK" then Rules.Use(e, "spell.warlockSpirit") end
        -- A spell rank well below your level (its max level + 5 under your level): the downranking rule.
        -- A max level of 0 is the client's "no cap" (a top rank): never downranked.
        for _, sp in pairs(setup.spells or {}) do
            if Sim.DownrankCap(sp) and sp.maxLevel + 5 < lvl then
                Rules.Use(e, "spell.downrankPenalty")
                break
            end
        end
        Rules.Use(e, "dot.canCrit")
        Rules.Use(e, "dot.snapshot")
        Rules.Use(e, "dot.critMul")
    end
    if setup.poisons and (setup.poisons.mh or setup.poisons.oh) then
        Rules.Use(e, "poison.canCrit")
        Rules.Use(e, "poison.dotCanCrit")
        Rules.Use(e, "poison.deadlyAP")
        Rules.Use(e, "poison.instantAP")
    end
    for _, name in ipairs(CLASS_RULES[setup.class or ""] or {}) do Rules.Use(e, name) end
    -- Values the setup took from the data tables (setup.derived: "baseMana:table").
    for _, d in ipairs(type(setup.derived) == "table" and setup.derived or {}) do
        local what, from = tostring(d):match("^([^:]+):(.+)$")
        if what and (from == "table" or from == "hidden" or from == "assumed") then Rules.Use(e, "derived." .. what) end
    end
    -- Talents taken whose value the data marks uncertain (Rules.TalentEntry).
    for key, rank in pairs(setup.talents or {}) do
        if rank and rank > 0 and setup.class then
            local name = "talent." .. setup.class .. "." .. key
            local t = Rules.TalentEntry(name)
            if t and not Rules.ConfirmedRank(t, rank) then Rules.Use(e, name) end
        end
    end
    return e.rules
end

-- What a plan holds, in two parts with a pause between them (Prepare); neither part pauses,
-- so `pins` (a run's own rule ends) are set around each part only.
local function BuildTables(setup, variant, plan)
    local st = setup.stats
    local front, player = setup.target.front, setup.target.player
    local function Tables(hand, skill)
        plan.tables[hand] = Sim.MeleeTable(setup.level, skill, setup.target.level, st.hit, "white", setup.dw, front, player)
        plan.ytables[hand] = Sim.MeleeTable(setup.level, skill, setup.target.level, st.hit, "yellow", false, front, player)
    end
    Tables("mh", setup.skill.mh)
    Tables("oh", setup.skill.oh)
    -- While a "next swing" attack is queued the off hand is not dual-wield penalized.
    plan.tables.ohQueued = Sim.MeleeTable(setup.level, setup.skill.oh, setup.target.level, st.hit, "white", false, front, player)
    plan.armorReduction = Sim.ArmorReduction(max(0, setup.target.armor - (setup.armorPen or 0)), setup.level)
    plan.spellHit = Sim.SpellHitChance(setup.level, setup.target.level, st.shit)
    -- Swing time x the speed baseline (Rules: speed.baseline; 1 where the rule does not exist).
    plan.speedBase = Rules.Get("speed.baseline") or 1
    -- Cast times x this: a cast-speed buff on (a switch) or off the sheet (taken off under "None").
    plan.castMul = 1 / (1 + (st.castHaste or 0) / 100)
    plan.procs = BuildProcs(setup)
end
local function Build(setup, variant, plan)
    local model = setup.model
    plan.model = model.Prepare and model.Prepare(setup, variant) or {}
    -- The rules this run reads (Sim.Rules.Use), for "depends on an unconfirmed rule": the model's,
    -- the setup's own changes' (Sim.AddStats: one hit / crit stat) and the engine's.
    plan.rules = { plan.model.rules or {}, setup.rules or {}, EngineRules(setup, plan) or {} }
    for _, p in ipairs(plan.model.procs or {}) do plan.procs[#plan.procs + 1] = p end
    for _, x in ipairs(extras) do if x.Prepare then x.Prepare(setup, plan) end end
    -- Buff switches (SimBuffs): target debuffs per school, Windfury Totem's
    -- proc, potions and other items used in the fight.
    if setup.mods and Sim.Buffs then Sim.Buffs.Prepare(setup, plan) end
end

-- Prepares what stays the same for every fight of a run. pins: { [rule] = value } for this plan
-- only (a range's end); set while the plan is built and undone before this returns, also on an
-- error, so no other run ever sees them.
local function Pinned(fn, pins, setup, variant, plan)
    if not pins then return fn(setup, variant, plan) end
    local undo = Rules.PinAll(pins)
    local ok, err = pcall(fn, setup, variant, plan)
    undo()
    if not ok then error(err, 0) end
end
local function Prepare(setup, variant, pins)
    local Step = ns.Data and ns.Data.Step
    if Step then Step() end
    local plan = { variant = variant, tables = {}, ytables = {}, pins = pins }
    Pinned(BuildTables, pins, setup, variant, plan)
    if Step then Step() end
    Pinned(Build, pins, setup, variant, plan)
    return plan
end
Sim.Prepare = Prepare

local function Nop() end

-- Neutral target tables (no debuffs): damage taken x1, +0 per school.
local NO_TAKEN, NO_FLAT, NO_SCHOOL = {}, {}, {}
for school = 1, 7 do NO_TAKEN[school], NO_FLAT[school] = 1, 0 end

local function NewFight()
    local f = { r = {}, timers = {}, spare = {}, rows = {}, cd = {}, dmg = {}, hits = {}, aura = {}, wakes = {}, nWakes = 0 }
    for k = 1, STREAMS do f.r[k] = { s = 1 } end
    return f
end

-- Plays one fight. seed + index pick the random streams.
function Sim.Fight(setup, plan, seed, index, f)
    f = f or NewFight()
    local model = setup.model
    for k = 1, STREAMS do Stream(f.r[k], seed, index, k) end
    for k in pairs(f.cd) do f.cd[k] = nil end
    for k in pairs(f.dmg) do f.dmg[k] = nil end
    local rows = f.rows
    for k, h in pairs(f.hits) do rows[#rows + 1] = h f.hits[k] = nil end
    for k in pairs(f.aura) do f.aura[k] = nil end
    local timers, spare = f.timers, f.spare
    for i = #timers, 1, -1 do
        local t = timers[i]
        t.fn, t.arg = nil, nil
        spare[#spare + 1] = t
        timers[i] = nil
    end
    f.setup, f.plan, f.model, f.p = setup, plan, model, plan.model
    f.t, f.n, f.total = 0, 0, 0
    -- The fight's length varies by up to 10 % (its own stream), the same in every setup.
    f.len = setup.length * (0.9 + 0.2 * Rand(f.r[R_FIGHT]))
    f.gcdEnd, f.castEnd = 0, 0
    f.tables, f.ytables = plan.tables, plan.ytables
    f.ap, f.crit, f.critBonus = setup.stats.ap, setup.stats.crit, 0
    f.physMul, f.spellMul, f.hasteMul = 1, 1, (1 + (setup.stats.haste or 0) / 100) / (plan.speedBase or 1)
    f.castMul = plan.castMul or 1
    f.armorMul = 1 - plan.armorReduction
    f.ohMul = 0.5
    f.spellHit = plan.spellHit
    f.taken, f.takenFlat, f.dealSchool = plan.taken or NO_TAKEN, plan.takenFlat or NO_FLAT, plan.dealSchool or NO_SCHOOL
    f.rage, f.energy, f.cp = 0, 100, 0
    f.mana = setup.stats.mana or 0
    f.extraDepth = nil
    f.spBonus = 0
    f.landMH, f.landOH = 0, 0       -- landed melee hits per hand (what an item's proc would see)
    f.keyMul = plan.keyMul
    for _, p in ipairs(plan.procs) do p.timer, p.up, p.ready = nil, nil, nil end
    f.procs = plan.procs
    local wakes = f.wakes
    for i = #wakes, 1, -1 do wakes[i] = nil end
    f.nWakes = 0
    f.wake = Sim.Timer(f, Wake)
    model.Start(f)
    local starts = plan.starts
    if starts then for i = 1, #starts do starts[i].fn(f, starts[i]) end end
    if plan.buffs then Sim.Buffs.Start(f) end
    local act = model.Act
    local step, len = Sim.STEP_EVENTS, f.len
    local Step = ns.Data and ns.Data.Step
    -- A runaway (a weapon speed of 0, a timer set to now for ever) ends the
    -- fight instead of the job never ending; f.capped marks it.
    local cap = Sim.EVENTS_PER_SECOND * len + 1000
    f.capped = nil
    act(f)
    while true do
        local nt, tm = huge, nil
        for i = 1, #timers do
            local x = timers[i]
            if x.at < nt then nt, tm = x.at, x end
        end
        if nt >= len then break end
        f.t = nt
        tm.at = huge
        tm.fn(f, tm)
        act(f)
        local n = f.n + 1
        f.n = n
        if n % step == 0 and Step then Step() end
        if n >= cap then f.capped = true break end
    end
    f.t = len
    if model.Finish then model.Finish(f) end
    return f.total / len, f
end

---------------------------------------------------------------------------
-- Runs (jobs): many fights, paired comparisons, the stopping rule
---------------------------------------------------------------------------
-- Welford's running mean and variance.
local function Acc() return { n = 0, mean = 0, m2 = 0 } end
local function Add(a, x)
    a.n = a.n + 1
    local d = x - a.mean
    a.mean = a.mean + d / a.n
    a.m2 = a.m2 + d * (x - a.mean)
end
local function SE(a)
    if a.n < 2 then return huge end
    return sqrt(a.m2 / (a.n - 1) / a.n)
end
Sim.Acc, Sim.AccAdd, Sim.AccSE = Acc, Add, SE

local state = { running = false }
local stopAsked = false
local JOB = "sim"

local function InCombat()
    return (InCombatLockdown and InCombatLockdown()) or ns.InCombat()
end
Sim.InCombat = InCombat

-- running, paused (in combat), progress (0-1), phase, label.
function Sim.State()
    return { running = state.running, paused = state.running and InCombat() or false,
        progress = state.progress or 0, phase = state.phase, label = state.label, fights = state.fights or 0 }
end

-- Stops the running job; its onDone gets (nil, "stopped").
function Sim.Stop()
    if not state.running then return false end
    stopAsked = true
    if ns.Data and ns.Data.Cancel then ns.Data.Cancel(JOB) end
    state.running, state.phase = false, "stopped"
    local cb = state.onDone
    state.onDone, state.token = nil, nil
    if ns.Data then ns.Data.Changed("lootSim") end
    if cb then ns.SafeCall(cb, nil, "stopped") end
    return true
end

-- The stat steps for the weights (finite differences, per point). Each weight is measured both
-- ways, a step up and a step down: an item that adds the stat uses the up side, one that removes
-- it the down side (a cap or the first percent of hit lost against a boss make the two differ).
-- Hit steps 2 %: against a boss the first 1 % is lost, a 1 % step up from 0 would read nothing.
Sim.WEIGHT_STEP = { ap = 50, crit = 1, hit = 2, str = 25, agi = 25, sp = 50, skill = 5, haste = 5, scrit = 1, shit = 2, int = 25,
    mp5 = 10 }

-- Fights replayed at the other end of a ranged rule, paired with the main run's own: all of them
-- (a shorter replay moved the 3.8 -> 3.3 s swap's low end by over a standard error).
Sim.RANGE_FIGHTS = 300

-- One fight per setup in `list` for fight number i: { dps } per entry. An entry with `hist`
-- keeps its first fights' DPS (the range pass pairs with them); one with `same` is not played
-- (it would play exactly as in the main run: its kept DPS stands in).
-- opts.blocks (Sim.Execute): items spread over that many seed blocks, each paired with a copy of the
-- base on its own block, so one lucky block does not make every item's figure lucky together.
Sim.BLOCK_STEP = 3000017
local function FightAll(list, seed, i, f)
    for _, e in ipairs(list) do
        local dps, ff
        if e.same then
            dps = e.same[i]
        else
            dps, ff = Sim.Fight(e.setup, e.plan, seed + (e.block or 0) * Sim.BLOCK_STEP, i, f)
        end
        e.last = dps
        Add(e.acc, dps)
        if e.hist and i <= Sim.RANGE_FIGHTS then e.hist[i] = dps end
        if e.shares and ff then
            for k, v in pairs(ff.dmg) do e.shares[k] = (e.shares[k] or 0) + v end
            for k, h in pairs(ff.hits) do
                local o = e.outcomes[k]
                if not o then o = { 0, 0, 0, 0, 0, 0, 0, 0 } e.outcomes[k] = o end
                for j = 1, 8 do o[j] = o[j] + h[j] end
            end
            e.left = (e.left or 0) + (ff.left or ff.rage or 0)
            e.total = (e.total or 0) + ff.total
            -- What a proc of an item would see (the estimate's procs, Sim.ProcEstimate).
            e.time = (e.time or 0) + ff.len
            e.landMH, e.landOH = (e.landMH or 0) + ff.landMH, (e.landOH or 0) + ff.landOH
        end
    end
end

-- Picks the best variant on its own seed block (plan §6.7.9): the winner is
-- re-run on the main block by the caller, so the pick's luck does not carry over.
-- quiet: the variants' own entries are left as they are (a swap's pick: the base's
-- variant list keeps its figures).
local function PickVariant(setup, seed, f, quiet)
    local variants = setup.model.Variants(setup) or {}
    if #variants <= 1 then return variants[1] and variants[1][1] or nil, variants end
    local best, bestDps
    for _, v in ipairs(variants) do
        local plan = Prepare(setup, v[1])
        ns.Data.Step()
        local acc = Acc()
        for i = 1, Sim.VARIANT_FIGHTS do
            if stopAsked then return nil end
            Add(acc, (Sim.Fight(setup, plan, seed + Sim.VARIANT_BLOCK, i, f)))
            ns.Data.Step()
        end
        if not quiet then v.dps = acc.mean end
        if not bestDps or acc.mean > bestDps then best, bestDps = v[1], acc.mean end
    end
    return best, variants
end

-- Does a swap (an item { id, slot } or a combo) change a weapon (main hand, off hand, ranged)?
local function SwapsHand(item, combo)
    if combo then
        for _, mv in ipairs(combo) do if SLOT_HAND[mv[2]] then return true end end
        return false
    end
    return SLOT_HAND[item[2]] ~= nil
end

-- Same rule value (numbers, strings, booleans, per-rank lists).
local function SameValue(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end

-- Does a plan read rule `name` (Sim.Rules.Use, Sim.AddStats)?
local function PlanUses(plan, name)
    for _, n in ipairs(Sim.Rules.RangedOf(plan)) do if n == name then return true end end
    return false
end

local MAIN = {}   -- a range end at the rule's own value: the main run's figures

-- The target level as a ranged input (a run whose target the game did not tell: setup.targetUnknown):
-- your own level (what the run used) to a boss 3 levels above. Played like a rule's end.
Sim.TARGET = "target.level"
local TARGET = Sim.TARGET
local function RangeOf(name)
    if name == TARGET then return 0, 0, 3 end
    return Sim.Rules.Range(name)
end
local function Uses(plan, name)
    if name == TARGET then return true end
    return PlanUses(plan, name)
end
-- A plan of `e` at a range end: the rule pinned for that plan, or the target moved.
local function EndPlan(e, name, value)
    local _, _, side = Sim.Rules.Get(name)
    if side and side.itemTime and e.item and e.base then
        -- A rule an item's stats go through (an item's rating): the swap rebuilt with it pinned.
        local undo = Sim.Rules.PinAll({ [name] = value })
        local ok, s = pcall(function()
            local x = e.base
            for _, mv in ipairs(e.combo or { e.item }) do
                x = x and Sim.WithItem(x, mv[1], mv[2])
            end
            return x
        end)
        undo()
        if ok and s then return s, Prepare(s, e.variant, { [name] = value }) end
        return e.setup, Prepare(e.setup, e.variant, { [name] = value })
    end
    if name == "spell.downrankPenalty" and value == "tbc" then
        -- The later downranking rule on a copy: each rank's coefficients x (max level + 5) / your level.
        local s = Copy(e.setup)
        s.model, s.classStats = e.setup.model, e.setup.classStats
        local lvl = s.level or 60
        for _, sp in pairs(s.spells or {}) do
            if Sim.DownrankCap(sp) and type(sp.eff) == "table" then
                local m = min(1, (sp.maxLevel + 5) / lvl)
                for _, eff in ipairs(sp.eff) do if type(eff) == "table" and eff[6] then eff[6] = eff[6] * m end end
            end
        end
        return s, Prepare(s, e.variant)
    end
    if name == "derived.speedBuff" and value == "other" then
        -- Might of Stormwind's haste the other way: put back when it was taken off, taken off when not.
        local s = Copy(e.setup)
        s.model, s.classStats = e.setup.model, e.setup.classStats
        local b = Sim.Buffs and Sim.Buffs.AsBuff and Sim.Buffs.AsBuff(Sim.SPEED_BUFF) or {}
        local off = false
        for _, id in ipairs(s.buffs and s.buffs.subtracted or {}) do if id == Sim.SPEED_BUFF then off = true end end
        local st = s.stats
        for _, k in ipairs({ "haste", "castHaste" }) do
            local m = 1 + (b[k] or 15) / 100
            st[k] = (1 + (st[k] or 0) / 100) * (off and m or 1 / m) * 100 - 100
        end
        return s, Prepare(s, e.variant)
    end
    local key = type(name) == "string" and name:match("^talent%.%u+%.(.+)$")
    if key then
        local s = Copy(e.setup)
        s.model, s.classStats = e.setup.model, e.setup.classStats
        local rank = s.talents and s.talents[key] or 0
        if type(value) == "table" and rank > 0 then s.tv[key] = value[min(rank, #value)] or s.tv[key] end
        return s, Prepare(s, e.variant)
    end
    if name == TARGET then
        local s = Copy(e.setup)
        s.model, s.classStats = e.setup.model, e.setup.classStats
        s.target.level = s.target.level + value
        s.target.armor = Sim.TargetArmor(s.target.level)
        return s, Prepare(s, e.variant)
    end
    return e.setup, Prepare(e.setup, e.variant, { [name] = value })
end
local SIDES = { "low", "high" }
local DIRS = { 1, -1 }

-- Which comparisons can flip, so get the range pass. A gain is clear (it skips the pass and is
-- shown as it is, with its rules' names) when it lies more than RANGE_CLEAR errors from zero and
-- from every other item's gain for the same slot. The error is the gain's paired error with the
-- base run's own noise added (the gain x the base's relative error, in quadrature); against
-- another item, both errors in quadrature. 4 errors: the known flips (a Forever two-hander
-- 3.8 -> 3.3 s at 3.3 errors, two rings for one slot within 3 errors of each other) are inside,
-- a gain clear by more is not moved across zero by any rule end measured so far. A stat weight
-- the same way (the estimate's flips come from the weights near zero). Returns { [j] = true }.
Sim.RANGE_CLEAR = 4
local function FlipCandidates(list)
    local want = {}
    local m = list[1].acc.mean
    if not (m > 0) then return want end
    local rel = SE(list[1].acc) / m
    if rel ~= rel or rel == huge then rel = 0 end
    local K = Sim.RANGE_CLEAR
    local gains = {}
    local Step = ns.Data.Step
    for j = 2, #list do
        local e = list[j]
        -- A pause every 8 entries (a Best in Slot search's list is long).
        if j % 8 == 0 then Step() end
        -- The seed blocks' own bases (opts.blocks) sit beside the first: no comparison of their own.
        if e.diff then
        local pct = e.diff.mean / m * 100
        local err = SE(e.diff) / m * 100
        if err ~= err or err == huge then err = 0 end
        err = sqrt(err * err + (pct * rel) ^ 2)
        if abs(pct) <= K * err then want[j] = true end
        if e.item then gains[#gains + 1] = { j = j, pct = pct, err = err, item = e.item[1], slot = e.item[2] } end
        end
    end
    for a = 1, #gains do
        -- Each item against the rest: a pause per item.
        Step()
        for c = a + 1, #gains do
            local ga, gc = gains[a], gains[c]
            if ga.item ~= gc.item and ga.slot == gc.slot and abs(ga.pct - gc.pct) <= K * sqrt(ga.err ^ 2 + gc.err ^ 2) then
                want[ga.j], want[gc.j] = true, true
            end
        end
    end
    return want
end

-- The range pass: each ranged rule (`names`) is pinned at an end of its range that is not its
-- value, the main run's fights are played again (the base and the comparisons that can flip,
-- `want`, whose plan reads the rule), and each comparison moves by the mean paired change. An end
-- at the rule's own value is the main run. Returns { [rule] = { low = { [key] = { pct, se } } or
-- MAIN, high = ... } } or nil when stopped; a clear comparison has no entry.
local function RangePass(list, names, n, m, seed, f, want)
    local Step = ns.Data.Step
    local k = min(n, Sim.RANGE_FIGHTS)
    local ranges = {}
    for _, name in ipairs(names) do
        local best, lo, hi = RangeOf(name)
        local ends = {}
        for _, side in ipairs(SIDES) do
            local value = side == "low" and lo or hi
            if SameValue(value, best) then
                ends[side] = MAIN
            else
                local runs = {}
                for j, e in ipairs(list) do
                    -- On its own seed block (opts.blocks), as in the main run, so the pairing holds.
                    local r = { acc = Acc(), shift = Acc(), block = e.block }
                    -- The base and its copies on the other seed blocks are played again whenever the
                    -- rule is read: each comparison pairs with its own block's base.
                    if (j == 1 or e.key:sub(1, 4) == "base" or want[j]) and Uses(e.plan, name) then
                        r.setup, r.plan = EndPlan(e, name, value)
                        -- A plan is built per entry (each seed block's base too): a pause after each.
                        Step()
                        if stopAsked then return nil end
                    else
                        r.same = e.hist
                    end
                    runs[j] = r
                end
                for i = 1, k do
                    if stopAsked then return nil end
                    FightAll(runs, seed, i, f)
                    local b = list[1].hist[i]
                    Add(runs[1].shift, runs[1].last - b)
                    for j = 2, #runs do
                        -- Its block's base (list[1] .. list[nb] are the bases, in block order).
                        local bj = (list[j].block or 0) + 1
                        Add(runs[j].shift, (runs[j].last - runs[bj].last) - (list[j].hist[i] - list[bj].hist[i]))
                    end
                    Step()
                end
                local bm = m + runs[1].shift.mean
                local out = {}
                for j = 2, #runs do
                    if want[j] then
                        local sh = runs[j].shift
                        out[list[j].key] = { pct = bm > 0 and (list[j].diff.mean + sh.mean) / bm * 100 or 0,
                            se = (bm > 0 and k > 1) and SE(sh) / bm * 100 or 0 }
                    end
                end
                ends[side] = out
            end
        end
        ranges[name] = ends
    end
    return ranges
end

-- Does a figure flip between a rule's ends? Its signs differ, the move between the ends is
-- beyond the range pass's own noise (2 x its error: seLo / seHi, 0 for the main run's end), and
-- at least one end is a clear gain or loss (beyond 2 x `err`, the figure's own error).
local function Flips(lo, hi, err, seLo, seHi)
    if lo * hi >= 0 then return false end
    if abs(hi - lo) <= 2 * sqrt(seLo * seLo + seHi * seHi) then return false end
    return max(abs(lo), abs(hi)) > 2 * err
end
Sim.RangeFlips = Flips

-- Fights the screen (a uniform rule's share of DPS) replays.
Sim.SCREEN_FIGHTS = 60

-- Screen: how much rule `name` moves DPS at all. The first setup of the run whose plan reads it
-- (the base when it does) is played alone at each end that is not the rule's value, paired with
-- its main-run fights (its kept DPS): the share of its DPS it moves, plus 2 errors (the largest
-- end). 0 when the rule has no range. nil when stopped.
local function Screen(list, name, n, seed, f)
    if name ~= TARGET and Sim.Rules.Width(name) <= 0 then return 0 end
    local e
    for _, x in ipairs(list) do if Uses(x.plan, name) then e = x break end end
    if not e then return 0 end
    local best, lo, hi = RangeOf(name)
    local k = min(n, Sim.SCREEN_FIGHTS)
    local m = e.acc.mean
    local worst = 0
    for _, value in ipairs({ lo, hi }) do
        if not SameValue(value, best) then
            local rs, rp = EndPlan(e, name, value)
            local r = { setup = rs, plan = rp, acc = Acc() }
            if stopAsked then return nil end
            local one, shift = { r }, Acc()
            for i = 1, k do
                if stopAsked then return nil end
                FightAll(one, seed, i, f)
                Add(shift, r.last - e.hist[i])
                ns.Data.Step()
            end
            local se = k > 1 and SE(shift) or abs(shift.mean)
            if m > 0 then worst = max(worst, (abs(shift.mean) + 2 * se) / m) end
        end
    end
    return worst
end

-- Rules narrower than this (Rules.Width: the ends' gap against the value) are not played.
Sim.RANGE_NARROW = 0.02

-- Narrowness: does rule `name` need its ends played for this run? Most rules act on one part of
-- the damage (a talent on crits, the rage factor on what rage buys, the hit suppression on hit),
-- so a gain can move far more than DPS does: their ends are played whenever any comparison of the
-- run reads them and their range is at least RANGE_NARROW wide (the main-hand and off-hand rage
-- factors, 1 % wide, are not: they move a gain by about 1 % of itself). A rule marked `uniform`
-- moves every swing alike (the speed baseline): the screen measures the share s of DPS it moves,
-- every gain moves by at most s x |gain| (the old and the new weapon alike) and can flip only
-- when |gain| is within that plus 2 errors, two items' order for one slot only when their
-- difference is within both bounds plus 2 errors; the stat weights move with DPS (no weight ends).
local function NeedsEnds(name, list, moved, want)
    local _, _, side = Sim.Rules.Get(name)
    local uniform = side and side.uniform
    local width = name == TARGET and 1 or Sim.Rules.Width(name)
    if width < Sim.RANGE_NARROW then return false end
    local gains = {}
    for j = 2, #list do
        local e = list[j]
        if want[j] and (Uses(e.plan, name) or Uses(list[1].plan, name)) then
            if not uniform then return true end
            if e.item and moved and moved > 0 then
                local m = list[1].acc.mean
                local pct = m > 0 and e.diff.mean / m * 100 or 0
                local err = m > 0 and SE(e.diff) / m * 100 or 0
                local bound = moved * abs(pct)
                if abs(pct) <= bound + 2 * err then return true end
                gains[#gains + 1] = { pct = pct, err = err, b = bound, item = e.item[1], slot = e.item[2] }
            end
        end
    end
    for a = 1, #gains do
        for c = a + 1, #gains do
            local ga, gc = gains[a], gains[c]
            if ga.item ~= gc.item and ga.slot == gc.slot
                and abs(ga.pct - gc.pct) <= ga.b + gc.b + 2 * sqrt(ga.err ^ 2 + gc.err ^ 2) then return true end
        end
    end
    return false
end

-- The work of one run (inside a Data.Background job, or called directly
-- by tests). Returns the result table.
-- Ranges (on unless opts.ranges == false): every unconfirmed rule with a sourced range that a
-- plan of this run reads, and that is not too narrow to flip anything (NeedsEnds), is evaluated at
-- its ends (RangePass); the gains carry range / rangeFlips / rankFlips.
function Sim.Execute(setup, opts)
    opts = opts or {}
    stopAsked = false
    Sim.NoteCurveTalents(setup)
    Sim.RecordDerived(setup)
    local seed = opts.seed or 1
    local f = NewFight()
    local maxFights = opts.fights or Sim.MAX_FIGHTS
    local minFights = min(opts.minFights or Sim.MIN_FIGHTS, maxFights)
    local target = opts.error or Sim.TARGET_ERROR
    state.phase = "variants"
    local variant, variants = opts.variant, nil
    if variant == nil then variant = setup.variant end   -- the setup's pin ("Played as")
    local forced = variant ~= nil
    if not variant then variant, variants = PickVariant(setup, seed, f) end
    if stopAsked then return nil end
    -- The setup phase pauses (Data.Step) between its pieces: every item swap
    -- and stat step reads the game and prepares a plan, so a long item list is
    -- spread over frames like the fights are.
    state.phase = "setup"
    local Step = ns.Data.Step
    local base = { key = "base", setup = setup, variant = variant, plan = Prepare(setup, variant), acc = Acc(), shares = {}, outcomes = {} }
    Step()
    local list = { base }
    local comps = {}
    local nb = max(1, floor(Num(opts.blocks) or 1))
    local bases = { base }
    for b = 2, nb do
        bases[b] = { key = "base" .. b, setup = setup, variant = variant, plan = base.plan, acc = Acc(), block = b - 1 }
        list[#list + 1] = bases[b]
    end
    local nItems = 0
    for n, item in ipairs(opts.items or {}) do
        if stopAsked then return nil end
        -- An item { id, slot }, or several swapped together { combo = { { id, slot }, ... } }
        -- (Best in Slot: a set's pieces, a pair or triple of swaps), measured as one.
        local s, why = setup, nil
        local combo = item.combo
        if combo then
            for _, mv in ipairs(combo) do
                s, why = Sim.WithItem(s, mv[1], mv[2])
                Step()
                if not s then break end
            end
            item = combo[1] or item
        else
            s, why = Sim.WithItem(setup, item[1], item[2])
            Step()
        end
        local key = combo and ("c" .. n) or ("i" .. tostring(item[1]) .. ":" .. tostring(item[2]))
        if s then
            -- A weapon swap with the variant picked for you: its own best variant (a two-hander
            -- against dual wield, an imbue that follows the weapon), picked as the base's was.
            local v = variant
            if not forced and SwapsHand(item, combo) then
                v = PickVariant(s, seed, f, true) or variant
                if stopAsked then return nil end
            end
            local e = { key = key, item = item, combo = combo, setup = s, base = setup, variant = v, plan = Prepare(s, v), acc = Acc(), diff = Acc(),
                block = nItems % nb }
            nItems = nItems + 1
            list[#list + 1] = e
            comps[#comps + 1] = e
            Step()
        else
            comps[#comps + 1] = { key = key, item = item, combo = combo, why = why }
        end
    end
    if opts.weights then
        local stats = setup.model.weightStats or { "ap", "crit", "hit" }
        if type(stats) == "function" then stats = stats(setup) end
        for _, stat in ipairs(stats) do
            for _, dir in ipairs(DIRS) do
                if stopAsked then return nil end
                local step = Sim.WEIGHT_STEP[stat] or 10
                local s = Copy(setup)
                s.model, s.classStats = setup.model, setup.classStats
                Sim.AddStats(s, { [stat] = step * dir }, 1, true)
                Step()
                local e = { key = (dir > 0 and "w" or "d") .. stat, stat = stat, step = step, down = dir < 0 or nil, setup = s,
                    variant = variant, plan = Prepare(s, variant), acc = Acc(), diff = Acc() }
                list[#list + 1] = e
                comps[#comps + 1] = e
                Step()
            end
        end
    end
    -- The ranged rules the plans read: their main-run fights are kept for the range pass.
    local rangeNames = {}
    if opts.ranges ~= false and #comps > 0 then
        local seen = {}
        for _, e in ipairs(list) do
            for _, name in ipairs(Sim.Rules.RangedOf(e.plan)) do
                if not seen[name] then seen[name] = true rangeNames[#rangeNames + 1] = name end
            end
            Step()
        end
        -- A target the game did not tell: the level is a ranged input too.
        if setup.targetUnknown then rangeNames[#rangeNames + 1] = TARGET end
        if rangeNames[1] then for _, e in ipairs(list) do e.hist = {} end end
    end
    state.phase = "fights"
    local n = 0
    for i = 1, maxFights do
        if stopAsked then return nil end
        FightAll(list, seed, i, f)
        for j = 2, #list do
            local e = list[j]
            if e.diff then
                Add(e.diff, e.last - bases[(e.block or 0) + 1].last)
            end
        end
        n = i
        state.fights = i
        state.progress = i / maxFights
        ns.Data.Step()
        if i >= minFights then
            local m = base.acc.mean
            local done = m > 0 and SE(base.acc) / m * 100 < target
            for j = 2, #list do
                if done and m > 0 and list[j].diff and SE(list[j].diff) / m * 100 >= target then done = false end
            end
            if done then break end
        end
    end
    local m = base.acc.mean
    local ranges
    if rangeNames[1] then
        local need = {}
        local want = FlipCandidates(list)
        ns.Data.Step()
        state.phase = "ranges"
        for _, name in ipairs(next(want) and rangeNames or {}) do
            ns.Data.Step()
            -- The screen only for a uniform rule (NeedsEnds' bound).
            local _, _, side = Sim.Rules.Get(name)
            local moved = side and side.uniform and Screen(list, name, n, seed, f) or nil
            if stopAsked then return nil end
            if NeedsEnds(name, list, moved, want) then need[#need + 1] = name end
        end
        state.phase = "ranges"
        ranges = RangePass(list, need, n, m, seed, f, want)
        if stopAsked then return nil end
    end
    local result = { dps = m, err = SE(base.acc), fights = n, variant = variant, variants = variants,
        model = ModelVersion(setup.model), spec = setup.spec, fp = setup.fp, label = setup.buffs and setup.buffs.label,
        preset = setup.mods and setup.mods.preset or "none", presetLabel = Sim.PresetLabel(setup),
        damageOnly = setup.model.damageOnly and setup.model.damageOnly[setup.spec] or nil,
        -- what the run could not count ("effect not counted"), extras; an estimate's ≈ note
        notes = setup.estimate and Sim.NotesWith(setup.notes, Sim.ESTIMATE_NOTE) or setup.notes,
        estimate = setup.estimate and true or nil,   -- Forever spell values not read from the game's text (≈)
        shares = {}, outcomes = {}, gains = {}, weights = {} }
    -- Rules this run depends on that are not confirmed on this client, or whose value the code
    -- does not apply (Sim.Rules): their names and families (rage, hitcrit, dotcrit, poison, ...).
    -- Saved with the run (Sim.Save); each gain keeps its own (Sim.RuleFields, RuleTokens), and
    -- Loot.Gain marks a gain whose sign or rank flips between a rule's ends "+?" and carries the
    -- names of the rest for the tooltip.
    local unconf, unNames, unFams = Sim.Rules.Unconfirmed(base.plan)
    if unconf then result.rules = { names = unNames, families = unFams } end
    local total = 0
    for _, v in pairs(base.shares) do total = total + v end
    for k, v in pairs(base.shares) do result.shares[k] = total > 0 and v / total or 0 end
    for k, o in pairs(base.outcomes) do
        local all = 0
        for j = 1, 8 do all = all + o[j] end
        result.outcomes[k] = { n = all, miss = o[MISS] / max(1, all), dodge = o[DODGE] / max(1, all),
            crit = o[CRIT] / max(1, all), glance = o[GLANCE] / max(1, all), resist = o[RESIST] / max(1, all) }
    end
    result.left = n > 0 and (base.left or 0) / n or 0
    -- What an item's proc would see in this setup (Sim.ProcEstimate): landed melee hits per
    -- second per hand, an average main-hand white swing, the weapons' speeds, the spell hit chance.
    if (base.time or 0) > 0 then
        local wo, wd = base.outcomes.white, base.shares.white
        local swings = 0
        if wo then for j = 1, 8 do swings = swings + wo[j] end end
        result.procCtx = { mh = base.landMH / base.time, oh = base.landOH / base.time,
            swing = swings > 0 and (wd or 0) / swings or 0, mhSpeed = setup.mh and setup.mh.speed or 0,
            ohSpeed = setup.oh and setup.oh.speed or 0, spellHit = (base.plan.spellHit or 100) / 100 }
    end
    local words = Sim.SetupGainFlags(setup)
    for _, e in ipairs(comps) do
        -- Each comparison's rule fields read its plans' rules: a pause between them.
        Step()
        if e.item then
            if e.why then
                result.gains[#result.gains + 1] = { item = e.item[1], slot = e.item[2], why = e.why, combo = e.combo }
            else
                -- notes / flags: set bonuses the swap breaks or completes (SimSets), "effect not counted".
                local g = { item = e.item[1], slot = e.item[2], dps = e.diff.mean,
                    pct = m > 0 and e.diff.mean / m * 100 or 0, err = m > 0 and SE(e.diff) / m * 100 or huge,
                    notes = e.setup.gainNotes, flags = Sim.GainFlags(e.setup, setup, words), combo = e.combo,
                    variant = e.variant ~= variant and e.variant or nil }
                Sim.RuleFields(g, base.plan, e.plan, ranges, e.key, g.pct, g.err, setup.targetUnknown)
                result.gains[#result.gains + 1] = g
            end
        elseif e.stat then
            local wt = result.weights[e.stat]
            if not wt then wt = {} result.weights[e.stat] = wt end
            local pct = m > 0 and e.diff.mean / m * 100 or 0
            if e.down then
                -- DPS lost per point taken away (a positive weight when the stat helps).
                wt.wd, wt.errd = -e.diff.mean / e.step, SE(e.diff) / e.step
            else
                wt.w, wt.err = e.diff.mean / e.step, SE(e.diff) / e.step
                Sim.RuleFields(wt, base.plan, e.plan, ranges, e.key, pct, m > 0 and SE(e.diff) / m * 100 or huge, setup.targetUnknown)
                -- The weight at a range's ends, per point (the estimate's flips).
                if wt.range then
                    for _, r in pairs(wt.range) do r.wLow, r.wHigh = r.low / 100 * m / e.step, r.high / 100 * m / e.step end
                end
            end
        end
    end
    -- Rankings that change between a range's two ends: each gain whose order against another
    -- item for the same slot flips (Flips on their difference) carries rankFlips[rule];
    -- result.rangeOrderFlips[rule].
    -- The last comparison's fields end a stretch of their own.
    Step()
    if ranges then
        local gains = result.gains
        for name in pairs(ranges) do
            for a = 1, #gains do
                -- Each item against the rest of its slot: a pause per item.
                Step()
                local ga = gains[a]
                local ra = ga.range and ga.range[name]
                for b = a + 1, ra and #gains or 0 do
                    local gb = gains[b]
                    local rb = gb.range and gb.range[name]
                    -- Candidates for the same slot: the choice the order decides.
                    if rb and gb.item ~= ga.item and gb.slot == ga.slot then
                        if Flips(ra.low - rb.low, ra.high - rb.high, sqrt(ga.err * ga.err + gb.err * gb.err),
                            sqrt(ra.seLow ^ 2 + rb.seLow ^ 2), sqrt(ra.seHigh ^ 2 + rb.seHigh ^ 2)) then
                            ga.rankFlips = ga.rankFlips or {}
                            gb.rankFlips = gb.rankFlips or {}
                            ga.rankFlips[name], gb.rankFlips[name] = true, true
                            result.rangeOrderFlips = result.rangeOrderFlips or {}
                            result.rangeOrderFlips[name] = true
                        end
                    end
                end
            end
        end
    end
    return result
end

-- The rule fields of one comparison (a gain or a weight) of Sim.Execute:
--   rules = { names = {...}, families = { rage = true, ... } }: unconfirmed rules either plan used;
--   range = { [rule] = { low, high, seLow, seHigh } } (% of DPS at the rule's ends, with the range
--   pass's own error) and rangeFlips = { [rule] = true } when one end is a gain and the other a
--   loss (Flips: the move beyond the range pass's noise, one end beyond 2 errors).
--   Nothing is set when all is confirmed. pct, err: the comparison's main figures.
-- The flip fields' shapes (tables, never counts; a reader tests them with next() / [1]):
--   rangeFlips = { [rule] = true }  its sign flips at that rule's ends (set here);
--   rankFlips  = { [rule] = true }  its order against another item for the same slot flips (Execute);
--   ruleFlips  = { rule, ... }      a list: a saved gain's flips read back (Sim.Gain: "!" and "^"
--                                   tokens) and the estimate's (Loot.EstimateFlips).
--   A gain that flips nowhere has none of them (nil, never an empty table).
function Sim.RuleFields(g, basePlan, plan, ranges, key, pct, err, targetUnknown)
    local unconf, names, fams = Sim.Rules.Unconfirmed({ basePlan, plan })
    -- An unknown target level (Sim.TARGET) is evaluated like a ranged rule.
    if targetUnknown then
        names[#names + 1] = TARGET
        fams.target = true
        unconf = true
    end
    if not unconf then return end
    g.rules = { names = names, families = fams }
    if not ranges then return end
    pct, err = pct or g.pct or 0, err or g.err or 0
    if err ~= err or err == huge then err = 0 end
    for _, name in ipairs(names) do
        local ends = ranges[name]
        local lo = ends and (ends.low == MAIN and MAIN or (ends.low and ends.low[key]))
        local hi = ends and (ends.high == MAIN and MAIN or (ends.high and ends.high[key]))
        if lo and hi then
            local loPct, loSe = lo == MAIN and pct or lo.pct, lo == MAIN and 0 or lo.se
            local hiPct, hiSe = hi == MAIN and pct or hi.pct, hi == MAIN and 0 or hi.se
            g.range = g.range or {}
            g.range[name] = { low = loPct, high = hiPct, seLow = loSe, seHigh = hiSe }
            if Flips(loPct, hiPct, err, loSe, hiSe) then
                g.rangeFlips = g.rangeFlips or {}
                g.rangeFlips[name] = true
            end
        end
    end
end

-- Starts a run as a background job. setup: Sim.CurrentSetup() or a changed
-- copy; opts: fights, error, length, seed, items = { { itemId, slot }, ... },
-- weights (true: stat weights too), variant (force one), save (default true).
-- onDone(result) once the job has ended (after it left the queue, so onDone
-- may start the next run: a chain); onDone(nil, "stopped") when Sim.Stop or a
-- newer Run ended it. Returns true, or false + why ("combat": never starts in
-- combat, "setup": no setup).
local runSerial = 0
function Sim.Run(setup, opts, onDone)
    opts = opts or {}
    if InCombat() then return false, "combat" end
    if not setup then return false, "setup" end
    if Sim.MissingWeapon(setup) then return false, "nomh" end
    -- The old run's onDone may start another one: stop until none runs.
    for _ = 1, 8 do
        if not state.running then break end
        Sim.Stop()
    end
    if state.running then return false, "busy" end
    -- The length and a forced variant are part of the fingerprint.
    -- A run's own variant (forced as it is, listed or not), else the setup's pin ("Played as",
    -- checked against the model's list by Sim.CurrentSetup).
    local pinned = opts.variant
    if pinned == nil then pinned = setup.variant end
    if (opts.length and opts.length ~= setup.length) or pinned ~= setup.variant then
        setup.length = opts.length or setup.length
        setup.variant = pinned
        if setup.fp then setup.fp = Sim.SetupPrint(setup) end
    end
    runSerial = runSerial + 1
    local token = runSerial
    state.running, state.progress, state.phase, state.fights = true, 0, "queued", 0
    state.label = setup.buffs and setup.buffs.label or nil
    state.preset, state.presetLabel = setup.mods and setup.mods.preset or "none", Sim.PresetLabel(setup)
    state.onDone, state.token = onDone, token
    stopAsked = false
    local result
    local function Work()
        result = Sim.Execute(setup, opts)
    end
    -- After the job has left Data's queue (so a chained Run queues normally).
    local function Done()
        if state.token ~= token then return end
        state.running = false
        state.phase = result and "done" or "stopped"
        state.progress = result and 1 or state.progress
        state.onDone, state.token = nil, nil
        if result and opts.save ~= false then Sim.Save(result) end
        if ns.Data then ns.Data.Changed("lootSim") end
        -- What the caller does with the result (Best in Slot starts its next run) comes on the next
        -- frame: in the frame of the run's last slice it went past the frame rule.
        if onDone then
            local after = ns.Data and ns.Data.AfterFrame
            local why = not result and "stopped" or nil
            if after then after(function() onDone(result, why) end) else ns.SafeCall(onDone, result, why) end
        end
    end
    ns.Data.Background(JOB, Work, nil, { budget = Sim.Budget, paused = InCombat, done = Done })
    return true
end

---------------------------------------------------------------------------
-- Saved results (store `lootSim`, Store.lua): packed strings per fingerprint
---------------------------------------------------------------------------
local function CharStore(create)
    local d = ns.DB and ns.DB()
    if type(d) ~= "table" then return nil end
    if type(d.lootSim) ~= "table" then
        if not create then return nil end
        d.lootSim = {}
    end
    local key = ns.Store and ns.Store.CharKey and ns.Store.CharKey()
    if not key then return nil end
    local c = d.lootSim[key]
    if type(c) ~= "table" then
        if not create then return nil end
        c = {}
        d.lootSim[key] = c
    end
    for _, k in ipairs({ "runs", "gains", "weights", "bis", "checks", "order" }) do
        if type(c[k]) ~= "table" then c[k] = {} end
    end
    return c
end
Sim.CharStore = CharStore

local function Fmt(v) return string.format("%.4g", v) end

-- Keeps the newest MAX_PRINTS fingerprints; the oldest one's results go.
local function Touch(c, fp)
    for i = #c.order, 1, -1 do if c.order[i] == fp then table.remove(c.order, i) end end
    c.order[#c.order + 1] = fp
    while #c.order > Sim.MAX_PRINTS do
        local old = table.remove(c.order, 1)
        c.runs[old], c.gains[old], c.weights[old] = nil, nil, nil
    end
end

-- The run's miss / dodge / crit line: the white swings when there are any
-- (the melee table), else every ability that dealt damage, weighted by its
-- number of attempts (casters: all their spells, not one picked at random).
-- Returns { miss, dodge, crit } or nil.
function Sim.OutcomeLine(result)
    local oc = result and result.outcomes
    if type(oc) ~= "table" then return nil end
    local w = oc.white
    if w and (w.n == nil or w.n > 0) then return { miss = w.miss, dodge = w.dodge, crit = w.crit } end
    local n, miss, dodge, crit = 0, 0, 0, 0
    local shares = result.shares or {}
    for k, o in pairs(oc) do
        local c = o.n or 0
        if c > 0 and (shares[k] or 0) > 0 then
            n = n + c
            -- A spell's miss is a full resist.
            miss, dodge, crit = miss + (o.miss + (o.resist or 0)) * c, dodge + o.dodge * c, crit + o.crit * c
        end
    end
    if n == 0 then return nil end
    return { miss = miss / n, dodge = dodge / n, crit = crit / n }
end

-- A gain's rule tokens (8th field of a saved gain, "+" between them): "!rule" its sign flips
-- between the rule's ends, "^rule" its rank against another item does, "@rule" it depends on
-- an unconfirmed rule the run record (12th field) does not name.
local function RuleTokens(g, runNames)
    local out
    local function put(tok)
        out = out or {}
        out[#out + 1] = tok
    end
    for name in pairs(g.rangeFlips or {}) do put("!" .. name) end
    for name in pairs(g.rankFlips or {}) do put("^" .. name) end
    if g.rules then
        for _, name in ipairs(g.rules.names) do if not runNames[name] then put("@" .. name) end end
    end
    if not out then return "" end
    table.sort(out)
    return table.concat(out, "+")
end
Sim.RuleTokens = RuleTokens

-- Writes a run's result: "at|model|dps|err|fights|share,...|miss:dodge:crit|left".
function Sim.Save(result)
    local c = CharStore(true)
    if not c or not result.fp then return end
    local fp = result.fp
    local shares = {}
    for k, v in pairs(result.shares) do shares[#shares + 1] = k .. ":" .. Fmt(v) end
    table.sort(shares)
    local w = Sim.OutcomeLine(result)
    c.runs[fp] = table.concat({ time(), result.model, Fmt(result.dps), Fmt(result.err), result.fights,
        table.concat(shares, ","), w and (Fmt(w.miss) .. ":" .. Fmt(w.dodge) .. ":" .. Fmt(w.crit)) or "",
        Fmt(result.left or 0), result.label and "b" or "", (result.preset and result.preset ~= "none") and result.preset or "" }, "|")
        -- An 11th field ("e" on an estimate; older readers stop at the 10th), a 12th: the unconfirmed
        -- rules the run read ("+" between them), a 13th: what an item's proc would see
        -- (procCtx: mh/oh landed hits per s, swing, mhSpeed/ohSpeed, spellHit).
        -- Fields left empty at the end are not written (a plain run keeps 10).
        .. ((result.estimate or result.rules or result.procCtx) and ("|" .. (result.estimate and "e" or "")) or "")
        .. ((result.rules or result.procCtx) and ("|" .. (result.rules and table.concat(result.rules.names, "+") or "")) or "")
        .. (result.procCtx and ("|" .. table.concat({ Fmt(result.procCtx.mh), Fmt(result.procCtx.oh), Fmt(result.procCtx.swing),
            Fmt(result.procCtx.mhSpeed), Fmt(result.procCtx.ohSpeed), Fmt(result.procCtx.spellHit) }, "/")) or "")
    c.v = result.model
    local runNames = {}
    for _, name in ipairs(result.rules and result.rules.names or {}) do runNames[name] = true end
    if #result.gains > 0 then
        local have = {}
        for part in (c.gains[fp] or ""):gmatch("[^,]+") do
            local id, slot = part:match("^(%d+):(%d+):")
            if id then have[id .. ":" .. slot] = part end
        end
        for _, g in ipairs(result.gains) do
            -- Several items swapped together are no one item's gain: never saved.
            if g.pct and not g.combo then
                -- 7th field (optional): the swap's set flags ("b3;c4x": breaks 3, completes 4, not counted);
                -- 8th: its rule tokens (RuleTokens), only when it has any.
                local toks = RuleTokens(g, runNames)
                have[g.item .. ":" .. g.slot] = table.concat({ g.item, g.slot, Fmt(g.pct), Fmt(g.err), result.model, Fmt(g.dps),
                    g.flags or "" }, ":") .. (toks ~= "" and (":" .. toks) or "")
            end
        end
        local parts = {}
        for _, v in pairs(have) do parts[#parts + 1] = v end
        table.sort(parts)
        c.gains[fp] = table.concat(parts, ",")
    end
    if next(result.weights) then
        -- "stat:w:err:wd:errd" (up and down side; older records have the up side only), then the
        -- unconfirmed rules the weights read ("+") and the weights at ranged rules' ends
        -- ("rule/stat/wLow/wHigh", "," between them).
        local parts, names, ends, seen = {}, {}, {}, {}
        for stat, wt in pairs(result.weights) do
            parts[#parts + 1] = stat .. ":" .. Fmt(wt.w or 0) .. ":" .. Fmt(wt.err or 0)
                .. (wt.wd and (":" .. Fmt(wt.wd) .. ":" .. Fmt(wt.errd or 0)) or "")
            for _, name in ipairs(wt.rules and wt.rules.names or {}) do
                if not seen[name] then seen[name] = true names[#names + 1] = name end
            end
            for name, r in pairs(wt.range or {}) do
                if r.wLow then ends[#ends + 1] = name .. "/" .. stat .. "/" .. Fmt(r.wLow) .. "/" .. Fmt(r.wHigh) end
            end
        end
        table.sort(parts)
        table.sort(names)
        table.sort(ends)
        c.weights[fp] = result.model .. "|" .. time() .. "|" .. table.concat(parts, ",")
            .. ((names[1] or ends[1]) and ("|" .. table.concat(names, "+") .. "|" .. table.concat(ends, ",")) or "")
    end
    Touch(c, fp)
end

-- The target: the one place that decides it (CurrentSetup, the fingerprint, the gains' note).
-- By context: boss level (your level + 3) in a dungeon or a raid, your own level elsewhere; read
-- once until the next loading screen. Unknown (the game hid or failed the instance's kind): your
-- own level, and the gains treat the target as a ranged input (own level to +3, Sim.TARGET).
local ctxOffset, ctxKnown
function Sim.ContextTargetOffset()
    if ctxOffset == nil then
        local ok, _, kind = false, nil, nil
        if GetInstanceInfo then ok, _, kind = pcall(GetInstanceInfo) end
        ctxKnown = ok and kind ~= nil and S.IsReadable(kind) or false
        if not ctxKnown then kind = nil end
        ctxOffset = (kind == "party" or kind == "raid") and 3 or 0
    end
    return ctxOffset, ctxKnown
end

-- A run's target offset (0-3), whether it is known, and where it comes from ("options" or
-- "context"). opts: the run options (targetOffset wins).
function Sim.TargetOf(opts)
    if opts and opts.targetOffset then return max(0, min(3, floor(opts.targetOffset))), true, "options" end
    local off, known = Sim.ContextTargetOffset()
    return off, known, "context"
end

---------------------------------------------------------------------------
-- Fingerprint of you now (cached until gear, talents or level change)
---------------------------------------------------------------------------
-- opts: the run options as for CurrentSetup (targetOffset, front, length);
-- one cached print per set of options.
-- A refusal is cached too (false + why): gain lookups for a refused setup do
-- not read the whole character again; the same events clear both.
-- No options and empty ones ({}, Best in Slot's defaults) are one key: one
-- character read serves the Loot page and Best in Slot.
local printCache, printModel, printDamageOnly, printFlags = {}, {}, {}, {}
-- The spec each print was made for (the talents' pick or the override): Loot goals read it.
local printSpec = {}
local printSkill = {}
local printAsked = {}   -- key -> the options asked for since the last change (re-read after an event)
local NO_OPTS = {}
local TARGET_KEY = { [true] = { [0] = "0", "1", "2", "3" }, [false] = { [0] = "0?", "1?", "2?", "3?" } }
local function PrintKey(opts)
    opts = opts or NO_OPTS
    -- Sim.TargetOf, inlined (every gain read asks for the fingerprint).
    local off, known
    if opts.targetOffset then
        off, known = max(0, min(3, floor(opts.targetOffset))), true
    else
        if ctxOffset == nil then Sim.ContextTargetOffset() end
        off, known = ctxOffset, ctxKnown
    end
    return TARGET_KEY[known and true or false][off] .. (opts.front and "f" or "b") .. tostring(opts.length or 180)
        .. ":" .. tostring(opts.spec or "") .. ":" .. tostring(opts.variant or "")
        .. ":" .. (Sim.Buffs and Sim.Buffs.Key(opts.mods) or "")
end
-- The inputs a refusal or a guess rests on, as bits: does each getter answer a number? A cached
-- print is checked against them at most every PROBE_EVERY seconds; a change (a getter that now
-- answers nothing, or reads again) drops every cached print, so a gain never stays firm on an
-- input that stopped reading (nor "?" on one that came back) until the next gear event.
Sim.PROBE_EVERY = 2
local function Answers(fn, a)
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn, a)
    return ok and type(v) == "number"
end
function Sim.ReadProbe()
    local b = 0
    if Answers(GetHitModifier) then b = b + 1 end
    if Answers(GetSpellHitModifier) then b = b + 2 end
    if Answers(GetSpellBonusDamage, 2) then b = b + 4 end
    if Answers(GetSpellCritChance, 2) then b = b + 8 end
    if Answers(UnitAttackBothHands, "player") then b = b + 16 end
    if type(IsPlayerSpell) == "function" or type(IsSpellKnown) == "function" then b = b + 32 end
    if Answers(GetManaRegen) then b = b + 64 end
    return b
end
local probeBits, probeAt = nil, -math.huge

function Sim.Fingerprint(opts)
    local key = PrintKey(opts)
    printAsked[key] = opts or NO_OPTS
    local fp = printCache[key]
    if fp ~= nil then
        local now = type(GetTime) == "function" and GetTime() or 0
        if now - probeAt >= Sim.PROBE_EVERY then
            probeAt = now
            local bits = Sim.ReadProbe()
            if probeBits ~= nil and bits ~= probeBits then
                Sim.Invalidate()
                printAsked[key] = opts or NO_OPTS
                fp = nil
            end
            probeBits = bits
        end
    end
    if fp then return fp, printModel[key] end
    if fp == false then return nil, printModel[key] end
    if InCombat() then return nil, "combat" end
    local setup, why = Sim.CurrentSetup(opts)
    probeBits, probeAt = Sim.ReadProbe(), type(GetTime) == "function" and GetTime() or 0
    if not setup then
        printCache[key], printModel[key] = false, why
        return nil, why
    end
    printCache[key], printModel[key] = setup.fp, ModelVersion(setup.model)
    printDamageOnly[key] = (setup.model.damageOnly and setup.model.damageOnly[setup.spec]) and true or false
    printSpec[key] = setup.spec or false
    printFlags[key] = Sim.SetupGainFlags(setup) or false
    -- One record per option key, reused (a gear change reads the print again: nothing new made).
    local src = setup.sources or NO_OPTS
    local rec = printSkill[key]
    if not rec then rec = {} printSkill[key] = rec end
    rec.src, rec.read, rec.lines = src.skill, SkillReadBits(setup), setup.weaponSkills
    rec.mh, rec.oh = setup.mh and setup.mh.skillName, setup.oh and setup.oh.skillName
    return printCache[key], printModel[key]
end

-- set id -> pieces of it you wear (Sim.SetWorn), read again after the next change (the one
-- table kept: a gear change makes none).
local wornSets, wornSetsRead = {}, false
function Sim.Invalidate()
    wipe(printCache) wipe(printModel) wipe(printDamageOnly) wipe(printFlags) wipe(printAsked) wipe(printSpec)
    ctxOffset, ctxKnown = nil, nil
    wornSetsRead = false
end

-- How many pieces of set `set` you wear (the generated rows' set ids of your worn items).
function Sim.SetWorn(set)
    if not set then return 0 end
    if not wornSetsRead then
        wornSetsRead = true
        wipe(wornSets)
        local L = ns.Loot
        if type(GetInventoryItemLink) == "function" and L and L.RowEffects then
            for slot = 1, 19 do
                local link = S.Call(GetInventoryItemLink, "player", slot)
                local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
                if id then
                    local ok, _, s = pcall(L.RowEffects, id)
                    if ok and s then wornSets[s] = (wornSets[s] or 0) + 1 end
                end
            end
        end
    end
    return wornSets[set] or 0
end

-- The weapon skill record of the current setup (Sim.Fingerprint): { src, read, lines, mh, oh }.
function Sim.SkillRecord(opts)
    local fp = Sim.Fingerprint(opts)
    if not fp then return nil end
    for key, v in pairs(printCache) do
        if v == fp and printSkill[key] ~= nil then return printSkill[key] end
    end
    return nil
end

-- Which way an assumed weapon skill may move the gain of a weapon of another type than the one
-- you hold in that hand (rec: Sim.SkillRecord): "up" (your weapon's skill is assumed at its most,
-- the new type's line is read: the true gain is at or above the figure), "down" (the new type's
-- is assumed at its most, yours is read), "both" (both assumed), "none" (both read: nothing
-- assumed); nil when not such a weapon or the sheet gives the skill.
function Sim.SkillLean(rec, itemId, slot)
    if type(rec) ~= "table" then return nil end
    -- Your weapons' skill read from the skill lines (no sheet value): each line read or not.
    local fromLines = type(rec.src) == "string" and rec.src:find("skill lines", 1, true) ~= nil
    if rec.src ~= "level" and not fromLines then return nil end
    local hand = (slot == 16 and "mh") or (slot == 17 and "oh") or nil
    local worn = hand and rec[hand]
    if not worn then return nil end
    local kind, _, _, sub = Sim.WeaponKind(itemId)
    local name = kind and kind ~= "shield" and kind ~= "fishing" and sub and Sim.SKILL_BY_SUBCLASS[sub]
    if not name or name == worn then return nil end
    local newRead = type(rec.lines) == "table" and rec.lines[name] ~= nil
    local bits = type(rec.read) == "number" and rec.read or 0
    local wornRead = (hand == "mh" and bits % 2 == 1) or (hand == "oh" and bits % 8 >= 4)
        or (fromLines and type(rec.lines) == "table" and rec.lines[worn] ~= nil)
    if newRead and wornRead then return "none" end
    if newRead then return "up" end
    if wornRead then return "down" end
    return "both"
end

-- After gear, talents, spells or combat change: the prints asked for since
-- the last change are read again in a background job, so the first gain
-- shown after the event (a tooltip, the roll note) does not read the whole
-- character in its own frame. Nothing asked: nothing read.
local function Reread()
    local again = {}
    for _, o in pairs(printAsked) do again[#again + 1] = o end
    Sim.Invalidate()
    if #again == 0 or not (ns.Data and ns.Data.Background) then return end
    ns.Data.Background("sim:fingerprint", function()
        for _, o in ipairs(again) do Sim.Fingerprint(o ~= NO_OPTS and o or nil) end
    end, nil, { paused = InCombat })
end

-- True when your spec (for these options) is a tank or healer spec the model
-- simulates for damage only: its gains say "damage only". nil when unknown.
-- The setup's own gain flags (a guessed spec, an unread ranged crit, an estimate:
-- Sim.SetupGainFlags) for the current fingerprint, kept with it; nil when none or unknown.
function Sim.PrintFlags(opts)
    local fp = Sim.Fingerprint(opts)
    if not fp then return nil end
    for key, v in pairs(printCache) do
        if v == fp and printFlags[key] ~= nil then return printFlags[key] or nil end
    end
    return nil
end

-- The spec of the fingerprint of `opts` ("prot", "bear", "holy" ...), or nil without one.
function Sim.PrintSpec(opts)
    local fp = Sim.Fingerprint(opts)
    if not fp then return nil end
    for key, v in pairs(printCache) do
        if v == fp and printSpec[key] then return printSpec[key] end
    end
    return nil
end

function Sim.DamageOnly(opts)
    local fp = Sim.Fingerprint(opts)
    if not fp then return nil end
    for key, v in pairs(printCache) do
        if v == fp and printDamageOnly[key] ~= nil then return printDamageOnly[key] end
    end
    return nil
end

-- The buff preset a fingerprint's run used ("none" when the run named none;
-- nil without a run). The fingerprint holds the preset too, so a gain or a
-- weight shares its run's preset.
local function RunPreset(c, fp)
    local rec = c and c.runs and fp and c.runs[fp]
    if type(rec) ~= "string" then return nil end
    local preset = select(10, strsplit("|", rec))
    return (preset and preset ~= "") and preset or "none"
end
Sim.RunPreset = RunPreset

-- The run saved for your current fingerprint: { dps, err, fights, at, old,
-- shares = { key = share }, miss, dodge, crit, left, buffs } or nil.
function Sim.LastRun(fp, mv)
    if not fp then fp, mv = Sim.Fingerprint() end
    local c = CharStore(false)
    local rec = c and fp and c.runs[fp]
    if type(rec) ~= "string" then return nil end
    local at, model, dps, err, n, shares, oc, left, buffs, preset, est, rules, pc = strsplit("|", rec)
    -- 11th field (optional): "e" when the run used table values the game's text did not confirm (≈).
    local out = { at = tonumber(at), model = tonumber(model), dps = tonumber(dps), err = tonumber(err), fights = tonumber(n),
        left = tonumber(left), withBuffs = buffs == "b", shares = {}, preset = (preset and preset ~= "") and preset or "none",
        estimate = est == "e" or nil }
    out.old = mv ~= nil and out.model ~= mv
    for part in (shares or ""):gmatch("[^,]+") do
        local k, v = part:match("^(.-):(.+)$")
        if k then out.shares[k] = tonumber(v) end
    end
    local miss, dodge, crit = (oc or ""):match("^(.-):(.-):(.-)$")
    out.miss, out.dodge, out.crit = tonumber(miss), tonumber(dodge), tonumber(crit)
    -- 12th / 13th fields: the unconfirmed rules the run read; what an item's proc would see.
    if rules and rules ~= "" then
        out.rules = {}
        for name in rules:gmatch("[^+]+") do out.rules[#out.rules + 1] = name end
    end
    local mhL, ohL, swing, mhS, ohS, sh
    if pc and pc ~= "" then mhL, ohL, swing, mhS, ohS, sh = strsplit("/", pc) end
    if tonumber(mhL) then
        out.procCtx = { mh = tonumber(mhL), oh = tonumber(ohL) or 0, swing = tonumber(swing) or 0, mhSpeed = tonumber(mhS) or 0,
            ohSpeed = tonumber(ohS) or 0, spellHit = tonumber(sh) or 1 }
    end
    return out
end

-- The unconfirmed rules a saved run record names (its 12th field), read once per record.
local NO_RULES = {}
local runRulesRec, runRulesList = nil, NO_RULES
local FIELD12 = "^" .. ("[^|]*|"):rep(11) .. "([^|]*)"   -- the 12th field alone (no other field's string made)
local function RunRules(rec)
    if rec ~= runRulesRec then
        runRulesRec, runRulesList = rec, NO_RULES
        local field = type(rec) == "string" and rec:match(FIELD12) or nil
        if field and field ~= "" then
            runRulesList = {}
            for name in field:gmatch("[^+]+") do runRulesList[#runRulesList + 1] = name end
        end
    end
    return runRulesList
end

-- An item's simulated gain in a slot for what you wear now: { pct, err,
-- dps, old (made by an older model: "old model"), same (inside 2 errors:
-- "≈ same") }, or nil when it was not simulated (the caller shows "?" or
-- the estimate).
function Sim.Gain(itemId, slot, fp, mv)
    if not fp then fp, mv = Sim.Fingerprint() end
    local c = CharStore(false)
    local rec = c and fp and c.gains[fp]
    if type(rec) ~= "string" then return nil end
    local want = itemId .. ":" .. (slot or "")
    for part in rec:gmatch("[^,]+") do
        if (slot and part:sub(1, #want + 1) == want .. ":") or (not slot and part:match("^" .. itemId .. ":")) then
            local _, s, pct, err, model, dps, flags, toks = strsplit(":", part)
            pct, err, model = tonumber(pct), tonumber(err), tonumber(model)
            -- flags: SimSets.FlagNotes(flags) -> "breaks your 3-piece bonus", ...
            local g = { pct = pct, err = err, dps = tonumber(dps), slot = tonumber(s), model = model,
                flags = (flags and flags ~= "") and flags or nil,
                old = mv ~= nil and model ~= mv, same = abs(pct or 0) < 2 * (err or 0),
                preset = RunPreset(c, fp) }
            -- Rule dependence (RuleTokens, and the run's own rules from its record): rules = the
            -- unconfirmed rules' names, ruleFlips = those at whose ends its sign or its rank flips.
            local runRules = RunRules(c.runs[fp])
            if toks and toks ~= "" then
                local names, seen = {}, {}
                for _, name in ipairs(runRules) do seen[name] = true names[#names + 1] = name end
                for tok in toks:gmatch("[^+]+") do
                    local kind, name = tok:sub(1, 1), tok:sub(2)
                    if not seen[name] then seen[name] = true names[#names + 1] = name end
                    if kind == "!" or kind == "^" then
                        g.ruleFlips = g.ruleFlips or {}
                        g.ruleFlips[#g.ruleFlips + 1] = name
                    end
                end
                g.rules = names
            elseif runRules[1] then
                g.rules = runRules   -- shared with the run's other gains: read only
            end
            return g
        end
    end
    return nil
end

-- Stat weights for what you wear now: { [stat] = { w, err } , old, at } or nil.
function Sim.Weights(fp, mv)
    if not fp then fp, mv = Sim.Fingerprint() end
    local c = CharStore(false)
    local rec = c and fp and c.weights[fp]
    if type(rec) ~= "string" then return nil end
    local model, at, list, rules, ends = strsplit("|", rec)
    local out = { model = tonumber(model), at = tonumber(at), stats = {}, preset = RunPreset(c, fp) }
    out.old = mv ~= nil and out.model ~= mv
    for part in (list or ""):gmatch("[^,]+") do
        local stat, w, err, wd, errd = strsplit(":", part)
        -- wd / errd: the down side (DPS lost per point taken away); older records: the up side only.
        local e = { w = tonumber(w), err = tonumber(err) }
        if wd then e.wd, e.errd = tonumber(wd), tonumber(errd) end
        out.stats[stat] = e
    end
    -- The unconfirmed rules the weights read, and the weights at ranged rules' ends:
    -- ranges[rule][stat] = { low, high } (DPS per point).
    for name in (rules or ""):gmatch("[^+]+") do
        out.rules = out.rules or {}
        out.rules[#out.rules + 1] = name
    end
    for part in (ends or ""):gmatch("[^,]+") do
        local name, stat, lo, hi = strsplit("/", part)
        if name and stat and tonumber(lo) and tonumber(hi) then
            out.ranges = out.ranges or {}
            out.ranges[name] = out.ranges[name] or {}
            out.ranges[name][stat] = { low = tonumber(lo), high = tonumber(hi) }
        end
    end
    return out
end

-- The stat weights' estimate of a change of item stats (shown as "≈"): new and old stats (Sim's
-- short keys), weights { [stat] = { w, err, wd, errd } } (DPS per point; wd: the down side),
-- your DPS. Each stat uses the side it moves: an item adding it the up side (w), one taking it
-- away the down side (wd). Hit and crit as the simulator applies them (Rules.HitCrit: one hit
-- and one crit stat on Forever, an item listing both counted once). shift: { [stat] = DPS per
-- point } added to both sides (a rule's range end). Returns pct and its error (% of DPS): the
-- weights' own errors and the step's (half the gap between the two sides), in quadrature.
local HIT_GROUP = { hit = "hit", shit = "hit", crit = "crit", scrit = "crit" }
local NO_STATS = {}
-- One stat's share of the estimate: the sums with this stat's change added.
local function Part(delta, wt, sh, d, noise, stepErr)
    if delta == 0 or type(wt) ~= "table" then return d, noise, stepErr end
    local up = wt.w or 0
    local down = wt.wd or up
    local w, e = up, wt.err or 0
    if delta < 0 then w, e = down, wt.errd or wt.err or 0 end
    w = w + (sh or 0)
    local half = (up - down) / 2
    return d + delta * w, noise + delta * delta * e * e, stepErr + delta * delta * half * half
end
-- An item's stats with raw rating keys converted into the short keys (percents: per[k] rating to
-- 1 %), or the table itself when it has none.
local RAW = { hitRating = "hit", spellHitRating = "shit", critRating = "crit", spellCritRating = "scrit" }
local function FoldRaw(st, per)
    local any
    for k in pairs(RAW) do if st[k] then any = true break end end
    if not any then return st end
    local out = {}
    for k, v in pairs(st) do if not RAW[k] then out[k] = v end end
    for k, to in pairs(RAW) do if st[k] then out[to] = (out[to] or 0) + st[k] / per[k] end end
    return out
end
-- spellCritPer: the spell crit rating's conversion at a range end (nil: its value).
function Sim.EstimateDelta(new, old, weights, dps, shift, spellCritPer)
    if not (new and weights and dps and dps > 0) then return nil end
    local uniHit, uniCrit = Rules.Get("stats.unifiedHit"), Rules.Get("stats.unifiedCrit")
    local per = Rules.Get("stats.hitRatingPerPct") or 1     -- a raw hit rating to 1 %
    local cper = Rules.Get("stats.critRatingPerPct") or 1   -- crit rating
    local sper = spellCritPer or Rules.Get("stats.spellCritRatingPerPct") or cper
    local pers = { hitRating = per, spellHitRating = per, critRating = cper, spellCritRating = sper }
    old = FoldRaw(old or NO_STATS, pers)
    new = FoldRaw(new, pers)
    local d, noise, stepErr = 0, 0, 0
    for stat, wt in pairs(weights) do
        local delta = (new[stat] or 0) - (old[stat] or 0)
        if delta ~= 0 then
            local group = HIT_GROUP[stat]
            if not ((group == "hit" and uniHit) or (group == "crit" and uniCrit)) then
                d, noise, stepErr = Part(delta, wt, shift and shift[stat], d, noise, stepErr)
            end
        end
    end
    -- One hit and one crit stat (Forever): the item's larger key, either weight (Sim.AddStats steps both).
    if uniHit then
        local wt = weights.hit or weights.shit
        local delta = max(new.hit or 0, new.shit or 0) - max(old.hit or 0, old.shit or 0)
        d, noise, stepErr = Part(delta, wt, shift and (shift.hit or shift.shit), d, noise, stepErr)
    end
    if uniCrit then
        local wt = weights.crit or weights.scrit
        local delta = max(new.crit or 0, new.scrit or 0) - max(old.crit or 0, old.scrit or 0)
        d, noise, stepErr = Part(delta, wt, shift and (shift.crit or shift.scrit), d, noise, stepErr)
    end
    return d / dps * 100, sqrt(noise + stepErr) / dps * 100
end

-- The ≈ estimate's procs. A modelled item proc (the proc table, SimData procs "i<item>") is
-- worth, per kind, Sim.PROC_ESTIMATE[kind](proc, ctx, weights) DPS (nil: cannot tell). ctx is
-- what the run saw (Sim.LastRun().procCtx: landed melee hits per second per hand, an average
-- main-hand white swing, the weapons' speeds, the spell hit chance). Another kind adds its own
-- function here. Its error: PROC_ESTIMATE_ERROR of its value.
Sim.PROC_ESTIMATE_ERROR = 0.25
Sim.PROC_ESTIMATE = {}
local function ProcRate(p, ctx)
    local function Hand(land, speed)
        local chance = p.chance or (p.ppm and speed > 0 and p.ppm * speed / 60 * 100) or 0
        return (land or 0) * chance / 100
    end
    if p.hand == "mh" then return Hand(ctx.mh, ctx.mhSpeed or 0) end
    if p.hand == "oh" then return Hand(ctx.oh, ctx.ohSpeed or 0) end
    return Hand(ctx.mh, ctx.mhSpeed or 0) + Hand(ctx.oh, ctx.ohSpeed or 0)
end
Sim.ProcRate = ProcRate
-- Extra attacks: main-hand white swings.
Sim.PROC_ESTIMATE.extra = function(p, ctx)
    local n = 1
    for _, eff in ipairs(p.eff or {}) do if eff[1] == 19 then n = max(1, eff[3] or 1) end end
    return ProcRate(p, ctx) * n * (ctx.swing or 0)
end
-- School damage: its average, landed at the spell hit chance.
Sim.PROC_ESTIMATE.damage = function(p, ctx)
    local lo, hi = 0, 0
    for _, eff in ipairs(p.eff or {}) do if eff[1] == 2 or eff[1] == 9 then lo, hi = eff[3] or 0, eff[4] or 0 break end end
    return ProcRate(p, ctx) * (lo + hi) / 2 * (ctx.spellHit or 1)
end
-- A stat buff: its uptime (refreshed on a proc) times the stats' weights.
Sim.PROC_ESTIMATE.stat = function(p, ctx, weights)
    local value = 0
    for _, eff in ipairs(p.eff or {}) do
        local aura, v = eff[2], eff[3] or 0
        local key = (aura == 29 and eff[5] == 0 and "str") or (aura == 29 and eff[5] == 1 and "agi") or (aura == 99 and "ap")
            or ((aura == 138 or aura == 319) and "haste") or nil
        if not key then return nil end
        local wt = weights and weights[key]
        if type(wt) ~= "table" or not wt.w then return nil end
        value = value + v * wt.w
    end
    local up = 1 - math.exp(-ProcRate(p, ctx) * (p.dur or 15))
    return up * value
end

-- The items the proc table holds ({ [itemId] = true }), read once per data table.
local procItems, procItemsOf
function Sim.ProcItems()
    local c = Data()
    local procs = c and c.procs
    if procItemsOf ~= procs then
        procItems, procItemsOf = {}, procs
        for key in pairs(procs or {}) do
            local n = tonumber(type(key) == "string" and key:match("^i(%d+)$"))
            if n then procItems[n] = true end
        end
    end
    return procItems
end

-- An item's modelled proc in the ≈ estimate: DPS, "counted"; nil, "none" (no modelled proc);
-- nil, "unknown" (modelled, but the estimate cannot tell: it needs the simulation).
function Sim.ProcEstimate(itemId, ctx, weights)
    local c = Data()
    local p = itemId and c and c.procs and c.procs["i" .. itemId]
    if not p then return nil, "none" end
    local fn = Sim.PROC_ESTIMATE[p.kind]
    if not (fn and ctx) then return nil, "unknown" end
    local ok, v = pcall(fn, p, ctx, weights)
    if ok and type(v) == "number" and v == v then return v, "counted" end
    return nil, "unknown"
end

-- The fast estimate of an item's gain from your weights (shown as "≈"):
-- pct, err or nil (no weights, unknown stats, a weapon: weapons need a sim).
function Sim.Estimate(itemId, slot)
    local weights = Sim.Weights()
    local run = Sim.LastRun()
    if not weights or not run or not run.dps or run.dps <= 0 then return nil end
    local new = Sim.ItemStats(itemId, nil, true)
    if not new or SLOT_HAND[slot] then return nil end
    local fpLink = slot and GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", slot)
    local old = type(fpLink) == "string" and Sim.ItemStats(ItemIdOf(fpLink), fpLink) or {}
    if type(fpLink) == "string" and not old then return nil end
    return Sim.EstimateDelta(new, old, weights.stats, run.dps)
end


---------------------------------------------------------------------------
-- Probe lines (/talod probe): what this client answers [VERIFY on Forever]
---------------------------------------------------------------------------
function Sim.ProbeLines()
    local function D(v) return S.Describe(v) end
    local function call(fn, ...)
        if type(fn) ~= "function" then return "missing" end
        local r = { pcall(fn, ...) }
        if not r[1] then return "error" end
        local out = {}
        for i = 2, min(#r, 8) do out[#out + 1] = D(r[i]) end
        return #out > 0 and table.concat(out, ", ") or "nil"
    end
    local lines = {}
    lines[#lines + 1] = "simulator: UnitDamage=" .. call(UnitDamage, "player") .. "  UnitAttackSpeed=" .. call(UnitAttackSpeed, "player")
    lines[#lines + 1] = "   UnitAttackBothHands=" .. call(UnitAttackBothHands, "player") .. "  GetHitModifier=" .. call(GetHitModifier)
        .. "  GetSpellHitModifier=" .. call(GetSpellHitModifier) .. "  GetManaRegen=" .. call(GetManaRegen)
    lines[#lines + 1] = "   IsPlayerSpell(78)=" .. call(IsPlayerSpell, 78) .. "  IsSpellKnown(78)=" .. call(IsSpellKnown, 78)
        .. "  GetSpellBaseCooldown(12294)=" .. call(GetSpellBaseCooldown, 12294)
        .. "  C_Spell.GetSpellInfo=" .. tostring(C_Spell and C_Spell.GetSpellInfo ~= nil)
        .. "  GetSpellPowerCost(78)=" .. tostring(type((C_Spell and C_Spell.GetSpellPowerCost) or GetSpellPowerCost) == "function")
    lines[#lines + 1] = "   skills: C_SkillInfo=" .. tostring(type(C_SkillInfo) == "table")
        .. "  GetSkillLineInfo=" .. tostring(type(GetSkillLineInfo) == "function")
        .. "  GetNumSkillLines=" .. tostring(type(GetNumSkillLines) == "function")
        .. "  UnitDefense=" .. tostring(type(UnitDefense) == "function")
        .. "  UnitAttackBothHands=" .. tostring(type(UnitAttackBothHands) == "function")
    lines[#lines + 1] = "   C_Traits=" .. tostring(C_Traits ~= nil) .. "  C_TooltipInfo.GetItemByID=" .. tostring(C_TooltipInfo ~= nil and C_TooltipInfo.GetItemByID ~= nil)
        .. "  GetItemSpell=" .. tostring(type((C_Item and C_Item.GetItemSpell) or GetItemSpell) == "function")
    -- Imbues and poisons: the 4th / 8th returns should be enchant IDs.
    lines[#lines + 1] = "   GetWeaponEnchantInfo=" .. call(GetWeaponEnchantInfo)
    local mh = GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", 16)
    if type(mh) == "string" then
        local st = Sim.ItemStats(ItemIdOf(mh), mh)
        local parts = {}
        for k, v in pairs(st or {}) do if type(v) == "number" then parts[#parts + 1] = k .. "=" .. v end end
        table.sort(parts)
        local w = st and st.weapon
        lines[#lines + 1] = "   main hand stats: " .. (st and table.concat(parts, " ") or "not loaded")
            .. (w and string.format("  weapon %s-%s speed %s (tooltip)", w.min, w.max, w.speed) or "  weapon line unread")
    end
    -- What GetItemStats gives for an item the client has not loaded: nil, an
    -- empty table, or a table (it loaded at once) [VERIFY on both clients].
    -- One call, on the first of these the client lacks.
    local cachedFn = C_Item and C_Item.IsItemDataCachedByID
    local statsFn = (C_Item and C_Item.GetItemStats) or GetItemStats
    if type(cachedFn) ~= "function" then
        lines[#lines + 1] = "   GetItemStats uncached: no IsItemDataCachedByID"
    elseif type(statsFn) == "function" then
        local probeId
        for _, id in ipairs({ 22691, 17182, 19019, 21134, 22589 }) do
            if S.Call(cachedFn, id) ~= true then probeId = id break end
        end
        if probeId then
            local ok, t = pcall(statsFn, "item:" .. probeId)
            local what = not ok and "error" or (S.IsSecret(t) and "secret") or (t == nil and "nil")
                or (type(t) == "table" and (next(t) and "a table with stats" or "an empty table")) or type(t)
            lines[#lines + 1] = "   GetItemStats uncached (" .. probeId .. "): " .. what .. ", cached right after: "
                .. tostring(S.Call(cachedFn, probeId))
        else
            lines[#lines + 1] = "   GetItemStats uncached: every probe item is cached"
        end
    end
    local setup, why = Sim.CurrentSetup()
    if setup then
        local talents = 0
        for _, r in pairs(setup.talents) do if r > 0 then talents = talents + 1 end end
        local spells = 0
        for _ in pairs(setup.spells) do spells = spells + 1 end
        lines[#lines + 1] = string.format("   setup: %s %s spec=%s%s ap=%s crit=%s hit=%s skill=%s/%s (%s) talents=%d (%s) spells=%d mh=%s",
            tostring(setup.class), tostring(setup.level), tostring(setup.spec), setup.ambiguous and "?" or "",
            tostring(setup.stats.ap), tostring(setup.stats.crit), tostring(setup.stats.hit), tostring(setup.skill.mh),
            tostring(setup.skill.oh), tostring(setup.sources.skill), talents, tostring(setup.sources.talents), spells,
            setup.mh and string.format("%.0f-%.0f/%.2f", setup.mh.min, setup.mh.max, setup.mh.speed) or "none")
    else
        lines[#lines + 1] = "   setup: none (" .. tostring(why) .. ")"
    end
    -- Buff switches: your faction and the switch auras the game shows on you (SimBuffs).
    if Sim.Buffs and Sim.Buffs.ProbeLines then
        local okB, extra = pcall(Sim.Buffs.ProbeLines, call)
        for _, line in ipairs(okB and extra or {}) do lines[#lines + 1] = "   " .. line end
    end
    -- Your class model's own reads (pet, ranged weapon, form, spell text):
    -- model.ProbeLine(call, setup) -> a line or a list of lines (setup may be nil).
    local okc, _, cls = pcall(UnitClass, "player")
    local model = okc and Sim.ModelFor(S.Value(cls)) or nil
    if model and model.ProbeLine then
        local ok, out = pcall(model.ProbeLine, call, setup)
        if ok and type(out) == "string" then out = { out } end
        if ok and type(out) == "table" then
            for _, line in ipairs(out) do
                if type(line) == "string" then lines[#lines + 1] = "   " .. line end
            end
        end
    end
    -- Every damage spell of your class: the game's text against the table.
    for _, line in ipairs(Sim.SpellTextLines(setup)) do lines[#lines + 1] = "   " .. line end
    -- The extras' reads (sets, racials, runes, gems): x.ProbeLine(call, setup).
    for _, x in ipairs(extras) do
        if x.ProbeLine then
            local ok, out = pcall(x.ProbeLine, call, setup)
            if ok and type(out) == "string" then out = { out } end
            if ok and type(out) == "table" then
                for _, line in ipairs(out) do
                    if type(line) == "string" then lines[#lines + 1] = "   " .. line end
                end
            end
        end
    end
    return lines
end

---------------------------------------------------------------------------
-- Events: the fingerprint follows gear, talents and level; a running job
-- waits out combat (Data.lua's `paused`).
---------------------------------------------------------------------------
ns.RegisterModule("Sim", {
    events = { "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE",
        "TRAIT_CONFIG_UPDATED", "ACTIVE_TALENT_GROUP_CHANGED", "SPELLS_CHANGED",
        -- what a cached refusal may hang on: form, ranged slot, secrets lifted after combat
        "UPDATE_SHAPESHIFT_FORM", "UNIT_INVENTORY_CHANGED", "PLAYER_REGEN_ENABLED", "SKILL_LINES_CHANGED",
        -- the target by context: a dungeon or raid entered or left
        "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA",
        -- an item's data arrived: its tooltip is read again (Sim.ItemDataArrived)
        "GET_ITEM_INFO_RECEIVED" },
    onEvent = function(event, id)
        if event == "GET_ITEM_INFO_RECEIVED" then return Sim.ItemDataArrived(id) end
        if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
            local was, wasKnown = ctxOffset, ctxKnown
            ctxOffset = nil
            local now, known = Sim.ContextTargetOffset()
            if was == nil or (now == was and known == wasKnown) then return end
        end
        Reread()
    end,
})
