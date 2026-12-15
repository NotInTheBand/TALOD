"""Builds SimData.lua: what the damage simulator (Sim.lua) needs and the game
cannot answer at run time.

The simulator reads everything it can from the game first (your stats,
weapon damage and speed, spells you know, cast times and cooldowns the client
reports, talent ranks, item stats). This file holds the rest:

  - spell ranks with their base values (SpellEffect points, the weapon-damage
    kind of each effect, coefficients), cost, cooldown, global cooldown, cast
    time and school, per client: WoW Forever (wago.tools product "wowf") and
    Classic Era ("wow_classic_era"). The client APIs give cast time and
    cooldown but never an ability's damage points: those come from here.
  - talent ranks: the rank spell IDs of each modelled talent (Era) and the
    trait spell of the class's live trait tree with its maximum rank and each
    rank's value from the trait curve (Forever: TraitTree / TraitCond, TraitNode,
    TraitNodeXTraitNodeEntry, TraitNodeEntry, TraitDefinition,
    TraitDefinitionEffectPoints, CurvePoint);
  - buffs the simulator subtracts from your sheet (named in BUFF_NAMES, their
    effects decoded from the client tables);
  - target armor by level: the median Armor of every creature of that level
    in the CMaNGOS Classic database (creature_template, normal rank);
  - hand tables (talents, procs, class stat conversions), each line with its
    public source. They are written out as given.

Sources (see docs/DATA.md):
  - https://wago.tools/db2/<table>/csv?product=wowf and ?product=wow_classic_era:
    SpellName, Spell, SpellEffect, SpellMisc, SpellCastTimes, SpellCooldowns,
    SpellPower, SpellLevels, SkillLineAbility, Talent, TraitDefinition,
    TraitNodeEntry (the clients' own spell tables); for the Paladin and Shaman
    models also Spell (the text a value is read from), SpellDuration and
    SpellAuraOptions (proc chance, charges, internal cooldown, stacks).
  - CMaNGOS Classic database (https://github.com/cmangos/classic-db,
    Full_DB/ClassicDB_1_12_1_*.sql.gz): creature_template (MinLevel, MaxLevel,
    Rank, Armor).

Everything downloaded is cached in tools/cache/ (git-ignored).

    python tools/gen_sim.py            # write SimData.lua from the cache (fetch what is missing)
    python tools/gen_sim.py --refresh  # fetch everything again
"""
import collections
import csv
import gzip
import io
import json
import pathlib
import re
import statistics
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from gen_fishing import fetch, table, lua, CACHE, CMANGOS_LIST, CMANGOS_RAW  # noqa: E402

ADDON = pathlib.Path(__file__).resolve().parent.parent
OUT = ADDON / "SimData.lua"
DATA_VERSION = 2
BOSS_ARMOR_63 = 3731   # raid boss armor at level 63 (see armor_table) [VERIFY]
PRODUCTS = {"forever": "wowf", "era": "wow_classic_era"}
WAGO = "https://wago.tools/db2/{}/csv?product={}"

# ---------------------------------------------------------------------------
# What is modelled. Spells by English client name, found in the class's skill
# lines (SkillLineAbility), every rank ordered by SpellLevels.SpellLevel.
# Skill lines: warrior Arms 26, Fury 256, Protection 257 (SkillLine table).
# ---------------------------------------------------------------------------
MODELS = {
    "WARRIOR": {
        "lines": [26, 256, 257],
        "spells": {
            "heroicStrike": "Heroic Strike", "mortalStrike": "Mortal Strike", "bloodthirst": "Bloodthirst",
            "whirlwind": "Whirlwind", "execute": "Execute", "slam": "Slam", "battleShout": "Battle Shout",
            "bloodrage": "Bloodrage", "deathWish": "Death Wish", "overpower": "Overpower", "cleave": "Cleave",
        },
        # Spells a talent or proc triggers, by ID (not in a skill line): Flurry's haste aura, Enrage's
        # damage aura, Unbridled Wrath's rage, Deep Wounds' bleed, Bloodrage's rage over time.
        "extra": {"flurryAura": 12966, "enrageAura": 12880, "unbridledRage": 12964, "deepWounds": 12162,
                  "bloodrageTick": 29131},
        # Era's client lists Bloodthirst's heal (23880 ...) and proc-aura (23885 ...) helpers under the
        # same name and level: only ranks with a cost or a cooldown are the ability you cast.
        "castOnly": ["bloodthirst"],
    },
}

# ---------------------------------------------------------------------------
# Hand table: talents. Keyed by the talent's rank-1 spell ID (Era; Forever uses
# the same spell unless FOREVER_TALENT names its live-tree spell). Each rank's
# value is read from the client tables (Era: the rank's own spell; Forever: the
# trait curve per rank, see LIVE_TREES). `per` is used on Forever only where no
# curve row exists: "rank" = the spell's value is per rank, "max" = it is the
# full talent and ranks below share it out evenly.
# `eff` = which effect index holds the value; `use` = what the model does with it.
# Sources for what each talent does: the client's own text (Spell.Description),
# and https://warcraft.wiki.gg/wiki/Warrior_talents_(Classic).
# ---------------------------------------------------------------------------
TALENTS = {
    "WARRIOR": [
        # key, rank-1 spell, effect index, forever per, use
        ("impHeroicStrike", 12282, 0, "rank", "Heroic Strike costs value/10 less rage (value is negative tenths)"),
        ("impRend", 12286, 0, "rank", "not modelled (Rend is not in the priority lists)"),
        ("impOverpower", 12290, 0, "rank", "Overpower +value % crit"),
        ("angerManagement", 12296, 1, "max", "value rage every 3 s"),
        ("deepWounds", 12834, 0, "rank", "a crit bleeds 20 % of average weapon damage per rank over 12 s (wiki)"),
        ("twoHandSpec", 12163, 0, "rank", "+value % damage with a two-hand weapon"),
        ("impale", 16493, 0, "rank", "+value % crit damage bonus of abilities"),
        ("axeSpec", 12700, 0, "rank", "+value % crit with axes (and polearms on Forever): in the sheet for the weapon you wear"),
        ("maceSpec", 12284, 0, "max", "Forever: ignore value % armor with maces / staves; Era: stun, not modelled"),
        ("swordSpec", 12281, 0, "rank", "value % chance of an extra attack after a sword hit"),
        ("cruelty", 12320, 0, "max", "+value % crit: already in your sheet's crit"),
        ("unbridledWrath", 12322, 0, "rank", "value % chance of extra rage on a weapon hit"),
        ("impBattleShout", 12318, 0, "rank", "+value % Battle Shout attack power"),
        ("dualWieldSpec", 23584, 0, "rank", "+value % off-hand damage"),
        ("impExecute", 20502, 0, "max", "Execute costs value/10 less rage"),
        ("enrage", 12317, 0, "rank", "after being hit: the target never hits you here, not modelled"),
        ("impSlam", 12862, 0, "rank", "Slam cast time value ms shorter"),
        ("deathWish", 12328, 0, "max", "the Death Wish ability (cooldown)"),
        ("flurry", 12319, 0, "rank", "after a melee crit: haste on the next 3 swings (value from the aura spell)"),
        ("bloodthirst", 23881, 0, "max", "the Bloodthirst ability"),
        ("mortalStrike", 12294, 0, "max", "the Mortal Strike ability"),
    ],
}

# Classic per-rank values the client table cannot give in a usable form
# (the triggered spell holds a fixed value, or the talent is a dummy).
# key -> list of values per rank. Source per line.
TALENT_VALUES = {
    "WARRIOR": {
        # https://warcraft.wiki.gg/wiki/Deep_Wounds_(Classic): 20 / 40 / 60 % of average weapon damage over 12 s.
        "deepWounds": [20, 40, 60],
        # https://warcraft.wiki.gg/wiki/Flurry_(Classic): 10 / 15 / 20 / 25 / 30 % attack speed, next 3 swings.
        "flurry": [10, 15, 20, 25, 30],
        # https://warcraft.wiki.gg/wiki/Unbridled_Wrath_(Classic): 8 / 16 / 24 / 32 / 40 % chance, 1 rage.
        "unbridledWrath": [8, 16, 24, 32, 40],
        # https://warcraft.wiki.gg/wiki/Sword_Specialization_(Classic): 1 % per rank, an extra attack.
        "swordSpec": [1, 2, 3, 4, 5],
        # https://warcraft.wiki.gg/wiki/Anger_Management: 1 rage every 3 s.
        "angerManagement": [1],
    },
}

# Hand table: Execute's rage-to-damage factor per rank (the client text names
# it as a formula, not a stored value). Source:
# https://warcraft.wiki.gg/wiki/Execute_(Classic): ranks 1-5 convert each extra
# rage into 3 / 6 / 9 / 12 / 15 damage.
EXECUTE_PER_RAGE = [3, 6, 9, 12, 15]

# Hand table: class stat conversions (level 60). Sources:
# https://warcraft.wiki.gg/wiki/Attack_power (Classic: warrior 2 AP per Strength,
# Agility none; rogue / hunter 1 AP per Agility; ...),
# https://warcraft.wiki.gg/wiki/Agility (Classic: 20 Agility per 1 % melee crit
# for warriors at level 60). Below 60 the crit per Agility is scaled with the
# level [VERIFY]: Sim only uses it to move an item's Agility onto your sheet.
CLASS_STATS = {
    "WARRIOR": {"apPerStr": 2, "apPerAgi": 0, "agiPerCrit60": 20, "rapPerAgi": 1},
}

# Hand table: procs and imbues. Keyed by "e<enchant id>" (weapon enchant) or
# "i<item id>" (item). kind: "stat" (aura with stats for dur seconds),
# "extra" (extra attacks), "damage" (school damage). ppm = procs per minute
# (chance = ppm * speed / 60), chance = flat % per hit. The values come from
# the client's spell tables (`spell`, decoded per client); the proc rate from
# the source named.
PROCS = [
    # https://warcraft.wiki.gg/wiki/Enchant_Weapon_-_Crusader: 1 proc per minute, Holy Strength 15 s.
    {"key": "e1900", "label": "Crusader", "kind": "stat", "ppm": 1.0, "spell": 20007, "dur": 15},
    # https://warcraft.wiki.gg/wiki/Enchant_Weapon_-_Fiery_Weapon: about 6 procs per minute. Its damage is
    # the enchant's own combat spell (SpellItemEnchantment 803 -> 13897 "Fiery Weapon", 40 Fire on both
    # clients), not 6297 "Fiery Blaze" (9-13): every enchant's spell is checked against that table (procs()).
    {"key": "e803", "label": "Fiery Weapon", "kind": "damage", "ppm": 6.0, "spell": 13897, "school": "fire"},
    # Hand of Justice: the rate and its 2 s internal cooldown are the client's (equip spell 15600,
    # SpellAuraOptions ProcChance / ProcCategoryRecovery): Era 2 %. Forever stores 3 % but its text says
    # "${$h/3}% chance ... Attacks against Dwarves are $s2 times as likely": 1 % against anything else
    # (the target dummy) [VERIFY in game]. One extra attack (15601).
    {"key": "i11815", "label": "Hand of Justice", "kind": "extra", "chance": 2.0, "spell": 15601, "icd": 2,
     "src": "client", "client": {"wowf": {"chance": 1.0, "src": "hand"}}, "item": 11815},
    # https://warcraft.wiki.gg/wiki/Ironfoe: about 0.6 procs per minute, two extra attacks.
    {"key": "i11684", "label": "Ironfoe", "kind": "extra", "ppm": 0.6, "spell": 15494, "item": 11684},
    # https://warcraft.wiki.gg/wiki/Thrash_Blade: about 1 proc per minute, one extra attack.
    {"key": "i17705", "label": "Thrash Blade", "kind": "extra", "ppm": 1.0, "spell": 21919, "item": 17705},
]

# Hand table: pet scaling. Filled by the class models that have pets (hunter,
# warlock); the engine reads it through Sim.PetScaling(class, pet).
PETS = {}

# ===========================================================================
# Casters: Mage, Warlock, Priest (SimClassesCasters.lua). Hand tables of the
# caster models, each line with its public source (docs/DATA.md, "Caster models").
# ===========================================================================
# Skill lines (SkillLine table): mage Frost 6, Fire 8, Arcane 237; warlock
# Demonology 354, Affliction 355, Destruction 593 and the Imp's own line 188
# (its Firebolt ranks: the pet is a second actor); priest Discipline 613,
# Holy 56, Shadow 78. Season of Discovery rune spells under the same names:
# RUNE_RANGE (class_spells).
# `triggers`: spells whose damage sits in the spell each tick triggers.
# `extra`: auras talents and spells put up (values and durations from the
# client tables): Fire Vulnerability (Improved Scorch), Winter's Chill,
# Clearcasting (Arcane Concentration), Combustion's crit aura, Shadow Trance
# (Nightfall), Shadow Vulnerability (Improved Shadow Bolt, rank 5), the two
# Demonic Sacrifice buffs (which school each one raises is read from the
# table: the clients differ) and Shadow Weaving's debuff.
MODELS["MAGE"] = {
    "lines": [6, 8, 237], "triggers": ["arcaneMissiles"],
    "spells": {
        "frostbolt": "Frostbolt", "fireball": "Fireball", "scorch": "Scorch", "fireBlast": "Fire Blast",
        "pyroblast": "Pyroblast", "arcaneMissiles": "Arcane Missiles", "arcanePower": "Arcane Power",
        "combustion": "Combustion", "presenceOfMind": "Presence of Mind", "evocation": "Evocation",
    },
    "extra": {"fireVulnerability": 22959, "wintersChillAura": 12579, "clearcasting": 12536, "combustionAura": 28682},
}
MODELS["WARLOCK"] = {
    "lines": [354, 355, 593, 188],
    "spells": {
        "shadowBolt": "Shadow Bolt", "corruption": "Corruption", "curseOfAgony": ["Curse of Agony", "Bane of Agony"],
        "immolate": "Immolate", "lifeTap": "Life Tap", "conflagrate": "Conflagrate", "shadowburn": "Shadowburn",
        "siphonLife": "Siphon Life", "firebolt": "Firebolt",
    },
    "extra": {"shadowTrance": 17941, "shadowVulnerability": 17800, "sacrificeA": 18789, "sacrificeB": 18791},
}
MODELS["PRIEST"] = {
    "lines": [613, 56, 78],
    "spells": {
        "smite": "Smite", "holyFire": "Holy Fire", "mindBlast": "Mind Blast", "shadowWordPain": "Shadow Word: Pain",
        "mindFlay": "Mind Flay", "powerInfusion": "Power Infusion",
    },
    # Inner Focus and Shadowform have no level row (talent abilities): by ID.
    "extra": {"shadowWeavingAura": 15258, "innerFocus": 14751, "shadowform": 15473},
}

# Caster talents (same columns as the warrior's; an effect index may be a
# pair (Era, Forever) where the clients keep the value in different effects).
# What each does: the client's text and https://warcraft.wiki.gg/wiki/Mage_talents_(Classic),
# https://warcraft.wiki.gg/wiki/Warlock_talents_(Classic), https://warcraft.wiki.gg/wiki/Priest_talents_(Classic).
# Forever's `per` is our reading of the trait table [VERIFY in game].
TALENTS["MAGE"] = [
    ("arcaneFocus", 11222, 0, "rank", "Arcane spells: value % less chance to be resisted (hit)"),
    ("arcaneConcentration", 11213, 0, "rank", "value % chance after a damage spell: the next spell costs no mana (hand values)"),
    ("arcaneInstability", 15058, 0, "rank", "+value % spell damage; +value % spell crit (Era: a spell modifier the model adds; Forever: a sheet aura)"),
    ("arcanePower", 12042, 0, "max", "the Arcane Power ability: +value % damage and mana cost, 15 s"),
    ("presenceOfMind", 12043, 0, "max", "the Presence of Mind ability: the next spell with a cast time is instant"),
    ("impFireball", 11069, 0, "max", "Fireball cast value ms shorter (unless the game reports the cast time)"),
    ("ignite", 11119, 0, "max", "a Fire crit burns value % of its damage over 4 s (hand values)"),
    ("impScorch", 11095, 0, "max", "value % chance a Scorch adds Fire Vulnerability (5 stacks)"),
    ("incinerate", 18459, 0, "max", "+value % crit for Fire Blast and Scorch"),
    ("criticalMass", 11115, 0, "rank", "+value % crit for Fire spells (a spell modifier, not on the sheet)"),
    ("firePower", 11124, 0, "rank", "+value % Fire spell damage"),
    ("combustion", 11129, 0, "max", "the Combustion ability"),
    ("pyroblast", 11366, 0, "max", "the Pyroblast spell"),
    ("masterOfElements", 29074, 0, "rank", "a Fire or Frost crit refunds value % of its mana cost"),
    ("impFrostbolt", 11070, 0, "rank", "Frostbolt cast value ms shorter (unless the game reports the cast time)"),
    ("elementalPrecision", 29438, 0, "max", "Fire and Frost: value % hit (Era); Forever's Precision is a sheet aura"),
    ("iceShards", 11207, 0, "max", "Frost crits: the crit bonus +value %"),
    ("piercingIce", 11151, 0, "rank", "+value % Frost spell damage"),
    ("wintersChill", 11180, {"era": 0, "forever": 1}, "rank", "value % chance a Frost hit adds Winter's Chill (+crit, 5 stacks; hand values)"),
    ("frostChanneling", 11160, 0, "max", "Frost spells cost value % less (value negative)"),
]
TALENTS["WARLOCK"] = [
    ("suppression", 18174, 0, "rank", "Affliction spells: value % hit (Era); Forever: a sheet aura"),
    ("impCorruption", 17810, 0, "max", "Corruption cast value ms shorter (unless the game reports it)"),
    ("impCurseOfAgony", 18827, 0, "rank", "+value % Curse of Agony damage"),
    ("nightfall", 18094, 0, "max", "value % chance a Corruption tick makes the next Shadow Bolt instant (hand values)"),
    ("shadowMastery", 18271, 0, "rank", "+value % Shadow spell damage"),
    ("siphonLife", 18265, 0, "max", "the Siphon Life spell"),
    ("impLifeTap", 18182, 0, "max", "Life Tap gives value % more mana (hand values)"),
    ("impShadowBolt", 17793, 0, "max", "a Shadow Bolt crit: +value % Shadow damage taken, next 4 hits, 12 s (hand values)"),
    ("bane", 17788, 0, "max", "Shadow Bolt / Immolate cast value ms shorter (unless the game reports it)"),
    ("devastation", 18130, 0, "max", "+value % crit for Destruction spells (a spell modifier)"),
    ("ruin", 17959, 0, "max", "Destruction crits: the crit bonus +value %"),
    ("emberstorm", 17954, 0, "max", "+value % Fire spell damage"),
    # Forever: the client value (5) is Era's per-rank value, so "rank"; not in a Forever trait tree [VERIFY].
    ("impImmolate", 17815, 0, "rank", "+value % Immolate initial damage"),
    ("cataclysm", 17778, 0, "max", "Destruction spells cost value % less (value negative)"),
    ("conflagrate", 17962, 0, "max", "the Conflagrate spell (Forever: a trained spell)"),
    ("shadowburn", 17877, 0, "max", "the Shadowburn spell"),
    ("demonicSacrifice", 18788, 0, "max", "the Demonic Sacrifice ability (buff values from the client)"),
    ("impImp", 18694, 0, "max", "+value % Firebolt damage (hand values)"),
    ("impFirebolt", 18126, 0, "max", "the Imp's Firebolt cast value ms shorter"),
]
TALENTS["PRIEST"] = [
    ("shadowFocus", 15260, 0, "max", "Shadow spells: value % less chance to be resisted (hit)"),
    ("impShadowWordPain", 15275, 0, "max", "Shadow Word: Pain lasts value ms longer"),
    ("darkness", 15259, (2, 0), "max", "+value % Shadow spell damage"),
    ("shadowWeaving", 15257, 0, "max", "value % chance a Shadow hit adds +Shadow damage taken (5 stacks)"),
    ("shadowform", 15473, 1, "max", "the Shadowform ability: +value % Shadow damage"),
    ("impMindBlast", 15273, 0, "max", "Mind Blast cooldown value ms shorter (unless the game reports it)"),
    ("mindFlay", 15407, 0, "max", "the Mind Flay spell"),
    ("powerInfusion", 10060, 1, "max", "the Power Infusion ability (on yourself): +value % spell damage, 15 s"),
    # Forever: the client value (1) is Era's per-rank value, so "rank"; no Forever trait tree holds
    # this talent (TraitDefinition), so no Forever player has it [VERIFY].
    ("forceOfWill", 18544, 1, "rank", "+value % damage and crit of offensive spells"),
    ("innerFocus", 14751, 1, "max", "the Inner Focus ability: next spell free, +value % crit"),
    ("searingLight", 14909, 0, "max", "+value % Smite and Holy Fire damage"),
    ("holySpecialization", 14889, 0, "rank", "+value % crit for Holy spells (a spell modifier)"),
    ("divineFury", 18530, 0, "max", "Smite / Holy Fire cast value ms shorter (unless the game reports it)"),
]

# Caster per-rank values the client table cannot give (a dummy aura or a
# proc chance kept outside the effect). Source per line.
TALENT_VALUES["MAGE"] = {
    # https://warcraft.wiki.gg/wiki/Ignite_(Classic): 8 / 16 / 24 / 32 / 40 % of the crit's damage over 4 s.
    "ignite": [8, 16, 24, 32, 40],
    # https://warcraft.wiki.gg/wiki/Arcane_Concentration: 2 / 4 / 6 / 8 / 10 % chance of Clearcasting.
    "arcaneConcentration": [2, 4, 6, 8, 10],
    # https://warcraft.wiki.gg/wiki/Winter's_Chill_(Classic): 20 / 40 / 60 / 80 / 100 % chance per Frost hit.
    "wintersChill": [20, 40, 60, 80, 100],
}
TALENT_VALUES["WARLOCK"] = {
    # https://warcraft.wiki.gg/wiki/Nightfall_(Classic): 2 / 4 % chance per Corruption or Drain Life tick.
    "nightfall": [2, 4],
    # https://warcraft.wiki.gg/wiki/Improved_Shadow_Bolt_(Classic): 4 / 8 / 12 / 16 / 20 % Shadow damage taken.
    "impShadowBolt": [4, 8, 12, 16, 20],
    # https://warcraft.wiki.gg/wiki/Improved_Life_Tap: 10 / 20 % more mana.
    "impLifeTap": [10, 20],
    # https://warcraft.wiki.gg/wiki/Improved_Imp: 10 / 20 / 30 % more Firebolt damage.
    "impImp": [10, 20, 30],
}

# Caster stat conversions (Classic), used only to move an item's stats onto
# your sheet (the sheet itself, regen included, is read from the game):
#  - 15 mana per Intellect: https://warcraft.wiki.gg/wiki/Intellect (Classic);
#  - Intellect per 1 % spell crit at level 60: mage 59.5, priest 59.2, warlock 60.6 (60.61). Classic sources:
#    https://blizzardwatch.com/2019/06/17/wow-classic-primary-secondary-stats-attributes/ and the Classic
#    stat guides (Icy Veins, Wowhead class stat priority pages) give mage 59.5, priest 59.2, warlock 60.6;
#    one Wowhead page lists priest 59.5 (59.2 is the better supported value). The older chart
#    https://warcraft.wiki.gg/wiki/Spell_critical_strike (mage 69.88, priest 66.45; marked outdated) is not
#    used [VERIFY in game: +1 % spell crit per ~60 Int]; scaled by level below 60 like Agility [VERIFY];
#  - mana per Spirit per 2 s tick (mage / priest 1/4, warlock 1/5), paused for 5 s after a spell completes:
#    https://warcraft.wiki.gg/wiki/Mana_regeneration (the five-second rule, patch 1.4.0) and the Classic
#    class guides [VERIFY];
#  - 1 attack power per Strength: https://warcraft.wiki.gg/wiki/Attack_power (Classic).
CLASS_STATS["MAGE"] = {"apPerStr": 1, "apPerAgi": 0, "agiPerCrit60": 20, "rapPerAgi": 0,
                       "manaPerInt": 15, "intPerCrit60": 59.5, "spiRegen": 0.25}
CLASS_STATS["PRIEST"] = {"apPerStr": 1, "apPerAgi": 0, "agiPerCrit60": 20, "rapPerAgi": 0,
                         "manaPerInt": 15, "intPerCrit60": 59.2, "spiRegen": 0.25}
CLASS_STATS["WARLOCK"] = {"apPerStr": 1, "apPerAgi": 0, "agiPerCrit60": 20, "rapPerAgi": 0,
                          "manaPerInt": 15, "intPerCrit60": 60.61, "spiRegen": 0.2}

# Pet scaling. Classic pets take none of their master's stats: "All pets will
# now receive a percentage of their master's armor, spell damage, ..." came
# with patch 2.0.1 (https://warcraft.wiki.gg/wiki/Patch_2.0.1). So the Imp's
# Firebolt is its rank's own damage; masterSp = the share of your spell power
# it gets (0 here; Forever's newer engine may scale pets [VERIFY]). Its crit
# chance is not published: 5 % is our assumption [VERIFY]. Its own mana is
# not modelled (it never runs dry here).
PETS["WARLOCK"] = {"imp": {"spell": "firebolt", "masterSp": 0, "crit": 5}}

# Buffs these models know: they leave your sheet as it is (forms, armors and
# the Demonic Sacrifice buffs, which Forever names differently). Recognised,
# so they never label a run "with your current buffs". Stat buffs go below.
MODEL_BUFF_NAMES = ["Shadowform", "Inner Fire", "Mage Armor", "Ice Armor", "Frost Armor", "Demon Armor", "Demon Skin",
                    "Touch of Shadow", "Burning Wish", "Burning Shadow", "Touch of Fire"]
CASTER_BUFF_NAMES = ["Arcane Intellect", "Arcane Brilliance", "Divine Spirit", "Prayer of Spirit", "Blood Pact"]

# Buffs Sim subtracts from your sheet, by client name (every rank and the
# group versions). Anything else active labels the run "with your current buffs".
BUFF_NAMES = ["Battle Shout", "Blessing of Might", "Greater Blessing of Might", "Blessing of Kings",
              "Greater Blessing of Kings", "Mark of the Wild", "Gift of the Wild", "Strength of Earth",
              "Grace of Air", "Trueshot Aura", "Holy Strength"] + CASTER_BUFF_NAMES

# ---------------------------------------------------------------------------
# --- rogue / hunter / druid --- (SimClassesPhysical.lua)
# Skill lines (SkillLine table): rogue Assassination 253, Combat 38,
# Subtlety 39; hunter Marksmanship 163, Beast Mastery 50, Survival 51, pet
# families Wolf 208 (Bite), Cat 209 (Claw); druid Balance 574, Feral Combat
# 134, Restoration 573. Spells by English client name.
# Season of Discovery rune spells (same names): RUNE_RANGE (class_spells);
# "onePerLevel": an ability's per-hand helper spells at the same level are
# left out; "details": duration, points per combo point, tick period.
# What each talent and ability does: the client's text (Spell.Description) and
# https://warcraft.wiki.gg/wiki/Rogue_talents_(Classic),
# https://warcraft.wiki.gg/wiki/Hunter_talents_(Classic),
# https://warcraft.wiki.gg/wiki/Druid_talents_(Classic).
# ---------------------------------------------------------------------------
MODELS.update({
    "ROGUE": {
        "lines": [253, 38, 39], "onePerLevel": True, "details": True,
        "spells": {"sinisterStrike": "Sinister Strike", "backstab": "Backstab", "eviscerate": "Eviscerate",
                   "sliceAndDice": "Slice and Dice", "rupture": "Rupture", "hemorrhage": "Hemorrhage"},
        # Talent abilities without a level row: by ID.
        "extra": {"adrenalineRush": 13750, "bladeFlurry": 13877},
    },
    "HUNTER": {
        "lines": [163, 50, 51, 208, 209], "onePerLevel": True, "details": True,
        "spells": {"autoShot": "Auto Shot", "aimedShot": "Aimed Shot", "multiShot": "Multi-Shot",
                   "arcaneShot": "Arcane Shot", "serpentSting": "Serpent Sting", "huntersMark": "Hunter's Mark",
                   "rapidFire": "Rapid Fire", "aspectHawk": "Aspect of the Hawk", "trueshotAura": "Trueshot Aura",
                   "bestialWrath": "Bestial Wrath", "petClaw": "Claw", "petBite": "Bite"},
        # Frenzy's pet haste aura, Improved Aspect of the Hawk / Deadly Aspects' haste (Quick Shots).
        "extra": {"frenzyAura": 19615, "quickShots": 6150},
    },
    "DRUID": {
        "lines": [574, 134, 573], "onePerLevel": True, "details": True,
        "spells": {"wrath": "Wrath", "starfire": "Starfire", "moonfire": "Moonfire", "insectSwarm": "Insect Swarm",
                   "claw": "Claw", "shred": "Shred", "rake": "Rake", "rip": "Rip", "ferociousBite": "Ferocious Bite",
                   "tigersFury": "Tiger's Fury", "maul": "Maul", "swipe": "Swipe"},
    },
})

# Talents (key, rank-1 spell, effect index (or one per client), Forever per, use[, only "era" / "forever"]).
# Forever values are mostly the full talent ("max") in its client text; [VERIFY] in game.
TALENTS.update({
    "ROGUE": [
        ("lethality", 14128, 0, "rank", "+value % crit damage bonus of Sinister Strike, Backstab, Hemorrhage"),
        ("impEviscerate", 14162, 0, "max", "+value % Eviscerate damage (Forever: Coup de Grace)"),
        ("impSliceAndDice", 14165, 0, "rank", "+value % Slice and Dice duration"),
        ("relentless", 14179, 0, "max", "finishers: value % per combo point to restore 25 energy (hand)"),
        ("sealFate", 14186, 0, "rank", "a builder crit: value % chance of an extra combo point (hand)"),
        ("ruthlessness", 14156, 0, "max", "finishers: value % chance of a combo point (hand)"),
        ("vilePoisons", 16513, 0, "max", "+value % poison damage"),
        ("impPoisons", 14113, 0, "max", "+value % chance to apply poisons"),
        ("dualWieldSpecRogue", 13715, 0, "max", "+value % off-hand damage"),
        ("aggression", 18427, 0, "rank", "+value % Sinister Strike and Eviscerate damage"),
        ("opportunity", 14057, 0, "max", "+value % Backstab damage"),
        ("swordSpecRogue", 13960, 0, "rank", "value % chance of an extra attack after a sword hit (hand)"),
        ("impBackstab", 13733, 0, "rank", "+value % Backstab crit", "era"),
        ("adrenalineRush", 13750, 0, "max", "the Adrenaline Rush ability"),
        ("bladeFlurry", 13877, 0, "max", "the Blade Flurry ability"),
        ("hemorrhage", 16511, 0, "max", "the Hemorrhage ability"),
        ("vigor", 14983, 0, "max", "+value maximum energy"),
        ("deadliness", 30902, 0, "max", "+value % attack power (in your sheet; moves item attack power)"),
    ],
    "HUNTER": [
        ("mortalShots", 19485, 0, "max", "+value % crit damage bonus of ranged attacks"),
        ("rangedSpec", 19507, 0, "max", "+value % ranged damage"),
        ("barrage", 19461, 0, "max", "+value % Multi-Shot damage (Forever: and Aimed Shot)"),
        ("impHuntersMark", 19421, 0, "max", "+value % Hunter's Mark attack power"),
        ("impSerpentSting", 19464, 0, "max", "+value % Serpent Sting damage"),
        ("impArcaneShot", 19454, 0, "max", "Arcane Shot cooldown value ms shorter (value is negative)"),
        ("efficiency", 19416, 0, "max", "shot and sting mana cost value % (negative)"),
        ("unleashedFury", 19616, 0, "max", "+value % pet damage"),
        ("ferocityPet", 19598, 0, "max", "+value % pet crit"),
        ("frenzy", 19621, 0, "max", "value % chance after a pet crit: pet haste (Frenzy aura)"),
        ("bestialWrath", 19574, 1, "max", "the Bestial Wrath ability"),
        ("bestialDiscipline", 19590, 0, "max", "+value % pet focus regeneration"),
        ("lightningReflexes", 19168, 0, "max", "+value % Agility (in your sheet; moves item Agility)"),
        ("impAspectHawk", 19552, 0, "max", "Auto Shot: value % chance of Quick Shots while the Hawk is up"),
        ("trueshot", 19506, 0, "max", "the Trueshot Aura ability"),
    ],
    "DRUID": [
        ("impWrath", 16814, 0, "rank", "Wrath cast value ms shorter (negative)"),
        ("impStarfire", 16850, {"era": 1, "forever": 0}, "max", "Starfire cast value ms shorter (negative)"),
        ("impMoonfire", 16821, 0, "rank", "+value % Moonfire damage and crit"),
        ("moonfury", 16896, 0, "rank", "+value % Starfire, Moonfire, Wrath damage"),
        ("vengeance", 16909, 0, "rank", "+value % of the spell crit bonus"),
        ("naturesGrace", 16880, 0, "max", "a spell crit: the next cast 0.5 s faster (hand)", "era"),
        ("savageFury", 16998, 0, "rank", "+value % Claw, Rake, Maul, Swipe (Forever: and Shred) damage"),
        ("bloodFrenzy", 16952, 0, "rank", "a builder crit in Cat Form: value % chance of a combo point (hand)", "era"),
        ("feralAggression", 16858, 1, "rank", "+value % Ferocious Bite damage"),
        ("naturalWeapons", 16902, 0, "rank", "+value % physical damage"),
        ("heartWild", 17003, 0, "max", "+value % Intellect (and Strength in Cat Form): moves item stats"),
        ("insectSwarm", 5570, 0, "max", "the Insect Swarm ability"),
    ],
})

TALENT_VALUES.update({
    "ROGUE": {
        # https://warcraft.wiki.gg/wiki/Relentless_Strikes_(Classic): 20 % chance per combo point, 25 energy.
        "relentless": [20],
        # https://warcraft.wiki.gg/wiki/Seal_Fate_(Classic): 20 / 40 / 60 / 80 / 100 % chance.
        "sealFate": [20, 40, 60, 80, 100],
        # https://warcraft.wiki.gg/wiki/Ruthlessness_(Classic): 20 / 40 / 60 % chance.
        "ruthlessness": [20, 40, 60],
        # https://warcraft.wiki.gg/wiki/Sword_Specialization_(Classic): 1 % per rank, an extra attack.
        "swordSpecRogue": [1, 2, 3, 4, 5],
    },
    "DRUID": {
        # https://warcraft.wiki.gg/wiki/Blood_Frenzy_(Classic): 50 / 100 % chance of an extra combo point.
        "bloodFrenzy": [50, 100],
        # https://warcraft.wiki.gg/wiki/Nature%27s_Grace_(Classic): the next spell's cast 0.5 s shorter.
        "naturesGrace": [500],
    },
})

CLASS_STATS.update({
    # https://www.warcrafttavern.com/forever/guides/stats/ (Forever) and
    # https://warcraft.wiki.gg/wiki/Agility (Classic): rogue 1 AP per Strength and per Agility,
    # 1 ranged AP per Agility, 29 Agility per 1 % crit at 60.
    "ROGUE": {"apPerStr": 1, "apPerAgi": 1, "rapPerAgi": 1, "agiPerCrit60": 29},
    # Hunter: 1 AP per Strength and per Agility, 2 ranged AP per Agility, 53 Agility per 1 % crit at 60;
    # 15 mana per Intellect and 1/5 mana per Spirit per 2 s tick, as the other 1/5 classes
    # (https://warcraft.wiki.gg/wiki/Mana_regeneration) [VERIFY Forever]: shots and stings run on mana.
    "HUNTER": {"apPerStr": 1, "apPerAgi": 1, "rapPerAgi": 2, "agiPerCrit60": 53, "manaPerInt": 15, "spiRegen": 0.2},
    # Druid: 2 AP per Strength, 1 AP per Agility in Cat Form only (the model takes it out in other forms),
    # 20 Agility per 1 % crit; 15 mana per Intellect; 60 Intellect per 1 % spell crit at 60 [VERIFY]
    # (the Forever guide gives 54-60 for casters; https://warcraft.wiki.gg/wiki/Intellect);
    # 1/5 mana per Spirit per 2 s tick (https://warcraft.wiki.gg/wiki/Mana_regeneration) [VERIFY].
    # Intellect / Spirit are converted by the engine (Sim.lua CasterStat), not by the model.
    "DRUID": {"apPerStr": 2, "apPerAgi": 1, "rapPerAgi": 0, "agiPerCrit60": 20, "intPerCrit60": 60, "manaPerInt": 15,
              "spiRegen": 0.2},
})

# Hand table: per-class mechanics the client tables do not hold as values.
CLASS_HAND = {
    "ROGUE": {
        # https://warcraft.wiki.gg/wiki/Energy: 20 energy every 2 s, 100 at most.
        "energyTick": 20, "energyEvery": 2, "energyMax": 100,
        # https://wowpedia.fandom.com/wiki/Eviscerate (patch 1.12.0: Eviscerate "increases in potency with
        # greater attack power"): 3 % of attack power per combo point (wowclassicdb.com/tbc/spell/31016: 0.03 per point).
        "eviscerateAP": 0.03,
        # Rupture: share of attack power over the whole bleed by combo points [VERIFY]
        # (wowclassicdb.com/tbc/spell/26867: 0.04 / 0.10 / 0.18 / 0.21 / 0.24).
        "ruptureAP": [0.04, 0.10, 0.18, 0.21, 0.24],
        # https://warcraft.wiki.gg/wiki/Relentless_Strikes_(Classic): 25 energy.
        "relentlessEnergy": 25,
        # https://warcraft.wiki.gg/wiki/Instant_Poison_VI_(Classic): 20 % chance per hit;
        # https://warcraft.wiki.gg/wiki/Deadly_Poison_V_(Classic): 30 % chance, stacks 5 times. Forever [VERIFY].
        "instantChance": 20, "deadlyChance": 30, "deadlyStacks": 5,
    },
    "HUNTER": {
        # Classic pets do not scale with the hunter's stats (the Classic Claw is flat damage:
        # https://warcraft.wiki.gg/wiki/Claw_(pet_ability)). Share of your ranged AP the pet gets, per client
        # [VERIFY Forever].
        "petRapShare": {"era": 0, "forever": 0},
        # A pet that is not out: level-based fallback. Weapon 2.0 s, damage level x 0.75-1.25 (CMaNGOS core,
        # hunter pets: https://github.com/cmangos/mangos-classic, Pet::InitStatsForLevel), AP 2 per Strength - 20
        # like a warrior (https://warcraft.wiki.gg/wiki/Attack_power), Strength from pet_levelstats (generated),
        # 5 % crit [VERIFY], a happy pet deals 125 % (https://warcraft.wiki.gg/wiki/Pet_happiness).
        "petSpeed": 2.0, "petDamageLow": 0.75, "petDamageHigh": 1.25, "petApPerStr": 2, "petApBase": -20,
        "petCrit": 5, "petHappy": 1.25,
        # https://warcraft.wiki.gg/wiki/Focus: 100 focus, 5 per second. Claw 25, Bite 35 focus
        # (https://warcraft.wiki.gg/wiki/Claw_(pet_ability), https://warcraft.wiki.gg/wiki/Bite_(pet_ability)) [VERIFY].
        "focusMax": 100, "focusPerSec": 5, "clawFocus": 25, "biteFocus": 35,
    },
    "DRUID": {
        "energyTick": 20, "energyEvery": 2, "energyMax": 100,
        # Ferocious Bite and Rip: share of attack power per combo point [VERIFY]
        # (wowclassicdb.com/tbc/spell/24248, /27008: Bite 0.03 per point; Rip 0.06 per point up to 4, 0.24 at 5).
        "biteAP": 0.03, "ripAP": [0.06, 0.12, 0.18, 0.24, 0.24],
    },
}

# Rogue poisons (weapon imbues): by temporary enchant ID, from the client tables (the imbue spell's
# enchant, the same-named Nature damage spell); chances from CLASS_HAND.
POISON_NAMES = {
    "instant": ["Instant Poison", "Instant Poison II", "Instant Poison III", "Instant Poison IV",
                "Instant Poison V", "Instant Poison VI"],
    "deadly": ["Deadly Poison", "Deadly Poison II", "Deadly Poison III", "Deadly Poison IV", "Deadly Poison V"],
}

BUFF_NAMES += ["Aspect of the Hawk"]


def poisons(t):
    by_name = collections.defaultdict(list)
    for sid, name in t["names"].items():
        by_name[name].append(sid)
    out = {}
    for kind, names in POISON_NAMES.items():
        for rank, name in enumerate(names, 1):
            enchant, damage = None, None
            for sid in sorted(by_name.get(name, [])):
                if 398000 <= sid < 470000:
                    continue
                e = spell_entry(t, sid)
                for x in e["eff"]:
                    if x[0] in (54, 360) and x[4] > 0 and not enchant:
                        enchant = x[4]
                if e["school"] != 8 or e["cast"]:
                    continue
                if not damage and any((kind == "instant" and x[0] == 2) or (kind == "deadly" and x[0] == 6 and x[1] == 3)
                                      for x in e["eff"]):
                    damage = e
                    x = spell_details(t, sid)
                    if x:
                        damage["x"] = x
            if enchant and damage:
                out["e%d" % enchant] = {"kind": kind, "rank": rank, "label": name, "spell": damage}
    return out


def pet_stats(sql):
    """Hunter pets' Strength and Agility by level (CMaNGOS pet_levelstats, creature_entry 1 = hunter pets)."""
    st, ag = {}, {}
    for r in table(sql, "pet_levelstats"):
        if r["creature_entry"] == "1":
            st[int(r["level"])] = int(r["str"])
            ag[int(r["level"])] = int(r["agi"])
    top = max(st)
    return {"str": [st.get(lv, st[top]) for lv in range(1, 64)], "agi": [ag.get(lv, ag[top]) for lv in range(1, 64)]}

# Aura types (SpellEffect.EffectAura) that move what the simulator reads.
AURA = {99: "ap", 124: "rap", 29: "stat", 137: "statPct", 52: "crit", 13: "spell", 138: "haste"}
STAT_INDEX = {-1: "all", 0: "str", 1: "agi", 2: "sta", 3: "int", 4: "spi"}


# ===========================================================================
# Hybrids: Paladin and Shaman (SimClassesHybrids.lua). Hand tables, each line
# with its public source; everything else comes from the client tables.
# Skill lines (SkillLine / SkillLineAbility): paladin Retribution 184, Holy 594,
# Protection 267; shaman Elemental Combat 375, Enhancement 373, Restoration 374.
# ===========================================================================
HYBRID_MODELS = {
    "PALADIN": {
        "lines": [184, 594, 267],
        "spells": {
            "sealOfCommand": "Seal of Command", "sealOfRighteousness": "Seal of Righteousness",
            "judgement": "Judgement", "consecration": "Consecration", "hammerOfWrath": "Hammer of Wrath",
            "holyShock": "Holy Shock", "exorcism": "Exorcism",
        },
        # Vengeance's damage aura (rank 1: its duration and, on Forever, its stack limit).
        "extra": {"vengeanceAura": 20050},
    },
    "SHAMAN": {
        "lines": [375, 373, 374],
        "spells": {
            "lightningBolt": "Lightning Bolt", "chainLightning": "Chain Lightning", "earthShock": "Earth Shock",
            "flameShock": "Flame Shock", "stormstrike": "Stormstrike", "windfuryWeapon": "Windfury Weapon",
            "flametongueWeapon": "Flametongue Weapon", "rockbiterWeapon": "Rockbiter Weapon",
        },
        # Elemental Mastery (Era) / Lightning Mastery (Forever) share this ID; the effect kinds say which;
        # Clearcasting is Elemental Focus's aura (one free spell).
        "extra": {"elementalMastery": 16166, "clearcasting": 16246},
    },
}

HYBRID_TALENTS = {
    # Sources for what each talent does: the client's own text (Spell.Description), and
    # https://warcraft.wiki.gg/wiki/Paladin_talents_(Classic), https://warcraft.wiki.gg/wiki/Shaman_talents_(Classic).
    "PALADIN": [
        ("impJudgement", 25956, 0, "rank", "Judgement cooldown value ms shorter (value is negative)"),
        ("sealOfCommand", 20375, 0, "max", "the Seal of Command spell"),
        ("twoHandSpec", 20111, 0, "rank", "+value % damage with a two-hand weapon (Forever: Physical and Holy)"),
        ("oneHandSpec", 20196, 0, "rank", "+value % damage with a one-hand weapon"),
        ("sanctityAura", 20218, 0, "max", "+value % Holy damage while the aura is up (the model keeps it up)"),
        ("vengeance", 20049, 0, "max", "after a crit: Physical and Holy damage up (Era value: HYBRID vengeanceEra)"),
        ("impSeals", 20224, 0, "rank", "+value % Seal of Righteousness / Judgement damage (Forever: every seal)"),
        ("consecration", 26573, 0, "max", "the Consecration spell"),
        ("holyShock", 20473, 0, "max", "the Holy Shock spell"),
        ("holyShield", 20925, 0, "max", "Protection marker only (the dummy never attacks: no blocks)"),
        ("divineStrength", 20262, 0, "rank", "+value % Strength: an item's Strength counts that much more"),
    ],
    "SHAMAN": [
        ("concussion", 16035, 0, "rank", "+value % Lightning Bolt / Chain Lightning / Shock damage (Forever: Earth Shock)"),
        ("callOfThunder", 16041, 0, "rank", "Era: +value % crit for Lightning Bolt and Chain Lightning"),
        ("tidalMastery", 16194, 0, "rank", "Era: +value % crit for lightning spells (Forever: healing only)"),
        ("elementalFocus", 16164, 0, "max", "a chance (HYBRID elementalFocusChance) of a free next damage spell"),
        ("elementalFury", 16089, 0, "max", "+value % to the crit bonus of Fire, Frost and Nature spells"),
        ("lightningMastery", 16578, 0, "rank", "Lightning Bolt / Chain Lightning cast time value ms shorter"),
        ("elementalMastery", 16166, 0, "max", "Elemental Mastery (Era) / Lightning Mastery (Forever) cooldown"),
        ("flurry", 16256, 0, "rank", "after a melee crit: haste on the next 3 swings (TALENT_VALUES)"),
        ("elementalWeaponsFT", 16266, 1, "rank", "+value % Flametongue Weapon damage"),
        ("elementalWeaponsWF", 16266, 2, "rank", "+value % Windfury Weapon attack power bonus"),
        ("weaponMastery", 29082, 0, "rank", "+value % weapon damage"),
        ("stormstrike", 17364, 0, "max", "the Stormstrike ability"),
    ],
}

HYBRID_TALENT_VALUES = {
    "SHAMAN": {
        # https://warcraft.wiki.gg/wiki/Flurry_(Classic) (shaman: same 10 / 15 / 20 / 25 / 30 % on the next 3 swings);
        # the talent's rank spells hold a dummy 1, the haste sits in the triggered aura (16257 ...).
        "flurry": [10, 15, 20, 25, 30],
    },
}

# Class stat conversions (level 60). Source for every number on this line:
# https://blizzardwatch.com/2019/06/17/wow-classic-primary-secondary-stats-attributes/ (Classic):
# paladins and shamans +2 AP per Strength, +1 % crit per 20 Agility, +15 mana per Intellect,
# paladins +1 % spell crit per 54 Intellect, shamans per 59.5. Shamans get no attack power from
# Agility in Classic [VERIFY on Forever: later versions give 2]. Only item swaps use these: the
# sheet itself is read from the game. Spirit: 1/5 mana per point per 2 s tick, as the warlock's
# (https://warcraft.wiki.gg/wiki/Mana_regeneration, Classic class list) [VERIFY].
# The engine converts Intellect / Spirit (Sim.lua CasterStat) with the same keys for every class.
HYBRID_CLASS_STATS = {
    "PALADIN": {"apPerStr": 2, "apPerAgi": 0, "agiPerCrit60": 20, "rapPerAgi": 1, "manaPerInt": 15, "intPerCrit60": 54,
                "spiRegen": 0.2},
    "SHAMAN": {"apPerStr": 2, "apPerAgi": 0, "agiPerCrit60": 20, "rapPerAgi": 1, "manaPerInt": 15, "intPerCrit60": 59.5,
               "spiRegen": 0.2},
}

# Rules the client text names but does not store as a number, or stores only as text.
HYBRID = {
    # Seal of Command: about 7 procs per minute (chance per swing = 7 x speed / 60); the client gives the
    # 1 s internal cooldown (SpellAuraOptions.ProcCategoryRecovery, read below) and the 70 % of weapon
    # damage (spell 20424). https://classic.wowhead.com/forums&topic=41068/ret-paladins-and-slow-weapons,
    # PPM rule: https://warcraft.wiki.gg/wiki/Procs_per_minute
    "socPPM": 7,
    # Judgement of Command does half damage to a target that is not stunned: the client text ("$/2;")
    # and https://warcraft.wiki.gg/wiki/Seal_of_Command (patch 1.9.0 note).
    "judgementOfCommandShare": 0.5,
    # Seals and Flametongue add damage per swing in proportion to weapon speed: the client text gives
    # value/87 (or /77) .. value/25 over the weapon speeds, i.e. value x speed / 100 with the slowest
    # weapons at 4.0 s ("Slower weapons cause more ... per swing"; our reading [VERIFY]), and
    # https://warcraft.wiki.gg/wiki/Seal_of_Righteousness (damage over time the same at any speed).
    "perSwingDivisor": 100,
    # Forever's Seal of Righteousness adds spell power per swing: 7.65 % at the fast end, 12 % at the
    # slow end (client SpellDescriptionVariables 1023: $1h = 0.0765 x SPH, $2h = 0.12 x SPH), between
    # the speeds that give value/87 and value/25.
    "sorSpFast": 0.0765, "sorSpSlow": 0.12, "speedFast": 1.15, "speedSlow": 4.0,
    # Era Vengeance per rank: the triggered auras 20050 / 20052-20055 hold 3 / 6 / 9 / 12 / 15 % (client tables);
    # https://warcraft.wiki.gg/wiki/Vengeance_(Classic).
    "vengeanceEra": [3, 6, 9, 12, 15],
    # Windfury Weapon: 20 % chance per hit (client text), two extra attacks (client: effect 19 of the
    # value spell), no internal cooldown and it does not proc from its own attacks:
    # https://warcraft.wiki.gg/wiki/Windfury_Weapon (Classic section). Forever's cooldown is unknown [VERIFY].
    "wfChance": 20, "wfIcd": {"era": 0, "forever": 0},
    # Elemental Focus: 10 % chance after a Fire / Frost / Nature damage spell (Era: SpellAuraOptions.ProcChance;
    # Forever: the talent's effect value).
    "elementalFocusChance": 10,
    # Consecration ticks once a second, Flame Shock every 3 s, when the client tables give no period
    # (https://warcraft.wiki.gg/wiki/Consecration, https://warcraft.wiki.gg/wiki/Flame_Shock).
    "consecrationTick": 1, "flameShockTick": 3,
}

# Buffs that never move the sheet (seals, auras, shields): known, so they do not label a run
# "with your current buffs". Seal of the Crusader moves attack power: subtracted like the others.
HYBRID_BUFF_NAMES = ["Seal of the Crusader", "Blessing of Wisdom", "Greater Blessing of Wisdom"]
NEUTRAL_BUFF_NAMES = ["Seal of Command", "Seal of Righteousness", "Sanctity Aura", "Retribution Aura",
                      "Devotion Aura", "Concentration Aura", "Righteous Fury", "Lightning Shield", "Water Shield"]

MODELS.update(HYBRID_MODELS)
TALENTS.update(HYBRID_TALENTS)
TALENT_VALUES.update(HYBRID_TALENT_VALUES)
CLASS_STATS.update(HYBRID_CLASS_STATS)
BUFF_NAMES.extend(HYBRID_BUFF_NAMES)

REF_RE = re.compile(r"(\d{3,})[smMdoatuhn]\d?")


def hybrid_post(t, product, data, refresh):
    """Adds to the hybrids' spell entries what their models need from the client tables:
    `refs` (the spells the client text takes its numbers from, in text order, with their effects),
    `dur` (ms), `tick` (aura period, ms), `aura` (proc chance, charges, internal cooldown, stacks),
    and drops rows nobody casts (triggered copies with no cost and no global cooldown)."""
    tag = "wowf" if product == "wowf" else "era"
    desc = {int(r["ID"]): r["Description_lang"] for r in rows(product, "Spell", refresh)}
    dur = {int(r["ID"]): num(r["Duration"]) for r in rows(product, "SpellDuration", refresh)}
    opts = {}
    for r in rows(product, "SpellAuraOptions", refresh):
        if int(r.get("DifficultyID") or 0) == 0:
            opts[int(r["SpellID"])] = r
    period = {}
    for sid, effs in t["effects"].items():
        for e in effs:
            p = num(e.get("EffectAuraPeriod"))
            if p and sid not in period:
                period[sid] = p

    def extras(e):
        sid = e["id"]
        m = t["misc"].get(sid, {})
        d = dur.get(int(m.get("DurationIndex") or 0), 0)
        if d:
            e["dur"] = d
        if period.get(sid):
            e["tick"] = period[sid]
        o = opts.get(sid)
        if o:
            e["aura"] = {"chance": num(o["ProcChance"]), "charges": num(o["ProcCharges"]),
                         "icd": num(o["ProcCategoryRecovery"]), "stacks": num(o["CumulativeAura"])}
        refs, seen = [], {sid}
        for ref in REF_RE.findall(desc.get(sid, "")):
            rid = int(ref)
            if rid in seen or rid not in t["names"]:
                continue
            seen.add(rid)
            r = {"id": rid, "eff": effects(t, rid)}
            rl = t["levels"].get(rid, {})
            if num(rl.get("MaxLevel")):
                r["level"], r["maxLevel"] = num(rl.get("SpellLevel")), num(rl.get("MaxLevel"))
            rm = t["misc"].get(rid, {})
            if dur.get(int(rm.get("DurationIndex") or 0)):
                r["dur"] = dur[int(rm["DurationIndex"])]
            if period.get(rid):
                r["tick"] = period[rid]
            refs.append(r)
        if refs:
            e["refs"] = refs

    for cls in HYBRID_MODELS:
        for key, entries in data["spells"][cls].items():
            if key not in HYBRID_MODELS[cls].get("extra", {}):
                kept = [e for e in entries if not (e["power"] is None and e["cost"] == 0 and e["gcd"] == 0)]
                entries[:] = kept or entries
            for e in entries:
                extras(e)
    for sid, name in t["names"].items():
        if name in NEUTRAL_BUFF_NAMES and sid not in data["buffs"]:
            data["buffs"][sid] = {"none": 0}


# The wago.tools exports the committed SimData.lua was built from (tools/cache/), by set: the
# build each was taken at and the day. wago.tools serves the current build only, so a plain run
# rebuilds this data only from the same cache files; a table missing from the cache stops the run
# (fetching it alone would mix today's build with the cached ones), and --refresh fetches every
# table again and needs --builds to record what it fetched (https://wago.tools/api/builds).
SOURCES = [
    ("Forever spell and trait tables", "wowf",
     "SpellName Spell SpellEffect SpellMisc SpellPower SpellLevels SpellCastTimes SpellCooldowns SpellDuration "
     "SpellAuraOptions SpellClassOptions SpellCategories SkillLineAbility Talent TraitTree TraitCond TraitNode "
     "TraitNodeXTraitNodeEntry TraitNodeEntry TraitDefinition TraitDefinitionEffectPoints CurvePoint",
     "not recorded at fetch time (the Forever client installed that day was 1.60.1.70938)", "2026-11-15"),
    ("Forever item tables", "wowf",
     "ItemEffect ItemSet ItemSetSpell SpellItemEnchantment SpellProcsPerMinute",
     "1.60.1.70888", "2026-11-10"),
    ("Era tables", "wow_classic_era", "every table read for Era", "not recorded at fetch time", "2026-11-10"),
]


def rows(product, name, refresh):
    csv.field_size_limit(min(sys.maxsize, 2 ** 31 - 1))
    tag = "wowf" if product == "wowf" else "era"
    fname = f"wago_{tag}_{name}.csv"
    if not refresh and not (CACHE / fname).exists():
        raise SystemExit(f"{fname} is not in tools/cache: fetching it alone would mix wago's current build with the "
                         "cached ones. Restore the cache, or fetch everything with --refresh --builds wowf=<build>,era=<build>.")
    text = fetch(WAGO.format(name, product), fname, refresh)
    return list(csv.DictReader(io.StringIO(text)))


def num(v, default=0):
    try:
        f = float(v)
    except (TypeError, ValueError):
        return default
    return int(f) if f == int(f) else round(f, 4)


def load(product, refresh):
    t = {"product": product}
    t["names"] = {int(r["ID"]): r["Name_lang"] for r in rows(product, "SpellName", refresh)}
    t["effects"] = collections.defaultdict(list)
    for r in rows(product, "SpellEffect", refresh):
        if int(r.get("DifficultyID") or 0) == 0:
            t["effects"][int(r["SpellID"])].append(r)
    t["misc"] = {}
    for r in rows(product, "SpellMisc", refresh):
        if int(r.get("DifficultyID") or 0) == 0:
            t["misc"][int(r["SpellID"])] = r
    t["cast"] = {int(r["ID"]): num(r["Base"]) for r in rows(product, "SpellCastTimes", refresh)}
    t["duration"] = {int(r["ID"]): num(r["Duration"]) for r in rows(product, "SpellDuration", refresh)}
    t["cd"] = {int(r["SpellID"]): r for r in rows(product, "SpellCooldowns", refresh) if int(r.get("DifficultyID") or 0) == 0}
    t["power"] = collections.defaultdict(list)
    for r in rows(product, "SpellPower", refresh):
        t["power"][int(r["SpellID"])].append(r)
    t["levels"] = {int(r["SpellID"]): r for r in rows(product, "SpellLevels", refresh) if int(r.get("DifficultyID") or 0) == 0}
    t["ability"] = collections.defaultdict(set)
    t["sla"] = {}                                   # (skill line, spell) -> SkillLineAbility row
    for r in rows(product, "SkillLineAbility", refresh):
        t["ability"][int(r["SkillLine"])].add(int(r["Spell"]))
        t["sla"].setdefault((int(r["SkillLine"]), int(r["Spell"])), r)
    t["talent"] = rows(product, "Talent", refresh)
    t["live"] = {}
    if product == "wowf":
        t["live"] = live_trees(product, refresh)
        t["tdep"] = trait_effect_points(rows(product, "TraitDefinitionEffectPoints", refresh))
        t["curves"] = collections.defaultdict(list)
        for r in rows(product, "CurvePoint", refresh):
            t["curves"][int(r["CurveID"])].append((int(r["OrderIndex"]), float(r["Pos_0"]), float(r["Pos_1"])))
    return t


# ---------------------------------------------------------------------------
# Forever's talents are traits: one spell per talent, its rank's value is the
# TraitDefinitionEffectPoints row for (definition, effect index) read on its
# CurvePoint curve at x = rank. That value REPLACES the spell effect's base
# points (all rows carry OperationType 0, "set"; the values only fit "set": an
# add would give Improved Slam -750 / -1000, a multiply would leave every talent
# whose spell holds 0, Unbridled Wrath or Improved Seals, at 0). The client's own
# talent text prints the curve value (Improved Slam "${$m1/-1000}.2 sec": 0.25 /
# 0.50 s from the curve, 0.50 at both ranks from the spell).
# The live tree per class is the one with TraitCond point-spend gates (18-19 rows
# each); 1081 (shaman) and 1083 (druid) are stale partial copies without them,
# and the client's Talent table is a stale copy of the Classic trees.
# ---------------------------------------------------------------------------
GATES = 10              # a live tree has 18-19 TraitCond rows; the stale 1058 has 1, 1187-1189 have 2
LIVE_TREES = {1082: "SHAMAN", 1089: "DRUID", 1091: "HUNTER", 1100: "PALADIN", 1111: "ROGUE", 1112: "MAGE",
              1114: "PRIEST", 1116: "WARLOCK", 1117: "WARRIOR"}

# Season of Discovery rune spells (IDs 398000-499999) share names and levels with
# real ranks in both clients' SkillLineAbility; Forever adopted some of them
# (trait talents, trained spells). Inside the range a rank is kept on Forever only
# when it is in the class's live tree or its Forever SkillLineAbility row says it
# is learned normally (AcquireMethod 0 or 2, at a level of 2 or more; 3 = rune);
# on Era nothing in the range is kept. Outside the range nothing changes.
RUNE_RANGE = (398000, 500000)
LEARNED = (0, 2)


def in_rune_range(sid):
    return RUNE_RANGE[0] <= sid < RUNE_RANGE[1]


def trait_effect_points(table_rows):
    """{(definition, effect index): (curve, operation)}. Only "set" (0) is understood: the curve
    value replaces the effect's base points; any other operation stops the generator."""
    out = {}
    for r in table_rows:
        if int(r["OperationType"]) != 0:
            raise SystemExit(f"TraitDefinitionEffectPoints {r['ID']}: OperationType {r['OperationType']}, only 0 (set) is read")
        out[(int(r["TraitDefinitionID"]), int(r["EffectIndex"]))] = (int(r["CurveID"]), int(r["OperationType"]))
    return out


def check_gates(gated):
    """Every LIVE_TREES tree keeps its point-spend gates; no other tree has them (a new live tree)."""
    for tree in LIVE_TREES:
        if gated.get(tree, 0) < GATES:
            raise SystemExit(f"trait tree {tree} has no point-spend gates: not the live tree any more")
    for tree, n in sorted(gated.items()):
        if n >= GATES and tree not in LIVE_TREES:
            raise SystemExit(f"trait tree {tree} has {n} point-spend gates but is not in LIVE_TREES: a new live tree?")


def live_trees(product, refresh):
    """{class: {spell: (definition, max rank)}} from the live trait trees."""
    gated = collections.Counter(int(r["TraitTreeID"]) for r in rows(product, "TraitCond", refresh))
    check_gates(gated)
    node_tree = {int(r["ID"]): int(r["TraitTreeID"]) for r in rows(product, "TraitNode", refresh)}
    entry_node = {int(r["TraitNodeEntryID"]): int(r["TraitNodeID"]) for r in rows(product, "TraitNodeXTraitNodeEntry", refresh)}
    defs = {int(r["ID"]): int(r["SpellID"]) for r in rows(product, "TraitDefinition", refresh)}
    out = {cls: {} for cls in LIVE_TREES.values()}
    for r in rows(product, "TraitNodeEntry", refresh):
        cls = LIVE_TREES.get(node_tree.get(entry_node.get(int(r["ID"]))))
        sid = defs.get(int(r["TraitDefinitionID"]), 0)
        if cls and sid > 0:
            out[cls][sid] = (int(r["TraitDefinitionID"]), int(r["MaxRanks"]))
    return out


def curve_at(points, x, what=""):
    """A CurvePoint curve's value at x = rank. Every live curve has a point at each rank: a missing
    one stops the generator (no clamping or interpolation)."""
    for _, px, py in points:
        if px == x:
            return py
    raise SystemExit(f"curve {what}: no point at rank {x}")


def effect_value(e):
    """(low, high) of one SpellEffect row. Era rows hold BasePoints + DieSides
    (the 1.12 convention: value = BasePoints + 1 .. BasePoints + DieSides);
    Forever rows hold the value itself in EffectBasePointsF.

    Forever's values differ from Era's by 20-65 % for the same spell IDs (Shadow
    Bolt R10 268 vs 482-538, Wrath R8 91 vs 236-264) and the table says nothing
    of how its engine scales them [VERIFY in game]. So the simulator reads each
    damage spell's own text first at run time (Sim.ReadSpells, the game's
    description) and uses these values only where the text does not read, marking
    such a result an estimate; `/talod probe` prints the text next to them."""
    if "EffectDieSides" in e:
        bp, die = num(e["EffectBasePoints"]), num(e["EffectDieSides"])
        return (bp + 1, bp + die) if die >= 1 else (bp, bp)
    # Forever: SpellEffect.Variance is the range's width as a share of the value, centred on it
    # (Lightning Bolt rank 1: 16, variance 0.1429 -> 15-17, as Classic; the game's Holy Strike text
    # on a Forever client, 45 to 58, is the same 25 % width as its variance 0.25). The midpoints are
    # unchanged. [VERIFY] how Forever scales such a value with the level: Holy Strike (10333) holds
    # 93 at spell level 60 with 3.2 points per level, which does not give 45-58 at level 17.
    v = num(e["EffectBasePointsF"])
    var = num(e.get("Variance"))
    if var and v:
        return int(round(v * (1 - var / 2))), int(round(v * (1 + var / 2)))
    return v, v


def effects(t, sid):
    out = []
    for e in sorted(t["effects"].get(sid, []), key=lambda e: int(e["EffectIndex"])):
        lo, hi = effect_value(e)
        out.append([num(e["Effect"]), num(e["EffectAura"]), lo, hi, num(e["EffectMiscValue_0"]),
                    num(e["EffectBonusCoefficient"]), num(e["BonusCoefficientFromAP"]), num(e["EffectRealPointsPerLevel"]),
                    num(e["EffectTriggerSpell"]), num(e["EffectAuraPeriod"])])
    return out


PERIODIC_CAN_CRIT = 0x200       # SpellMisc.Attributes_8


# What the game reports where its client tables say otherwise (read in game; the game's answer
# wins at run time anyway, this is the fallback when it does not answer). Forever 1.60.1.70938:
# Stormstrike's base cooldown 8 s (GetSpellBaseCooldown; SpellCooldowns says 6 s).
CLIENT_READS = {("wowf", 17364): {"cd": 8000}}


def spell_entry(t, sid):
    m = t["misc"].get(sid, {})
    cd = t["cd"].get(sid, {})
    lv = t["levels"].get(sid, {})
    cost, ptype, pct = 0, None, 0
    for p in t["power"].get(sid, []):
        pt = int(p["PowerType"])
        if pt in (0, 1, 3):          # mana, rage (tenths), energy
            ptype, cost, pct = pt, num(p["ManaCost"]), num(p.get("PowerCostPct"))
            break
    e = {
        "id": sid, "level": num(lv.get("SpellLevel")), "maxLevel": num(lv.get("MaxLevel")), "school": num(m.get("SchoolMask"), 1),
        "dur": t["duration"].get(int(m.get("DurationIndex") or 0), 0),
        "cast": t["cast"].get(int(m.get("CastingTimeIndex") or 0), 0),
        "cd": max(num(cd.get("RecoveryTime")), num(cd.get("CategoryRecoveryTime"))),
        "gcd": num(cd.get("StartRecoveryTime")), "power": ptype, "cost": cost, "eff": effects(t, sid),
    }
    # A cost given as a share of base mana (SpellPower.PowerCostPct; Forever's Arcane Shot: 11 %):
    # `costPct`, resolved against the character's base mana. `cost` stays the flat part (often 0).
    if pct and pct > 0:
        e["costPct"] = pct
    # SpellMisc.Attributes_8 bit 0x200: the spell's periodic damage can crit.
    if num(m.get("Attributes_8")) & PERIODIC_CAN_CRIT:
        e["dotCrit"] = True
    over = CLIENT_READS.get((t.get("product"), sid))
    if over:
        e.update(over)
        e["fromGame"] = True
    return e


def spell_details(t, sid):
    """Optional details of a spell (models with "details"): duration (ms), and
    per effect the points per combo point, the tick period (ms) and the chain
    amplitude (Ferocious Bite's damage per extra energy on Era)."""
    m = t["misc"].get(sid, {})
    x = {}
    dur = t["duration"].get(int(m.get("DurationIndex") or 0), 0)
    if dur and dur > 0:
        x["dur"] = dur
    effs = sorted(t["effects"].get(sid, []), key=lambda e: int(e["EffectIndex"]))
    for field, key in (("EffectPointsPerResource", "ppr"), ("EffectAuraPeriod", "per"), ("EffectChainAmplitude", "amp")):
        vals = [num(e.get(field)) for e in effs]
        none = (0, 1) if key == "amp" else (0,)          # an amplitude of 1 (or 0) means "none"
        if any(v not in none for v in vals):
            x[key] = vals
    return x


def rune_range_ok(t, model, cls, sid):
    """How a rank inside RUNE_RANGE is learned: "tree" (live trait tree), "trained"
    (SkillLineAbility), or None: left out (see RUNE_RANGE). Era (no live trees): None."""
    live = t["live"].get(cls)
    if not live:
        return None
    if sid in live:
        return "tree"
    for line in model["lines"]:
        r = t["sla"].get((line, sid))
        if r and num(r.get("AcquireMethod")) in LEARNED and num(t["levels"].get(sid, {}).get("SpellLevel")) >= 2:
            return "trained"
    return None


def item_spell_kept(t, sid):
    """The same rule for a spell an item row names (equip, use or proc spell): outside RUNE_RANGE
    always; inside it on Forever only a spell some class learns (a live tree, or a SkillLineAbility
    row with AcquireMethod 0 / 2 at a level of 2 or more); on Era never (Era's Quel'Serrar names
    465693, a Season of Discovery clean-up spell)."""
    if not in_rune_range(sid):
        return True
    if not t["live"]:
        return False
    if any(sid in live for live in t["live"].values()):
        return True
    lv = num(t["levels"].get(sid, {}).get("SpellLevel"))
    return lv >= 2 and any(num(r.get("AcquireMethod")) in LEARNED for (_, s), r in t["sla"].items() if s == sid)


def class_spells(t, model, cls=None):
    ids = set()
    for line in model["lines"]:
        ids |= t["ability"].get(line, set())
    out = {}
    for key, name in model["spells"].items():
        names = set(name) if isinstance(name, (list, tuple)) else {name}   # the clients may name it differently
        ranks = [sid for sid in ids if t["names"].get(sid) in names and t["effects"].get(sid)]
        ranks = [sid for sid in ranks if not in_rune_range(sid) or rune_range_ok(t, model, cls, sid)]
        # A rank-less copy with a single 1-point effect (Execute 20647) is the server's helper, not a rank.
        ranks = [sid for sid in ranks if t["levels"].get(sid) is not None]
        ranks.sort(key=lambda sid: (num(t["levels"][sid].get("SpellLevel")), sid))
        if model.get("onePerLevel"):
            # Several spells at one level (an ability and its helpers): the lowest ID is the ability.
            seen, kept = set(), []
            for sid in ranks:
                lv = num(t["levels"][sid].get("SpellLevel"))
                if lv not in seen:
                    seen.add(lv)
                    kept.append(sid)
            ranks = kept
        entries = [spell_entry(t, sid) for sid in ranks]
        for e in entries:
            if in_rune_range(e["id"]):
                e["learn"] = rune_range_ok(t, model, cls, e["id"])      # checked by the data tests
        if key in model.get("castOnly", ()):
            entries = [e for e in entries if e["cost"] > 0 or e["cd"] > 0]
        entries = [e for e in entries if not (len(e["eff"]) == 1 and e["eff"][0][2] == 1 and e["cost"] <= 1 and e["level"] <= 1
                                              and e["eff"][0][0] == 2)]
        if not entries:
            raise SystemExit(f"no ranks found for {name}")
        if key in model.get("triggers", ()):
            # The damage sits in the spell each tick triggers (Arcane Missiles' missiles).
            for e in entries:
                trig = next((x[8] for x in e["eff"] if x[8]), 0)
                if trig:
                    e["tr"] = effects(t, trig)
                    lv = t["levels"].get(trig, {})
                    e["trLevel"], e["trMaxLevel"] = num(lv.get("SpellLevel")), num(lv.get("MaxLevel"))
        out[key] = entries
    for key, sid in model.get("extra", {}).items():
        out[key] = [spell_entry(t, sid)]
    if model.get("details"):
        for entries in out.values():
            for e in entries:
                x = spell_details(t, e["id"])
                if x:
                    e["x"] = x
    return out


# Forever: the live tree's spell where it is not the talent's Classic rank-1 spell
# (the same talent under a new ID, or several Classic talents merged into one),
# with the effect index holding the key's value. Weaponmaster (1290261) holds
# the three weapon specializations: $s1 crit, $s2 armor ignored, $s3 extra attack.
FOREVER_TALENT = {
    ("WARRIOR", "axeSpec"): (1290261, 0),
    ("WARRIOR", "maceSpec"): (1290261, 1),
    ("WARRIOR", "swordSpec"): (1290261, 2),
    ("WARLOCK", "conflagrate"): (1293817, 0),
    ("HUNTER", "trueshot"): (1299346, 0),
    ("PALADIN", "holyShock"): (1311606, 0),
    ("SHAMAN", "callOfThunder"): (16120, 0),
}
# Forever-only talents the models' keys did not hold (key, spell, effect index, use).
# Every live-tree spell inside RUNE_RANGE is added too, keyed by its name.
# Curve values the game has confirmed, per rank read: key -> {check: what was read, build, value
# per rank read}. The entry keeps `verify` and `alt` (they hold for the ranks not read); `confirmed`
# names the ranks read. Fire Power: the spell's own description on a Forever 1.60.1.70938 client (a
# level-17 priest's view of spell 11124), "3% per your Fire effects ... up to a maximum increase of
# 12%": 3 = the curve's rank 3 (and the spell row's 3). The curve is 1 / 2 / 3, linear through 0,
# but that read is the spell row's text, not the talent at a rank, so ranks 1 and 2 stay unconfirmed.
CONFIRMED_TALENTS = {
    ("MAGE", "firePower"): {"check": "spell 11124 description (Fire Power): 3 % per Fire effect, up to 12 %",
                            "build": "1.60.1.70938", "ranks": {3: 3}},
}
FOREVER_TALENTS_EXTRA = {
    "DRUID": [("rendAndTear", 1223246, 0, "+value % crit with Shred and Ferocious Bite against a bleeding target")],
}


def check_confirmed(cls, key, curve, conf):
    """A value the game showed must be the curve's at that rank: anything else stops the generator."""
    for r, v in conf["ranks"].items():
        if r < 1 or r > len(curve) or curve[r - 1] != v:
            raise SystemExit(f"{cls} {key}: confirmed rank {r} is {v}, the curve says "
                             f"{curve[r - 1] if 1 <= r <= len(curve) else 'nothing'}")


def talent_key(name):
    words = re.sub(r"[^A-Za-z0-9 ]", "", name).split()
    return words[0].lower() + "".join(w[:1].upper() + w[1:] for w in words[1:])


def effect_points(t, sid, index):
    """The spell's base points on effect `index` (SpellEffect.EffectIndex, not list position), or None."""
    for e in t["effects"].get(sid, []):
        if int(e["EffectIndex"]) == index:
            # The stored value itself (a talent spell's points have no range; an ability's centre).
            return num(e["EffectBasePointsF"]) if "EffectBasePointsF" in e else effect_value(e)[0]
    return None


def effect_indexes(t, sid, d):
    """Every EffectIndex the spell has a row for or a trait curve points at."""
    return sorted({int(e["EffectIndex"]) for e in t["effects"].get(sid, [])} | {i for (dd, i) in t["tdep"] if dd == d})


def spell_reading(spell, per, maxr):
    """The spell row's own value per rank: x rank ("rank"), shared out ("max"), else as it stands."""
    v = spell or 0
    if per == "rank":
        return [num(v * r) for r in range(1, maxr + 1)]
    if per == "max":
        return [num(v * r / max(1, maxr)) for r in range(1, maxr + 1)]
    return [num(v)] * maxr


def forever_values(t, cls, sid, index, per=None):
    """(values per rank, curve or None, spell value, [VERIFY] text or None, alt or None) of one trait
    spell's effect. Every curve value is [VERIFY] until the in-game talent text confirms it (the
    client's server code is not in the tables); `alt` is the other end of the range: the spell row's
    own value per rank (0 where the spell holds 0)."""
    d, maxr = t["live"][cls][sid]
    spell = effect_points(t, sid, index)
    c = t["tdep"].get((d, index))
    if c:
        if not t["curves"].get(c[0]):
            raise SystemExit(f"curve {c[0]} of trait definition {d} has no points")
        curve = [num(curve_at(t["curves"][c[0]], r, "%d (spell %d effect %d)" % (c[0], sid, index))) for r in range(1, maxr + 1)]
        verify = "[VERIFY] curve %s, spell %s" % ("/".join(str(v) for v in curve), num(spell or 0))
        return curve, curve, spell, verify, spell_reading(spell, per, maxr)
    return spell_reading(spell, per, maxr), None, spell, None, None


def approx_eq(a, b):
    return abs(a - b) < 1e-6


def forever_talents(t, cls):
    """Forever: every modelled talent from the live trait tree (see LIVE_TREES)."""
    live = t["live"][cls]
    hand = TALENT_VALUES.get(cls, {})
    out = {}
    specs = []
    for key, first, index, per, _use, *only in TALENTS[cls]:
        if only and only[0] != "forever":
            continue
        if isinstance(index, dict):
            index = index["forever"]
        elif isinstance(index, tuple):
            index = index[1]
        sid, idx = FOREVER_TALENT.get((cls, key), (first, index))
        specs.append((key, first, sid, idx, per))
    for key, sid, idx, _use in FOREVER_TALENTS_EXTRA.get(cls, []):
        specs.append((key, sid, sid, idx, None))
    known = {s[0] for s in specs}
    for sid in sorted(live):
        if in_rune_range(sid):
            key = talent_key(t["names"][sid])
            if key not in known:
                # Data-only keys (no model reads them yet): the first effect whose curve is not all 0
                # (Eclipse: effect 1, the cast-time cut), else effect 0; every effect is in `effs`.
                d, maxr = live[sid]
                idx = next((i for i in effect_indexes(t, sid, d) if (d, i) in t["tdep"]
                            and any(forever_values(t, cls, sid, i)[0])), 0)
                specs.append((key, sid, sid, idx, None))
                known.add(key)
    for key, first, sid, idx, per in specs:
        if sid not in live:
            # Not in the live tree: no Forever character has it (Piercing Ice, Force of Will, ...).
            out[key] = {"ranks": [first], "values": [0], "gone": True}
            continue
        _, maxr = live[sid]
        vals, curve, spell, verify, alt = forever_values(t, cls, sid, idx, per)
        entry = {"ranks": [sid], "max": maxr, "name": t["names"].get(sid, key)}
        if idx:
            entry["effIndex"] = idx
        if key in hand:
            # The hand table (Classic values) still decides in the engine; the curve rides along.
            entry["per"], entry["value"] = per or "max", spell
            entry["handWins"] = True
            if curve:
                entry["curve"] = curve
        else:
            entry["values"] = vals
        if verify:
            entry["verify"], entry["alt"] = verify, alt
            conf = CONFIRMED_TALENTS.get((cls, key))
            if conf:
                check_confirmed(cls, key, curve, conf)
                entry["confirmed"] = {"check": conf["check"], "build": conf["build"],
                                      "ranks": sorted(conf["ranks"]), "value": [conf["ranks"][r] for r in sorted(conf["ranks"])]}
        else:
            entry["noCurve"] = True                  # the spell row's own value: nothing to check against
        # A talent with values in several effects (Improved Slam: cast, GCD, cooldown;
        # Opportunity: Backstab / Ambush / Mutilate and Garrote's ticks): every effect's values.
        # By EffectIndex (effs[i + 1] = effect i), the curve rows on an index the spell has no
        # effect row for included (Dual Wield Specialization's effect 2); [] = no value there.
        d = live[sid][0]
        idxs = effect_indexes(t, sid, d)
        if sum(1 for i in idxs if (d, i) in t["tdep"]) >= 2:
            entry["effs"] = [forever_values(t, cls, sid, i)[0] if i in idxs else [] for i in range(max(idxs) + 1)]
        out[key] = entry
    return out


# Base mana by class and level, for a cost given as a share of base mana (costPct). Neither
# client's tables published on wago.tools hold base mana; the CMaNGOS Classic database does
# (player_classlevelstats.basemana, the 1.12 values) and is used for both clients [VERIFY on
# Forever: its base mana may differ]. Class IDs: ChrClasses.
CLASS_IDS = {"WARRIOR": 1, "PALADIN": 2, "HUNTER": 3, "ROGUE": 4, "PRIEST": 5, "SHAMAN": 7, "MAGE": 8, "WARLOCK": 9,
             "DRUID": 11}


def base_mana(sql):
    out = collections.defaultdict(dict)
    for r in table(sql, "player_classlevelstats"):
        out[int(r["class"])][int(r["level"])] = int(r["basemana"])
    return out


def class_talents(t, cls, product):
    """Era: the Talent table, one spell per rank. Forever: the live trait trees."""
    if product == "wowf":
        return forever_talents(t, cls)
    by_first = {}
    for r in t["talent"]:
        ranks = [int(r[f"SpellRank_{i}"]) for i in range(9) if f"SpellRank_{i}" in r and int(r[f"SpellRank_{i}"] or 0) > 0]
        if ranks:
            by_first[ranks[0]] = ranks
    out = {}
    for key, first, index, per, _use, *only in TALENTS[cls]:
        if only and only[0] != "era":
            continue                                    # a talent only one client has
        if isinstance(index, dict):
            index = index["era"]                        # the value sits in another effect per client
        ranks = by_first.get(first)
        if not ranks:
            raise SystemExit(f"talent {key} ({first}) missing in {product}")
        if isinstance(index, tuple):
            index = index[0]
        vals = []
        for sid in ranks:
            eff = effects(t, sid)
            vals.append(eff[index][2] if len(eff) > index else None)
        out[key] = {"ranks": ranks, "values": vals}
    return out


def buffs(t):
    out = {}
    wanted = set(BUFF_NAMES) | set(MODEL_BUFF_NAMES)
    for sid, name in t["names"].items():
        if name not in wanted:
            continue
        mods = {}
        effs = t["effects"].get(sid, [])
        # A buff with a party / raid area aura (35 / 65) gives the group only those effects; an
        # "apply aura" effect next to them (Era's Trueshot Aura +200) is the caster's own and never
        # reaches the rest of the group, so it is not taken off anyone's sheet.
        kinds = (35, 65) if any(num(e["Effect"]) in (35, 65) for e in effs) else (6, 35, 65)
        for e in effs:
            aura = num(e["EffectAura"])
            kind = AURA.get(aura)
            if not kind or num(e["Effect"]) not in kinds:   # apply aura, area aura (party / raid)
                continue
            lo, _ = effect_value(e)
            if kind == "stat":
                stat = STAT_INDEX.get(num(e["EffectMiscValue_0"]))
                if stat:
                    mods[stat] = mods.get(stat, 0) + lo
            elif kind == "statPct":
                mods["pct"] = lo
            else:
                mods[kind] = mods.get(kind, 0) + lo
        if mods:
            out[sid] = mods
        elif name in MODEL_BUFF_NAMES:
            out[sid] = {"model": 1}
    return out


def procs(t, product, refresh):
    """The hand table's procs with each client's spell effects. A weapon enchant's spell must be the
    one the client's SpellItemEnchantment row casts (Effect 1, combat spell): the generator stops
    otherwise, so a wrong hand-typed spell cannot slip in again."""
    tag = "wowf" if product == "wowf" else "era"
    ench = {int(r["ID"]): r for r in rows(product, "SpellItemEnchantment", refresh)}
    out = {}
    for p in PROCS:
        if p["key"].startswith("e"):
            r = ench.get(int(p["key"][1:]))
            casts = {int(r["EffectArg_%d" % i] or 0) for i in range(3) if r and r["Effect_%d" % i] == "1"}
            if not r or not casts or p["spell"] not in casts:
                raise SystemExit("%s: %s casts %s, not %s" % (tag, p["key"], sorted(casts), p["spell"]))
        e = {k: v for k, v in p.items() if k not in ("key", "client", "item")}
        e.setdefault("src", "wiki")
        e.update(p.get("client", {}).get(tag, {}))
        e["eff"] = effects(t, p["spell"])
        out[p["key"]] = e
    return out


def armor_table(sql):
    by = collections.defaultdict(list)
    for r in table(sql, "creature_template"):
        if r["MinLevel"] != r["MaxLevel"] or r["Rank"] != "0":
            continue
        a = int(r["Armor"])
        if a > 0:
            by[int(r["MinLevel"])].append(a)
    out, last = [], 0
    for level in range(1, 64):
        if by.get(level):
            last = int(statistics.median(by[level]))
        out.append(last)
    # Level 63 = raid bosses: the armor measured in the live game, not the database's level-63 creatures
    # (CMaNGOS gives 4691 for most of them, an emulator value). 3731 is the armor Classic raid bosses are
    # commonly given by the public Classic simulators and theorycraft; Blizzard forum log analysis from Swipe
    # damage puts it "somewhere around 3740" (https://us.forums.blizzard.com/en/wow/t/boss-armor-value-question/444825).
    # Sources disagree (CMaNGOS 4691 / 3795): 3731 is the best supported for the live game [VERIFY].
    out[63 - 1] = BOSS_ARMOR_63
    # Levels 60-62 (elites and bosses a level 60 fights above its own level): the database's medians
    # there are on the same emulator scale as its 4691 (3791 / 4091 / 4391: more armor than a raid boss).
    # No public live-game measurement for them: a straight line from level 59 (the last database
    # level kept) to the live boss value at 63, so armor never falls as the level rises [VERIFY].
    base = out[59 - 1]
    for level in (60, 61, 62):
        out[level - 1] = int(round(base + (BOSS_ARMOR_63 - base) * (level - 59) / 4))
    return out


# ===========================================================================
# Sets, weapon enchant procs and racials (SimSets.lua). Hand tables of the
# "count every modifier" pass, each line with its public source
# (docs/DATA.md, "Sets, enchant procs, racials").
#
# Set bonuses come from the clients' own tables: ItemSet (the pieces),
# ItemSetSpell (threshold -> bonus spell) and the bonus spell's SpellEffect
# rows; what each aura / spell modifier does is our reading of the client's
# aura and modifier numbers (SET_*_AURAS below, sourced). Every bonus ends up
# as one of:
#   stat  - stats the engine adds with Sim.AddStat (counted);
#   proc  - a melee-hit proc the engine runs (counted; entry "s<bonus spell>" in procs);
#   mod   - +x % damage to named abilities (counted on the abilities the models record);
#   nc    - "effect not counted" (shown, never 0);
# and bonuses with no effect on a fight against a dummy that never hits back
# (armor, resistances, healing, threat, speed, defense) are left out. A set
# whose bonuses are all of that last kind is left out too.
# ===========================================================================
# Aura numbers (SpellEffect.EffectAura) the engine counts as stats. Source:
# the client's aura enumeration as documented on wowdev.wiki (Spell.dbc /
# SpellEffect "EffectAura"), checked against each client's own bonus text
# (Spell.Description: "+$s1 Attack Power." on aura 99, ...).
# Classic Era's client numbers spell crit 552 where Forever keeps 1.12's 57 (Era Spell.Description
# on those spells: "Improves your chance to get a critical strike with spells by $s1%.").
SET_STAT_AURAS = {99: "ap", 124: "rap", 52: "crit", 54: "hit", 55: "shit", 57: "scrit", 552: "scrit", 85: "mp5"}
SET_STAT_INDEX = {0: "str", 1: "agi", 2: "sta", 3: "int", 4: "spi"}
# Weapon skill lines (SkillLine table) -> the skill names Sim uses (aura 30 / 98 bonuses).
SET_SKILL_LINES = {43: "Swords", 44: "Axes", 45: "Bows", 46: "Guns", 54: "Maces", 55: "Two-Handed Swords",
                   136: "Staves", 160: "Two-Handed Maces", 172: "Two-Handed Axes", 173: "Daggers", 176: "Thrown",
                   226: "Crossbows", 228: "Wands", 229: "Polearms", 473: "Fist Weapons"}
# Auras with no effect on a fight against a dummy that never fights back
# (same source): resistances / armor 22, 101, 142; healing 115, 135, 136;
# health and its regeneration 34, 88, 116, 133, 161; speed 31, 32, 58, 129;
# avoidance 47, 49, 51; threat 10; damage shield 15; absorb 69; damage taken
# 87; mechanic resistance / duration 117, 232; stealth detection 17;
# reputation 156. Skills that are no weapon (Defense 95 ...) are left out too.
SET_NONE_AURAS = {10, 15, 17, 22, 31, 32, 34, 47, 49, 51, 58, 69, 87, 88, 101, 115, 116, 117, 129, 133, 135, 136,
                  142, 156, 161, 232}
# Spell modifier operations (aura 107 flat / 108 percent, EffectMiscValue_0).
# Source: wowdev.wiki SpellModOp. 2 threat, 5 range, 6 radius, 9 pushback:
# no effect here. 0 (damage, percent) is counted on the abilities it names.
SET_NONE_OPS = {2, 5, 6, 9}
# Melee-hit proc flags (SpellAuraOptions.ProcTypeMask_0): 0x4 melee swing,
# 0x10 melee ability (wowdev.wiki ProcFlags). Other procs (spell casts,
# being hit) are "effect not counted": the engine rolls procs on weapon hits.
SET_MELEE_PROC = 0x4 | 0x10
# Hand overrides for a set proc whose client chance is a placeholder (100 / 101:
# the rate lives on the server): bonus spell -> {"ppm": x} or {"chance": x},
# each with a source. Empty: no public source we could check gives such a rate
# (Bloodfang's 8-piece proc: https://warcraft.wiki.gg/wiki/Bloodfang_Armor says
# "a chance" only), so those stay "effect not counted".
SET_PROC_RATES = {}

# Weapon enchant procs read from the weapon's permanent enchant (item link,
# game) and run by the engine. Rates: https://warcraft.wiki.gg/wiki/Procs_per_minute
# (Crusader 1, Fiery Weapon 6, Lifestealing 6, Icy Chill 1.6, Unholy 3 procs per minute).
# The effects come from the client (SpellItemEnchantment -> the proc spell's effects).
PROCS.extend([
    # Lifestealing: Life Steal (client 20004: health leech, Shadow), 6 PPM.
    {"key": "e1898", "label": "Lifestealing", "kind": "damage", "ppm": 6.0, "spell": 20004},
    # Icy Chill (Icy Weapon, 1.6 PPM): slows the target's movement and attack speed (client 20005):
    # no damage, and the dummy never attacks: nothing to count.
    {"key": "e1894", "label": "Icy Chill", "kind": "none", "ppm": 1.6, "spell": 20005},
    # Unholy Weapon (3 PPM): Unholy Curse lowers the target's damage done (client 20006): nothing to count here.
    {"key": "e1899", "label": "Unholy Weapon", "kind": "none", "ppm": 3.0, "spell": 20006},
    # Demonslaying: Smite Demon hits demons only (client 13907; https://warcraft.wiki.gg/wiki/Enchant_Weapon_-_Demonslaying):
    # the dummy has no creature type: "effect not counted".
    {"key": "e912", "label": "Demonslaying", "kind": "nc", "spell": 13907},
])

# Racials the simulator counts. Whether you have one is read from the game
# (IsPlayerSpell on these IDs; UnitRace when the spellbook cannot answer);
# the values from each client's tables (their own text, Spell.Description, names
# each value: "$26635m1%", "$s1%"). What they do, as public sources describe it:
# Berserking, Classic: 10 % attack and casting speed at full health, up to 30 % when
# hurt, 10 s, 3 min (https://www.icy-veins.com/wow-classic/race-guide-to-trolls);
# Forever: a flat 10 % (https://www.icy-veins.com/wow-forever/troll-race-guide).
# Blood Fury, Classic: +25 % base melee attack power for 15 s, 2 min
# (https://warcraft.wiki.gg/wiki/Blood_Fury, https://wowpedia.fandom.com/wiki/Blood_Fury);
# Forever: attack power and spell power (its client text). Command: +5 % pet damage;
# Expansive Mind: Classic +5 % Intellect, Forever +5 % maximum mana; The Human Spirit:
# Classic +5 % Spirit, Forever +10 % (the clients' text).
# `cast`: the spells you press (Era has one Berserking per power type), `aura`:
# the spell holding the effect, `one`: every speed takes the first value (the
# client text names one), `pct`: (spell, effect index) of the value the
# client text names when the aura's own value is a placeholder.
RACIALS = {
    "berserking": {"race": "Troll", "cast": [20554, 26296, 26297], "aura": {"era": 26635, "wowf": 20554},
                   "one": {"era": True}},
    "bloodFury": {"race": "Orc", "cast": [20572], "aura": {"era": 23234, "wowf": 20572}, "pct": {"era": [20572, 0]}},
    "command": {"race": "Orc", "spell": [20575, 20576]},
    "expansiveMind": {"race": "Gnome", "spell": [20591]},
    "humanSpirit": {"race": "Human", "spell": [20598]},
}


def school_index(mask):
    """SpellMisc.SchoolMask -> Sim's school index (1 physical, 2 holy .. 7 arcane)."""
    mask = int(mask or 1)
    for i, bit in enumerate((1, 2, 4, 8, 16, 32, 64)):
        if mask & bit:
            return i + 1
    return 1


def aura_stat(e):
    """{key: value} for a stat aura (one SpellEffect row), or None. Keys are Sim's:
    str agi int spi ap rap crit hit shit scrit mp5 sp, sp<school 2-7>, skill:<weapon skill>."""
    aura, lo = num(e["EffectAura"]), effect_value(e)[0]
    misc = num(e["EffectMiscValue_0"])
    if aura == 29:
        stats = list(SET_STAT_INDEX.values()) if misc == -1 else [SET_STAT_INDEX.get(misc)]
        # Stamina changes nothing in a fight against a dummy that never hits back.
        return {s: lo for s in stats if s and s != "sta"} or None
    if aura == 290:                     # Forever: crit chance with all spells and attacks
        return {"crit": lo, "scrit": lo}
    if aura in SET_STAT_AURAS:
        if aura == 85 and misc != 0:
            return None
        return {SET_STAT_AURAS[aura]: lo}
    if aura == 13 and misc & 126:
        if misc & 126 == 126:
            return {"sp": lo}
        # One key per school the mask names (a Fire and Frost item counts for both).
        return {"sp%d" % school_index(bit): lo for bit in (2, 4, 8, 16, 32, 64) if misc & bit}
    if aura in (30, 98) and misc in SET_SKILL_LINES:
        return {"skill:" + SET_SKILL_LINES[misc]: lo}
    return None


def sets_post(t, product, data, refresh):
    """Adds `sets`, `setItems`, set procs ("s<spell>") and `racials` to one client's data,
    and the enchant procs' school (`sch`)."""
    opts = {int(r["SpellID"]): r for r in rows(product, "SpellAuraOptions", refresh)
            if int(r.get("DifficultyID") or 0) == 0}
    ppm = {int(r["ID"]): num(r["BaseProcRate"]) for r in rows(product, "SpellProcsPerMinute", refresh)}
    cls_opts = {int(r["SpellID"]): r for r in rows(product, "SpellClassOptions", refresh)}
    tag = "wowf" if product == "wowf" else "era"

    def misc_school(sid):
        return school_index(t["misc"].get(sid, {}).get("SchoolMask"))

    def duration(sid):
        m = t["misc"].get(sid, {})
        return t["duration"].get(int(m.get("DurationIndex") or 0), 0)

    for p in data["procs"].values():
        p["sch"] = misc_school(p["spell"])

    def class_mask(sid):
        r = cls_opts.get(sid)
        if not r:
            return None
        return int(r["SpellClassSet"]), [int(r["SpellClassMask_%d" % i]) for i in range(4)]

    def mod_keys(sid, e):
        """{class: [model ability keys]} a class-mask modifier names."""
        own = class_mask(sid)
        if not own:
            return {}
        masks = [int(e.get("EffectSpellClassMask_%d" % i) or 0) for i in range(4)]
        out = {}
        for cls, spells in data["spells"].items():
            for key, entries in spells.items():
                for entry in entries:
                    m = class_mask(entry["id"])
                    if m and m[0] == own[0] and any(a & b for a, b in zip(m[1], masks)):
                        out.setdefault(cls, []).append(key)
                        break
        return out

    procs = data["procs"]

    def bonus(sid):
        """One bonus spell -> list of parts ({"k": ...}); [] = no effect on a fight here."""
        parts, stats = [], {}
        for e in sorted(t["effects"].get(sid, []), key=lambda e: int(e["EffectIndex"])):
            eff, aura, misc = num(e["Effect"]), num(e["EffectAura"]), num(e["EffectMiscValue_0"])
            if eff != 6:
                parts.append({"k": "nc", "why": "scripted"})
                continue
            st = aura_stat(e)
            if st:
                for k, v in st.items():
                    stats[k] = stats.get(k, 0) + v
            elif aura in SET_NONE_AURAS or (aura in (30, 98) and misc not in SET_SKILL_LINES) or (aura == 29 and misc == 2):
                continue
            elif aura in (107, 108):
                if misc in SET_NONE_OPS:
                    continue
                if misc == 0 and aura == 108:
                    parts.append({"k": "mod", "pct": effect_value(e)[0], "keys": mod_keys(sid, e)})
                else:
                    parts.append({"k": "nc", "why": "ability"})
            elif aura == 42:
                trig = num(e["EffectTriggerSpell"])
                o = opts.get(sid, {})
                chance, mask = num(o.get("ProcChance")), num(o.get("ProcTypeMask_0"))
                rate = SET_PROC_RATES.get(sid, {})
                pm = ppm.get(num(o.get("SpellProcsPerMinuteID")))
                kind = None
                teff = t["effects"].get(trig, [])
                if any(num(x["Effect"]) in (2, 9) for x in teff):
                    kind = "damage"
                elif any(num(x["Effect"]) == 19 for x in teff):
                    kind = "extra"
                elif teff and all(num(x["Effect"]) == 6 and (aura_stat(x) or num(x["EffectAura"]) in (138, 319))
                                  for x in teff):
                    kind = "stat"
                ok_rate = rate or pm or (0 < chance < 100)
                if kind and (mask & SET_MELEE_PROC) and ok_rate:
                    p = {"label": t["names"].get(sid, "set proc"), "kind": kind, "spell": trig, "sch": misc_school(trig),
                         "eff": effects(t, trig), "dur": (duration(trig) / 1000) or 15}
                    if rate.get("ppm") or (pm and not rate):
                        p["ppm"] = rate.get("ppm") or pm
                    else:
                        p["chance"] = rate.get("chance") or chance
                    procs["s%d" % sid] = p
                    parts.append({"k": "proc"})
                else:
                    parts.append({"k": "nc", "why": "proc"})
            else:
                parts.append({"k": "nc", "why": "aura %d" % aura})
        if stats:
            parts.insert(0, {"k": "stat", "st": stats})
        return parts

    # Packed per set (decoded by SimSets.lua when a set is worn or swapped):
    #   b = "t:spell:kind[:payload];..."  kind stat (payload "ap=40,rap=40"), proc (the engine's
    #       procs["s<spell>"]), mod (payload "pct@CLASS=key+key/CLASS=key"), nc (payload: why).
    def pack(part):
        out = [str(part["t"]), str(part["s"]), part["k"]]
        if part["k"] == "stat":
            out.append(",".join("%s=%s" % kv for kv in sorted(part["st"].items())))
        elif part["k"] == "mod":
            out.append("%s@%s" % (part["pct"], "/".join("%s=%s" % (c, "+".join(k)) for c, k in sorted(part["keys"].items()))))
        elif part["k"] == "nc":
            out.append(part["why"])
        return ":".join(out)

    sets, items = {}, {}
    bonuses = collections.defaultdict(list)
    for r in rows(product, "ItemSetSpell", refresh):
        bonuses[int(r["ItemSetID"])].append((int(r["Threshold"]), int(r["SpellID"])))
    for r in rows(product, "ItemSet", refresh):
        sid = int(r["ID"])
        pieces = [int(r["ItemID_%d" % i]) for i in range(17) if int(r["ItemID_%d" % i] or 0) > 0]
        out = []
        for threshold, spell in sorted(bonuses.get(sid, [])):
            for part in bonus(spell):
                part["t"], part["s"] = threshold, spell
                out.append(pack(part))
        if out and pieces:
            sets[sid] = {"n": r["Name_lang"], "b": ";".join(out)}
            for it in pieces:
                items[it] = sid
    data["sets"] = sets
    # The pieces, one string ",item:set,...," (SimSets finds one item with a pattern, no table
    # built): the fallback while the game has not loaded an item (GetItemInfo's set ID wins).
    data["setItems"] = "," + ",".join("%d:%d" % (i, items[i]) for i in sorted(items)) + ","

    racials = {}
    names = {138: "melee", 319: "melee", 140: "ranged", 65: "castPct", 99: "ap", 166: "apPct", 167: "rapPct", 317: "spPct"}
    for key, r in RACIALS.items():
        e = {"race": r["race"]}
        if "cast" in r:
            casts = []
            for sid in r["cast"]:
                if not t["effects"].get(sid):
                    continue
                c = t["cd"].get(sid, {})
                cost, pct, ptype = 0, 0, None
                for p in t["power"].get(sid, []):
                    ptype, cost, pct = num(p["PowerType"]), num(p["ManaCost"]), num(p.get("PowerCostPct"))
                    break
                casts.append({"id": sid, "cd": max(num(c.get("RecoveryTime")), num(c.get("CategoryRecoveryTime"))),
                              "gcd": num(c.get("StartRecoveryTime")), "power": ptype, "cost": cost, "costPct": pct})
            aura = r["aura"][tag]
            if not casts or not t["effects"].get(aura):
                continue
            e["cast"], e["dur"] = casts, duration(aura) or duration(casts[0]["id"])
            for x in t["effects"][aura]:
                name, lo = names.get(num(x["EffectAura"])), effect_value(x)[0]
                if name and lo > 0:
                    e[name] = lo
            if r.get("one", {}).get(tag) and "melee" in e:
                # The client text names one value for every speed ("$26635m1%"): the
                # other effects' base points are placeholders of the health script.
                for k in ("ranged", "castPct"):
                    if k in e:
                        e[k] = e["melee"]
            ref = r.get("pct", {}).get(tag)
            if ref:
                x = sorted(t["effects"][ref[0]], key=lambda x: int(x["EffectIndex"]))[ref[1]]
                e.pop("ap", None)
                e["apBasePct"] = effect_value(x)[0]
        else:
            ids = [sid for sid in r["spell"] if t["effects"].get(sid)]
            if not ids:
                continue
            e["ids"] = ids
            for x in t["effects"][ids[0]]:
                a, lo, misc = num(x["EffectAura"]), effect_value(x)[0], num(x["EffectMiscValue_0"])
                if a in (107, 108) and lo > 0 and "pct" not in e:
                    e["pct"] = lo
                elif a == 137 and SET_STAT_INDEX.get(misc):
                    e[SET_STAT_INDEX[misc]] = lo
                elif a == 178:
                    e["mana"] = lo
        racials[key] = e
    data["racials"] = racials


# ===========================================================================
# Item effects (Sim.lua: Sim.ItemStats, Sim.ItemEffects). An item's "Equip:"
# and "Chance on hit:" spells, read from each client's own spell tables as what
# the simulator counts. The generated item rows (LootData.lua, from CMaNGOS
# item_template spellid_N / spelltrigger_N) keep them as spell ids, and the
# game's GetItemStats may leave them out [VERIFY per client: /dump
# GetItemStats("item:19384")], so without this an item's "+1 % hit" counted 0.
# Per client:
#   fx[spell] = "part;part": s:key=v,key=v (stats, Sim's keys), n (nothing to
#       count against a dummy that never hits back: defense, dodge, healing on
#       Era, resistances, speed ...), p (a proc the engine runs: procs["i<item>"]
#       of each item that has a rate for it), x:<why> (not counted: the gain
#       says "effect not counted", never 0).
#   itemFx[item] = "e<spell> p<spell>": the client's own list where it differs
#       from the generated row (Era: ItemEffect.ParentItemID; Forever:
#       ItemXItemEffect). "" = the client lists no such effect; a trailing "x":
#       Forever stats the row cannot hold (FOREVER_ROW_STATS), not counted.
#   procs["i<item>"]: item procs (an equip aura 42, "chance on melee hit", or a
#       chance-on-hit spell) with their rate: the client's (SpellAuraOptions
#       ProcChance / SpellProcsPerMinute; ProcCategoryRecovery the internal
#       cooldown) for an equip proc; CMaNGOS item_template spellppmRate_N for a
#       chance-on-hit spell (the clients store 101, a placeholder: that rate is
#       the server's), the same rate on Forever [VERIFY]. No rate: x:rate.
# Hand-table procs (PROCS) win over these.
# ===========================================================================
ITEM_EQUIP_TYPES = set(range(1, 29)) - {18, 24, 27}   # InventoryType: gear (no bags, ammo, quivers)
ITEM_TRIGGER = {"1": "e", "2": "p"}
CLIENT_TRIGGER = {"0": "u", "1": "e", "2": "p"}
LOOT_DATA = ADDON / "LootData.lua"
# Auras with nothing to count against a dummy, beyond SET_NONE_AURAS (same source):
# periodic heal 8, invisibility detection 19, mechanic immunity 77, water breathing 82,
# mount speed 130, faction reaction 139, safe fall 144, stealth level 154, block value
# (Forever 274, Era 564); on the target of a chance-on-hit spell also: confuse 5,
# fear 7, stun 12, pacify 25, root 26, silence 27, slow 33, disarm 67, attack speed 120.
ITEM_NONE_AURAS = SET_NONE_AURAS | {8, 19, 77, 82, 130, 139, 144, 154, 274, 564}
HIT_NONE_AURAS = ITEM_NONE_AURAS | {5, 7, 12, 25, 26, 27, 33, 67, 120}
# Effects of a chance-on-hit spell with nothing to count: threat 63, interrupt 68, knock back 98.
HIT_NONE_EFFECTS = {63, 68, 98}
# Auras the engine's "stat" proc changes during a fight (Sim.lua BuildProcs): Strength /
# Agility (29), crit (52), attack power (99), melee haste (138; Forever 319).
PROC_STAT_AURAS = {29, 52, 99, 138, 319}


def loot_item_ids():
    """Gear item ids of the generated item rows (LootData.lua: id, name, quality, level, InventoryType, ...)."""
    text = LOOT_DATA.read_text(encoding="utf-8")
    body = text.split("D.item = {", 1)[1].split("\n}", 1)[0]
    out = set()
    for m in re.finditer(r"^(\d+)\t[^\t\n]*\t[^\t\n]*\t[^\t\n]*\t(\d*)\t", body, re.M):
        if int(m.group(2) or 0) in ITEM_EQUIP_TYPES:
            out.add(int(m.group(1)))
    return out


def cmangos_item_spells(sql, ids):
    """{item: [(trigger "e" | "p", spell, ppm)]} from CMaNGOS item_template, for `ids`."""
    out = {}
    for r in table(sql, "item_template"):
        iid = int(r["entry"])
        if iid not in ids:
            continue
        lst = []
        for k in range(1, 6):
            sid, trig = int(r["spellid_%d" % k] or 0), str(r["spelltrigger_%d" % k])
            if sid > 0 and trig in CLIENT_TRIGGER:
                lst.append((CLIENT_TRIGGER[trig], sid, num(r["spellppmRate_%d" % k])))
        out[iid] = lst
    return out


# Forever turned many Equip spells into item stats of its own (ItemSparse StatModifier_bonusStat:
# 31 hit, 32 crit, 38 attack power, 43 mp5, 45 spell power ...), their values from an item level
# budget the tables do not state. Base stats the generated row has (3 Agility, 4 Strength, 5
# Intellect, 6 Spirit, 7 Stamina) and ones with nothing to count against a dummy (1 health,
# 12-15 defense / dodge / parry / block rating, 50 bonus armor) aside, such an item's stats are
# not known until the client has loaded it: "x" in its itemFx ("effect not counted").
FOREVER_ROW_STATS = {1, 3, 4, 5, 6, 7, 12, 13, 14, 15, 50}
# ItemSparse stat kinds -> Sim's keys, for what a loaded item's GetItemStats must hold before its read is
# complete (x:keys in itemFx). Kinds with no key here are not checked.
SPARSE_KEYS = {3: "agi", 4: "str", 5: "int", 6: "spi", 7: "sta", 31: "hit", 32: "crit", 38: "ap", 39: "rap",
               42: "sp", 43: "mp5", 45: "sp"}


def client_item_spells(product, refresh):
    """{item: {"e123", "p456"}} from the client tables, the items the client lists at all, the items
    with stats of a kind the generated row cannot hold, and the items the client's ItemSparse holds."""
    effects = rows(product, "ItemEffect", refresh)
    out = collections.defaultdict(set)
    known, converted, sparse = set(), {}, set()
    if product == "wowf":
        eff = {int(r["ID"]): r for r in effects}
        for r in rows(product, "ItemXItemEffect", refresh):
            iid, e = int(r["ItemID"]), eff.get(int(r["ItemEffectID"]))
            known.add(iid)
            if not e:
                out[iid].add("w")
            elif e["TriggerType"] in CLIENT_TRIGGER and int(e["SpellID"] or 0) > 0:
                out[iid].add(CLIENT_TRIGGER[e["TriggerType"]] + e["SpellID"])
    else:
        for r in effects:
            iid = int(r["ParentItemID"] or 0)
            known.add(iid)
            if r["TriggerType"] in CLIENT_TRIGGER and int(r["SpellID"] or 0) > 0:
                out[iid].add(CLIENT_TRIGGER[r["TriggerType"]] + r["SpellID"])
    for r in rows(product, "ItemSparse", refresh):
        sparse.add(int(r["ID"]))
        # In the client's item table: known to it. With no effect rows its effects are what ItemSparse
        # says (none, or stats of its own), never the generated (Classic) row's.
        known.add(int(r["ID"]))
        kinds = {int(r.get("StatModifier_bonusStat_%d" % i) or -1) for i in range(10)} - {-1, 0}
        if kinds - FOREVER_ROW_STATS:
            converted[int(r["ID"])] = sorted({SPARSE_KEYS[k] for k in kinds if k in SPARSE_KEYS})
    return out, known, converted, sparse


def items_post(t, product, data, refresh, cm):
    """Adds `fx`, `itemFx` and the item procs to one client's data (see the block comment)."""
    tag = "wowf" if product == "wowf" else "era"
    opts = {int(r["SpellID"]): r for r in rows(product, "SpellAuraOptions", refresh)
            if int(r.get("DifficultyID") or 0) == 0}
    ppm_ids = {int(r["ID"]): num(r["BaseProcRate"]) for r in rows(product, "SpellProcsPerMinute", refresh)}
    procs = data["procs"]
    desc = {int(r["ID"]): r["Description_lang"] for r in rows(product, "Spell", refresh)}

    def duration(sid):
        m = t["misc"].get(sid, {})
        return t["duration"].get(int(m.get("DurationIndex") or 0), 0)

    def hit_spell(sid):
        """What a spell a proc casts does: (kind or None, [why not counted]); kind damage, extra or stat."""
        kinds, nc = set(), []
        for e in sorted(t["effects"].get(sid, []), key=lambda e: int(e["EffectIndex"])):
            eff, aura = num(e["Effect"]), num(e["EffectAura"])
            if eff in (2, 9):
                kinds.add("damage")
            elif eff == 19:
                kinds.add("extra")
            elif eff in (6, 35):
                st = aura_stat(e)
                self_cast = num(e["ImplicitTarget_0"]) == 1
                if self_cast and (aura in (138, 319) or (aura in PROC_STAT_AURAS and st
                                                         and set(st) <= {"str", "agi", "crit", "ap"})):
                    kinds.add("stat")
                elif aura in HIT_NONE_AURAS:
                    continue
                elif aura == 3:
                    nc.append("dot")
                else:
                    nc.append("aura %d" % aura)
            elif eff in HIT_NONE_EFFECTS:
                continue
            else:
                nc.append("effect %d" % eff)
        if len(kinds) > 1:
            return None, ["mixed"]
        if kinds == {"damage"} and school_index(t["misc"].get(sid, {}).get("SchoolMask")) == 1:
            # Physical damage: the engine's damage proc is a spell hit in a magic school.
            return None, ["physical"]
        return (kinds.pop() if kinds else None), nc

    def hit_rate(sid):
        """A chance-on-hit spell's rate from the client: its ProcChance under 100 or its procs per
        minute; None when the client has no row or holds a placeholder (100 / 101)."""
        o = opts.get(sid)
        if not o:
            return None
        chance, pm = num(o.get("ProcChance")), ppm_ids.get(num(o.get("SpellProcsPerMinuteID")))
        if pm:
            return {"ppm": pm, "src": "client"}
        if 0 < chance < 100:
            return {"chance": chance, "src": "client"}
        return None

    def equip_rate(sid):
        """{"chance": x} or {"ppm": x} (+ "icd" s) of an equip proc aura on a melee hit, from the client; or None."""
        o = opts.get(sid, {})
        if not (num(o.get("ProcTypeMask_0")) & SET_MELEE_PROC):
            return None
        chance, pm = num(o.get("ProcChance")), ppm_ids.get(num(o.get("SpellProcsPerMinuteID")))
        rate = {"ppm": pm} if pm else ({"chance": chance} if 0 < chance < 100 else None)
        if rate:
            rate["src"] = "client"
        if rate and num(o.get("ProcCategoryRecovery")) > 0:
            rate["icd"] = num(o.get("ProcCategoryRecovery")) / 1000
        return rate

    def feral(sid):
        """True when the spell's client text limits it to the druid's feral forms ("+$s1 Attack Power
        in Cat, Bear, and Dire Bear forms only."): the cached tables have no SpellShapeshift, the text
        names the forms. None when it names another form (not counted), False when none."""
        text = (desc.get(sid) or "").lower()
        if "form" not in text:
            return False
        return True if ("cat" in text or "bear" in text) else None

    def decode(trig, sid):
        """(fx code, proc template or None) of one item spell on this client."""
        if sid not in t["effects"]:
            return "x:missing", None
        if trig == "p":
            kind, nc = hit_spell(sid)
            parts = (["p"] if kind else []) + ["x:" + w for w in nc]
            return ";".join(parts) or "n", ({"kind": kind, "spell": sid, "rate": None} if kind else None)
        stats, parts, proc = {}, [], None
        heal_only = not any(num(x["EffectAura"]) == 13 for x in t["effects"][sid])
        for e in sorted(t["effects"][sid], key=lambda e: int(e["EffectIndex"])):
            eff, aura, misc = num(e["Effect"]), num(e["EffectAura"]), num(e["EffectMiscValue_0"])
            if eff not in (6, 35):
                parts.append("x:effect %d" % eff)
                continue
            st = aura_stat(e)
            if st and aura in (99, 124):
                form = feral(sid)
                if form is None:
                    parts.append("x:form")
                    continue
                if form:
                    # Feral attack power: counted for a druid only (in those forms), 0 by rule for anyone else.
                    parts.append("f:" + ",".join("%s=%s" % kv for kv in sorted(st.items())))
                    continue
            if aura == 135 and product == "wowf" and heal_only:
                # Forever: bonus healing gear also gives 1/3 as much spell damage (Blizzard's Forever
                # panel recap, https://news.blizzard.com/en-us/article/24303313) [VERIFY the rounding].
                st = {"sp": round(effect_value(e)[0] / 3, 2)}
                parts.append("m:rule")
            if st:
                for k, v in st.items():
                    stats[k] = stats.get(k, 0) + v
            elif aura in ITEM_NONE_AURAS or aura == 135 or (aura in (30, 98) and misc not in SET_SKILL_LINES) \
                    or (aura == 29 and misc == 2):
                continue
            elif aura in (107, 108) and misc in SET_NONE_OPS:
                continue
            elif aura == 42:
                kind, nc = hit_spell(num(e["EffectTriggerSpell"]))
                rate = equip_rate(sid)
                if kind and rate:
                    proc = {"kind": kind, "spell": num(e["EffectTriggerSpell"]), "rate": rate}
                    parts.append("p")
                    parts.extend("x:" + w for w in nc)
                else:
                    parts.append("x:proc")
            elif aura in (107, 108):
                parts.append("x:ability")
            else:
                parts.append("x:aura %d" % aura)
        if stats:
            parts.insert(0, "s:" + ",".join("%s=%s" % kv for kv in sorted(stats.items())))
        return ";".join(parts) or "n", proc

    fx, tpls = {}, {}
    hand = {p["item"]: p for p in PROCS if p.get("item")}
    client, known, converted, sparse = client_item_spells(product, refresh)
    item_fx = {}
    unmarked = {"noSparse": 0, "dropped": 0}
    for iid in sorted(cm):
        row = {"%s%d" % (trig, sid) for trig, sid, _ in cm[iid]}
        spells = row
        if iid in known and client.get(iid, set()) != row:
            spells = client.get(iid, set())
            item_fx[iid] = " ".join(sorted(spells))
        # Flags after the spells (Sim.ItemFx): x = stats of Forever's own (ItemSparse kinds the row cannot
        # hold); w = the client list points at no effect row; y = the client list drops a stat spell of
        # the row; z = the item is not in the client's ItemSparse export: the row's (Classic) stats are
        # used, marked "its Forever value is not known".
        flags = set()
        if iid in converted:
            flags.add("x:" + ".".join(converted[iid]) if converted[iid] else "x")
        if "w" in spells:
            flags.add("w")
        spells = {x for x in spells if x != "w"}
        def stat_spell(s0):
            trig0, sid0 = s0[0], int(s0[1:])
            if trig0 == "u":
                return False
            if sid0 not in fx:
                fx[sid0], tpls[sid0] = decode(trig0, sid0)
            return fx[sid0].startswith("s:") or ";s:" in fx[sid0] or "f:" in fx[sid0]
        if product == "wowf" and iid not in sparse and any(stat_spell(s0) for s0 in sorted(row)):
            # Not in Forever's ItemSparse export: whether its Equip stats became item stats of its own
            # is unknown. Only an item whose row has Equip stats is marked (a proc or nothing: no mark).
            flags.add("z")
            unmarked["noSparse"] += 1
        # A client with no effect row for an item it holds says it has none (or stats of its own, x):
        # only a client list that keeps some effects and drops a stat spell is unknown (y).
        for s0 in (sorted(row - spells) if spells else []):
            # A row spell the client list drops: if it held stats, they went somewhere the tables
            # do not say (item stats, a reworked spell): not counted.
            trig0, sid0 = s0[0], int(s0[1:])
            if trig0 == "u":
                continue
            if sid0 not in fx:
                fx[sid0], tpls[sid0] = decode(trig0, sid0)
            if fx[sid0].startswith("s:") or ";s:" in fx[sid0] or "f:" in fx[sid0]:
                flags.add("y")
                unmarked["dropped"] += 1
                break
        if flags:
            item_fx[iid] = " ".join(sorted(spells) + sorted(flags))
        ppm_of = {sid: pm for trig, sid, pm in cm[iid] if trig == "p"}
        for s in sorted(spells):
            trig, sid = s[0], int(s[1:])
            if trig == "u":
                continue                      # a Use effect: not counted (Sim.ItemFx), nothing to decode
            if sid not in fx:
                fx[sid], tpls[sid] = decode(trig, sid)
            if iid in hand:
                # Modelled by hand (PROCS): its proc spell counts as that proc.
                if trig == "p" or any(num(e["EffectAura"]) == 42 for e in t["effects"].get(sid, [])):
                    fx[sid] = "p"
                continue
            tpl, key = tpls.get(sid), "i%d" % iid
            if not tpl or key in procs:
                continue
            rate = tpl["rate"]
            if rate is None and trig == "p":
                rate = hit_rate(sid)
            if rate is None and ppm_of.get(sid):
                rate = {"ppm": ppm_of[sid], "src": "cmangos"}
            if rate and tpl["kind"] == "stat" and not duration(tpl["spell"]):
                rate = None                   # no duration in the client: not counted (x:rate at run time)
            if rate:
                p = {"label": t["names"].get(tpl["spell"], "item proc"), "kind": tpl["kind"], "spell": tpl["spell"],
                     "sch": school_index(t["misc"].get(tpl["spell"], {}).get("SchoolMask")),
                     "eff": effects(t, tpl["spell"]), "dur": (duration(tpl["spell"]) / 1000) or 15}
                p.update(rate)
                procs[key] = p
    data["fx"] = fx
    data["itemFx"] = item_fx
    print("  %s: %d gear items with Equip stats not in ItemSparse (Classic values, marked), %d dropping a stat spell: not counted"
          % (tag, unmarked["noSparse"], unmarked["dropped"]))
    for key, pr in sorted(procs.items()):
        print("  proc %s %-28s %-7s %s %s" % (tag, key, pr.get("src", "-"),
                                            "ppm %s" % pr["ppm"] if pr.get("ppm") else "chance %s" % pr.get("chance"),
                                            pr.get("label")))
    return {"client": tag, "spells": len(fx), "overrides": len(item_fx), "converted": len(set(converted) & set(cm)),
            "itemProcs": sum(1 for k in procs if k.startswith("i")),
            "notCounted": sum(1 for v in fx.values() if "x:" in v)}


# ===========================================================================
# --- buff switches --- (SimBuffs.lua): what a simulation may switch on.
# Consumables, world buffs, party buffs and target debuffs. Each switch names
# the spell the game puts on you (or on the target); its numbers are read from
# the client's own spell tables per client (SpellEffect, SpellMisc duration,
# SpellAuraOptions stacks, SpellItemEnchantment for weapon oils / stones /
# Windfury Totem, ItemEffect for an item's cooldown). Forever keeps its own
# copies of some world buffs under new IDs (1304xxx, 1311xxx): those are used
# there. The hand columns (category, exclusive group, elixir slot, weapon hand
# and kind, faction, how a short buff is used) each name their source in
# docs/DATA.md ("Buff switches"). `forever = None`: the client has no such spell.
#   cat: consumable / world / party / debuff
#   group: one switch of a group at a time (one flask, one Well Fed, one temporary
#     enchant per hand, one Darkmoon fortune, one major armor debuff, one rune).
#   slot: the elixir slot (battle / guardian) for the slot rule; eraGroup: the
#     effect group for Classic Era's own rule (elixirs of the same effect do not
#     stack, others do). Which rule a client uses: SWITCH_RULES.
#   use: "potion" / "rune" (the item's shared cooldown, used in the fight when
#     it pays: rage at the pull, mana when the missing mana covers the most it
#     restores), "cd" (used at the pull and again on its cooldown).
#   hand / weapon: a temporary weapon enchant (sharp / blunt / any weapon).
#   faction: who can give it in Classic (Alliance paladins, Horde shamans).
#   item: the item whose ItemEffect cooldown applies (use switches).
#   pts: for an effect "per combo point" (Expose Armor), the combo points used.
# ===========================================================================
SWITCH_LIST = [
    # Flasks (one at a time: the client text "You can only have the effect of one flask at a time").
    {"key": "flaskSupremePower", "cat": "consumable", "group": "flask", "spell": 17628, "label": "Flask of Supreme Power"},
    {"key": "flaskDistilledWisdom", "cat": "consumable", "group": "flask", "spell": 17627, "label": "Flask of Distilled Wisdom"},
    {"key": "flaskTitans", "cat": "consumable", "group": "flask", "spell": 17626, "label": "Flask of the Titans"},
    # Elixirs: battle / guardian slots (warcraft.wiki.gg/wiki/Elixir) and Era effect groups.
    {"key": "elixirMongoose", "cat": "consumable", "slot": "battle", "eraGroup": "agility", "spell": 17538, "label": "Elixir of the Mongoose"},
    {"key": "elixirGreaterAgility", "cat": "consumable", "slot": "battle", "eraGroup": "agility", "spell": 11334, "label": "Elixir of Greater Agility"},
    {"key": "elixirGiants", "cat": "consumable", "slot": "battle", "eraGroup": "strength", "spell": 11405, "label": "Elixir of Giants"},
    {"key": "elixirGreaterArcane", "cat": "consumable", "slot": "battle", "eraGroup": "arcane", "spell": 17539, "label": "Greater Arcane Elixir"},
    {"key": "elixirArcane", "cat": "consumable", "slot": "battle", "eraGroup": "arcane", "spell": 11390, "label": "Arcane Elixir"},
    {"key": "elixirFirepower", "cat": "consumable", "slot": "battle", "eraGroup": "fire", "spell": 26276, "label": "Elixir of Greater Firepower"},
    {"key": "elixirShadowPower", "cat": "consumable", "slot": "battle", "eraGroup": "shadow", "spell": 11474, "label": "Elixir of Shadow Power"},
    {"key": "elixirFrostPower", "cat": "consumable", "slot": "battle", "eraGroup": "frost", "spell": 21920, "label": "Elixir of Frost Power"},
    {"key": "elixirGreaterIntellect", "cat": "consumable", "slot": "guardian", "eraGroup": "intellect", "spell": 11396, "label": "Elixir of Greater Intellect"},
    {"key": "elixirMageblood", "cat": "consumable", "slot": "guardian", "eraGroup": "mageblood", "spell": 24363, "label": "Mageblood Elixir"},
    # Food: one "Well Fed" buff at a time.
    {"key": "foodDumplings", "cat": "consumable", "group": "food", "spell": 24799, "label": "Smoked Desert Dumplings"},
    {"key": "foodSquid", "cat": "consumable", "group": "food", "spell": 18192, "label": "Grilled Squid"},
    {"key": "foodSunfruit", "cat": "consumable", "group": "food", "spell": 18125, "label": "Blessed Sunfruit"},
    {"key": "foodRunnTum", "cat": "consumable", "group": "food", "spell": 22730, "label": "Runn Tum Tuber Surprise"},
    {"key": "foodNightfin", "cat": "consumable", "group": "food", "spell": 18194, "label": "Nightfin Soup"},
    {"key": "foodSunfruitJuice", "cat": "consumable", "group": "food", "spell": 18141, "label": "Blessed Sunfruit Juice"},
    # Temporary weapon enchants: one per hand (oil, stone, poison or imbue).
    {"key": "stoneElementalMH", "cat": "consumable", "group": "temp:mh", "hand": "mh", "weapon": "any", "spell": 22756, "label": "Elemental Sharpening Stone (main hand)"},
    {"key": "stoneElementalOH", "cat": "consumable", "group": "temp:oh", "hand": "oh", "weapon": "any", "spell": 22756, "label": "Elemental Sharpening Stone (off hand)"},
    {"key": "stoneDenseMH", "cat": "consumable", "group": "temp:mh", "hand": "mh", "weapon": "sharp", "spell": 16138, "label": "Dense Sharpening Stone (main hand)"},
    {"key": "stoneDenseOH", "cat": "consumable", "group": "temp:oh", "hand": "oh", "weapon": "sharp", "spell": 16138, "label": "Dense Sharpening Stone (off hand)"},
    {"key": "weightDenseMH", "cat": "consumable", "group": "temp:mh", "hand": "mh", "weapon": "blunt", "spell": 16622, "label": "Dense Weightstone (main hand)"},
    {"key": "weightDenseOH", "cat": "consumable", "group": "temp:oh", "hand": "oh", "weapon": "blunt", "spell": 16622, "label": "Dense Weightstone (off hand)"},
    {"key": "oilBrilliantWizard", "cat": "consumable", "group": "temp:mh", "hand": "mh", "weapon": "any", "spell": 25122, "label": "Brilliant Wizard Oil"},
    {"key": "oilBrilliantMana", "cat": "consumable", "group": "temp:mh", "hand": "mh", "weapon": "any", "spell": 25123, "label": "Brilliant Mana Oil"},
    # Scrolls (IV).
    {"key": "scrollAgility", "cat": "consumable", "group": "scroll:agi", "spell": 12174, "label": "Scroll of Agility IV"},
    {"key": "scrollStrength", "cat": "consumable", "group": "scroll:str", "spell": 12179, "label": "Scroll of Strength IV"},
    {"key": "scrollIntellect", "cat": "consumable", "group": "scroll:int", "spell": 12176, "label": "Scroll of Intellect IV"},
    {"key": "scrollSpirit", "cat": "consumable", "group": "scroll:spi", "spell": 12177, "label": "Scroll of Spirit IV"},
    # Juju and Blasted Lands items.
    {"key": "jujuPower", "cat": "consumable", "eraGroup": "strength", "spell": 16323, "label": "Juju Power"},
    {"key": "jujuMight", "cat": "consumable", "eraGroup": "ap", "spell": 16329, "label": "Juju Might"},
    {"key": "winterfallFirewater", "cat": "consumable", "eraGroup": "ap", "spell": 17038, "label": "Winterfall Firewater"},
    {"key": "roids", "cat": "consumable", "group": "blasted:str", "spell": 10667, "label": "R.O.I.D.S."},
    {"key": "scorpok", "cat": "consumable", "group": "blasted:agi", "spell": 10669, "label": "Ground Scorpok Assay"},
    {"key": "cerebralCortex", "cat": "consumable", "group": "blasted:int", "spell": 10692, "label": "Cerebral Cortex Compound"},
    {"key": "gizzardGum", "cat": "consumable", "group": "blasted:spi", "spell": 10693, "label": "Gizzard Gum"},
    # Used in the fight (cooldowns from ItemEffect: potions share one, runes another).
    {"key": "potionMightyRage", "cat": "consumable", "use": "potion", "power": "rage", "spell": 17528, "label": "Mighty Rage Potion"},
    {"key": "potionMajorMana", "cat": "consumable", "use": "potion", "power": "mana", "spell": 17531, "label": "Major Mana Potion"},
    {"key": "runeDemonic", "cat": "consumable", "group": "rune", "use": "rune", "power": "mana", "spell": 16666, "label": "Demonic Rune"},
    {"key": "runeDark", "cat": "consumable", "group": "rune", "use": "rune", "power": "mana", "spell": 27869, "label": "Dark Rune"},
    {"key": "jujuFlurry", "cat": "consumable", "use": "cd", "spell": 16322, "label": "Juju Flurry"},
    # World buffs (Forever's own copies where the client has them).
    {"key": "rallyingCry", "cat": "world", "spell": 22888, "forever": 1304452, "label": "Rallying Cry of the Dragonslayer"},
    {"key": "songflower", "cat": "world", "spell": 15366, "forever": 1304690, "label": "Songflower"},  # fallback: the page shows the client's own name of the spell
    {"key": "warchiefsBlessing", "cat": "world", "spell": 16609, "forever": 1304594, "label": "Warchief's Blessing"},
    {"key": "spiritOfZandalar", "cat": "world", "spell": 24425, "label": "Spirit of Zandalar"},
    {"key": "dmfDamage", "cat": "world", "group": "dmf", "spell": 23768, "forever": 1304769, "label": "Darkmoon Faire: Sayge's fortune of Damage"},
    {"key": "dmfAgility", "cat": "world", "group": "dmf", "spell": 23736, "forever": 1304780, "label": "Darkmoon Faire: Sayge's fortune of Agility"},
    {"key": "dmfStrength", "cat": "world", "group": "dmf", "spell": 23735, "forever": 1304782, "label": "Darkmoon Faire: Sayge's fortune of Strength"},
    {"key": "dmfIntelligence", "cat": "world", "group": "dmf", "spell": 23766, "forever": 1304772, "label": "Darkmoon Faire: Sayge's fortune of Intelligence"},
    {"key": "dmfSpirit", "cat": "world", "group": "dmf", "spell": 23738, "forever": 1304775, "label": "Darkmoon Faire: Sayge's fortune of Spirit"},
    {"key": "fengus", "cat": "world", "spell": 22817, "forever": 1304759, "label": "Fengus' Ferocity"},
    {"key": "moldar", "cat": "world", "spell": 22818, "forever": 1304753, "label": "Mol'dar's Moxie"},
    {"key": "slipkik", "cat": "world", "spell": 22820, "forever": 1304751, "label": "Slip'kik's Savvy"},
    # Party / raid buffs (top ranks; the auras the totems put up).
    {"key": "kings", "cat": "party", "faction": "Alliance", "spell": 20217, "label": "Blessing of Kings"},
    {"key": "might", "cat": "party", "faction": "Alliance", "spell": 25291, "label": "Blessing of Might"},
    {"key": "wisdom", "cat": "party", "faction": "Alliance", "spell": 25290, "label": "Blessing of Wisdom"},
    {"key": "markOfTheWild", "cat": "party", "spell": 9885, "label": "Mark of the Wild"},
    {"key": "fortitude", "cat": "party", "spell": 10938, "label": "Power Word: Fortitude"},
    {"key": "arcaneIntellect", "cat": "party", "spell": 10157, "label": "Arcane Intellect"},
    {"key": "strengthOfEarth", "cat": "party", "faction": "Horde", "spell": 25362, "label": "Strength of Earth Totem"},
    {"key": "graceOfAir", "cat": "party", "faction": "Horde", "spell": 25360, "label": "Grace of Air Totem"},
    {"key": "windfuryTotem", "cat": "party", "faction": "Horde", "hand": "mh", "weapon": "any", "group": "temp:mh",
     "enchant": 564, "label": "Windfury Totem"},
    {"key": "manaSpring", "cat": "party", "faction": "Horde", "spell": 10494, "label": "Mana Spring Totem"},
    {"key": "tranquilAir", "cat": "party", "faction": "Horde", "spell": 25909, "label": "Tranquil Air Totem"},
    {"key": "trueshotAura", "cat": "party", "spell": 20906, "label": "Trueshot Aura"},
    {"key": "battleShout", "cat": "party", "spell": 25289, "label": "Battle Shout"},
    {"key": "leaderOfThePack", "cat": "party", "spell": 24932, "label": "Leader of the Pack"},
    {"key": "moonkinAura", "cat": "party", "spell": 24907, "label": "Moonkin Aura"},
    # Target debuffs (full stacks; Expose Armor at 5 combo points).
    {"key": "sunderArmor", "cat": "debuff", "group": "armor:major", "spell": 11597, "label": "Sunder Armor (5)"},
    {"key": "exposeArmor", "cat": "debuff", "group": "armor:major", "spell": 11198, "pts": 5, "label": "Expose Armor (5 points)"},
    {"key": "faerieFire", "cat": "debuff", "spell": 9907, "label": "Faerie Fire"},
    {"key": "curseRecklessness", "cat": "debuff", "group": "curse:armor", "spell": 11717, "label": "Curse of Recklessness"},
    {"key": "curseElements", "cat": "debuff", "group": "curse:elements", "spell": 11722, "forever": 1311680, "label": "Curse of the Elements"},
    {"key": "curseShadow", "cat": "debuff", "group": "curse:shadow", "spell": 17937, "forever": None, "label": "Curse of Shadow"},
    {"key": "shadowWeaving", "cat": "debuff", "spell": 15258, "label": "Shadow Weaving (5)"},
    {"key": "improvedScorch", "cat": "debuff", "spell": 22959, "label": "Improved Scorch (5)"},
    {"key": "judgementCrusader", "cat": "debuff", "spell": 20303, "label": "Judgement of the Crusader"},
]
# Which stacking rule a client uses for elixirs. "slots": one battle and one guardian
# elixir (warcraft.wiki.gg/wiki/Elixir: the battle / guardian rule); "groups": Classic
# 1.12's rule, elixirs of the same effect overwrite each other and the rest stack
# (warcraft.wiki.gg/wiki/Elixir_of_the_Mongoose, Classic notes). Forever's rule is not
# in its client tables [VERIFY in game: drink two battle elixirs].
SWITCH_RULES = {"era": "groups", "forever": "slots"}

# Aura type -> what it moves (SpellEffect.EffectAura; Era and Forever numbers).
SW_STAT = {-1: "all", 0: "str", 1: "agi", 2: "sta", 3: "int", 4: "spi"}
SW_HASTE = (9, 138, 319, 342)       # melee attack speed (Era 9 / 138, Forever 319 / 342)


def sw_schools(mask):
    """Spell school mask -> Sim's school indexes (2 holy .. 7 arcane)."""
    return [i + 1 for i in range(1, 7) if mask & (1 << i)]


def sw_decode(t, sid, extra, pts=None, seen=None):
    """A spell's effects as the simulator's switch mods (flat keys, see SimBuffs.lua)."""
    m = {}
    seen = seen or set()
    if sid in seen:
        return m
    seen.add(sid)

    def add(k, v):
        m[k] = round(m.get(k, 0) + v, 4)

    effs = sorted(t["effects"].get(sid, []), key=lambda e: int(e["EffectIndex"]))
    # A party / raid area aura (35 / 65) gives the group only those effects (as in buffs()):
    # Era's Trueshot Aura also holds a caster-only +200 ranged attack power.
    area = any(num(e["Effect"]) in (35, 65) for e in effs)
    for e in effs:
        eff, aura, misc = num(e["Effect"]), num(e["EffectAura"]), num(e["EffectMiscValue_0"])
        if area and eff == 6:
            continue
        lo, hi = effect_value(e)
        ppr = num(e.get("EffectPointsPerResource"))
        if ppr and pts:
            lo, hi = lo + ppr * pts, hi + ppr * pts
        if eff in (6, 35, 65):
            if aura == 29:
                stat = SW_STAT.get(misc)
                if stat:
                    add(stat, lo)
            elif aura in (137, 80):
                stat = SW_STAT.get(misc)
                if stat:
                    add("pct" if stat == "all" else "pct_" + stat, lo)
            elif aura == 99:
                add("ap", lo)
            elif aura == 124:
                add("rap", lo)
            elif aura == 52:
                add("crit", lo)
            elif aura == 57:
                add("scrit", lo)
            elif aura == 290:                        # Forever: every crit chance
                add("crit", lo)
                add("scrit", lo)
            elif aura == 552:                        # Era: spell crit by school mask
                if misc & 126 == 126:
                    add("scrit", lo)
                else:
                    for s in sw_schools(misc):
                        add("scrit_%d" % s, lo)
            elif aura == 13:
                if misc & 126 == 126:
                    add("sp", lo)
                else:
                    for s in sw_schools(misc):
                        add("sp_%d" % s, lo)
            elif aura == 79:
                if misc & 127 == 127:
                    add("done", lo)
                else:
                    for s in sw_schools(misc):
                        add("done_%d" % s, lo)
            elif aura == 85 and misc == 0:
                add("mp5", lo)
            elif aura == 24 and misc == 0:
                per = num(e["EffectAuraPeriod"]) or 5000
                add("mp5", lo * 5000 / per)
            elif aura in (35, 418) and misc == 0:
                add("mana", lo)
            elif aura in SW_HASTE:
                add("haste", lo)
            elif aura == 65:
                add("castHaste", lo)
            elif aura == 54:
                add("hit", lo)
            elif aura == 55:
                add("shit", lo)
            elif aura in (22, 674) and lo < 0:
                if misc & 1:
                    add("armor", -lo)
                for s in sw_schools(misc):
                    add("resist_%d" % s, -lo)
            elif aura == 87:
                for s in sw_schools(misc):
                    add("taken_%d" % s, lo)
            elif aura == 270:                        # Forever: only the caster's own damage
                for s in sw_schools(misc):
                    add("takenOwn_%d" % s, lo)
            elif aura == 14:
                for s in sw_schools(misc):
                    add("takenFlat_%d" % s, lo)
        elif eff == 30:                              # energize: mana (0) or rage (1, tenths)
            div = 10 if misc == 1 else 1
            m["restore"] = {"power": "rage" if misc == 1 else "mana", "low": lo / div, "high": hi / div}
        elif eff == 19:
            add("extra", max(1, lo))
        elif eff == 54:                              # temporary weapon enchant
            ench = extra["enchants"].get(misc)
            if ench:
                m["enchant"] = misc
                m.update({k: v for k, v in sw_enchant(t, ench, extra, seen).items()})
    return m


def sw_enchant(t, row, extra, seen):
    """SpellItemEnchantment row -> mods: 1 proc (chance %, the spell it casts), 2 weapon damage, 3 equip spell."""
    m = {}
    for i in range(3):
        kind = num(row.get(f"Effect_{i}"))
        pts, arg = num(row.get(f"EffectPointsMin_{i}")), num(row.get(f"EffectArg_{i}"))
        if kind == 1 and arg:
            m["proc"] = {"chance": pts, "spell": arg, "m": sw_decode(t, arg, extra, None, seen)}
        elif kind == 2:
            m["weaponDmg"] = m.get("weaponDmg", 0) + pts
        elif kind == 3 and arg:
            for k, v in sw_decode(t, arg, extra, None, seen).items():
                m[k] = round(m.get(k, 0) + v, 4) if isinstance(v, (int, float)) else v
    return m


def id_ranges(ids):
    """Sorted IDs as ranges "a-b,c,d-e" (a lone ID stands alone)."""
    out, ids = [], sorted(set(ids))
    i = 0
    while i < len(ids):
        j = i
        while j + 1 < len(ids) and ids[j + 1] == ids[j] + 1:
            j += 1
        out.append(str(ids[i]) if i == j else "%d-%d" % (ids[i], ids[j]))
        i = j + 1
    return ",".join(out)


def expand_ranges(text):
    out = set()
    for part in text.split(","):
        a, _, b = part.partition("-")
        out.update(range(int(a), int(b or a) + 1))
    return out


def enchant_ids(product, refresh):
    """(ranges, count) of every SpellItemEnchantment row's ID: an enchant on a worn item that is not
    listed is unknown, and the run-time base mana is then not read from the game."""
    ids = {int(r["ID"]) for r in rows(product, "SpellItemEnchantment", refresh)}
    text = id_ranges(ids)
    if expand_ranges(text) != ids:
        raise SystemExit("enchant ID ranges do not give back the enchant IDs")
    return text, len(ids)


def mana_enchants(t, product, refresh):
    """{enchant ID: max mana it adds} (SpellItemEnchantment: an equip spell with aura 35, misc 0 =
    maximum mana), so the run-time base mana read from the game can take it off."""
    out = {}
    for r in rows(product, "SpellItemEnchantment", refresh):
        total = 0
        for i in range(3):
            if num(r.get(f"Effect_{i}")) == 3 and num(r.get(f"EffectArg_{i}")):
                for e in t["effects"].get(num(r[f"EffectArg_{i}"]), []):
                    if num(e["Effect"]) == 6 and num(e["EffectAura"]) == 35 and num(e["EffectMiscValue_0"]) == 0:
                        total += effect_value(e)[0]
        if total > 0:
            out[int(r["ID"])] = total
    return out


def switches(t, product, refresh):
    client = "forever" if product == "wowf" else "era"
    extra = {"enchants": {int(r["ID"]): r for r in rows(product, "SpellItemEnchantment", refresh)}}
    stacks = {}
    for r in rows(product, "SpellAuraOptions", refresh):
        if int(r.get("DifficultyID") or 0) == 0 and num(r["CumulativeAura"]) > 1:
            stacks[int(r["SpellID"])] = num(r["CumulativeAura"])
    cds = {}
    for r in rows(product, "ItemEffect", refresh):
        sid = int(r["SpellID"] or 0)
        if sid and sid not in cds:
            cds[sid] = (max(num(r["CoolDownMSec"]), num(r["CategoryCoolDownMSec"])), num(r["SpellCategoryID"]))
    out = {}
    for s in SWITCH_LIST:
        sid = s.get(client, s.get("spell")) if client == "forever" else s.get("spell")
        if s.get("enchant"):
            row = extra["enchants"].get(s["enchant"])
            if not row:
                continue
            out[s["key"]] = {"m": dict(sw_enchant(t, row, extra, set()), enchant=s["enchant"])}
            continue
        if not sid or sid not in t["names"]:
            continue                                  # not on this client
        e = {"id": sid, "m": sw_decode(t, sid, extra, s.get("pts"))}
        dur = t["duration"].get(int(t["misc"].get(sid, {}).get("DurationIndex") or 0), 0)
        if dur and dur > 0:
            e["dur"] = dur
        if stacks.get(sid):
            e["stacks"] = stacks[sid]
        if s.get("use") and sid in cds:
            e["cd"], e["cat"] = cds[sid]
        out[s["key"]] = e
    return out


def main():
    refresh = "--refresh" in sys.argv
    sources = SOURCES
    if refresh:
        # Every table is fetched again at wago's current build: record which (https://wago.tools/api/builds).
        arg = sys.argv[sys.argv.index("--builds") + 1] if "--builds" in sys.argv else ""
        builds = dict(part.split("=", 1) for part in arg.split(",") if "=" in part)
        if not builds.get("wowf") or not builds.get("era"):
            raise SystemExit("--refresh needs --builds wowf=<build>,era=<build> (the current builds on https://wago.tools/api/builds)")
        import datetime
        day = datetime.date.today().isoformat()
        sources = [("Forever tables", "wowf", "every table read for Forever", builds["wowf"], day),
                   ("Era tables", "wow_classic_era", "every table read for Era", builds["era"], day)]
    listing = json.loads(fetch(CMANGOS_LIST, "cmangos_full_db.json", refresh))
    dump = next(f["name"] for f in listing if f["name"].endswith(".sql.gz"))
    sql = gzip.decompress(fetch(CMANGOS_RAW + dump, dump, refresh, binary=True)).decode("utf-8", "replace")
    bm = base_mana(sql)
    data = {"v": DATA_VERSION, "armor": armor_table(sql), "executePerRage": EXECUTE_PER_RAGE,
            "baseMana": {cls: [bm[cid].get(lv, 0) for lv in range(1, 61)] for cls, cid in CLASS_IDS.items()
                         if any(bm[cid].values())},
            "classStats": CLASS_STATS, "talentValues": TALENT_VALUES, "pets": PETS, "hybrid": HYBRID}
    cm = cmangos_item_spells(sql, loot_item_ids())
    for client, product in PRODUCTS.items():
        t = load(product, refresh)
        data[client] = {
            "spells": {cls: class_spells(t, m, cls) for cls, m in MODELS.items()},
            "talents": {cls: class_talents(t, cls, product) for cls in MODELS},
            "buffs": buffs(t),
            "procs": procs(t, product, refresh),
            "poisons": poisons(t),
            "switches": switches(t, product, refresh),
            "manaEnchants": mana_enchants(t, product, refresh),
            "enchantIds": None,
        }
        data[client]["enchantIds"], data[client]["enchantCount"] = enchant_ids(product, refresh)
        hybrid_post(t, product, data[client], refresh)
        sets_post(t, product, data[client], refresh)
        print("item effects:", items_post(t, product, data[client], refresh, cm))
    data["classHand"] = CLASS_HAND
    data["switchList"] = SWITCH_LIST
    data["switchRules"] = SWITCH_RULES
    data["petStats"] = pet_stats(sql)
    lines = [
        "-- Generated by tools/gen_sim.py: do not edit by hand (sources in docs/DATA.md).",
        "-- The simulator's data the game cannot answer at run time: spell ranks and",
        "-- base values per client, talent ranks, buffs it subtracts, procs, class stat",
        "-- conversions and target armor by level (index = level).",
        "-- Spell effects: { effect, aura, low, high, misc, coefficient, AP coefficient, per level, trigger }.",
        "-- costPct: the cost as a share of base mana (baseMana: per class, levels 1-60, CMaNGOS player_classlevelstats;",
        "-- Sim.ReadSpells resolves it when the game reports no cost); dotCrit: the periodic damage can crit (SpellMisc attribute 8, 0x200).",
        "-- Forever talents: the live trait tree's spell, max rank, values per rank (the trait curve where it has one),",
        "-- effs (every effect's values), curve (beside a hand table), gone (not in the live tree), noCurve (the spell's value).",
        "-- [VERIFY] (talent text in game): every curve value; alt = the spell row's own value per rank, the other end:",
    ] + ["--   %s %s: %s" % (cls, key, e["verify"]) for cls, tal in sorted(data["forever"]["talents"].items())
         for key, e in sorted(tal.items()) if e.get("verify")] + [
    ] + ["-- Source: %s (wago.tools product %s, %s): build %s, %s." % (label, prod, tables, build, day)
         for label, prod, tables, build, day in sources] + [
        "local _, ns = ...",
        "-- Built on the simulator's first use (Sim.lua, Data): kept live from login, its tables cost the",
        "-- collector on every cycle for players who never use the simulator.",
        "ns.SIM_DATA_BUILD = function() return " + lua(data) + " end",
        "",
    ]
    OUT.write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print("wrote", OUT, OUT.stat().st_size, "bytes")


if __name__ == "__main__":
    main()
