"""Builds LootData.lua: the offline data of the Loot page (Loot.lua's
"Data access" section reads it).

Game first: the page asks the client at run time for everything it can
answer (item names, icons, stats, slots and quality through C_Item /
GetItemInfo, zone and instance names through C_Map / GetRealZoneText, quest
titles through C_QuestLog). This file holds only what the client cannot
answer, plus the minimum to search and list content before the client has
loaded an item:

  - which creature drops which gear, and the Classic chance;
  - Classic instances: level band, size, zone, entrance, short names for
    commands, bosses in order (creature id, level, display id for portraits),
    trash; the Forever-only dungeons from the Forever client's tables;
  - zones (level band), rares and their camps, world mobs with notable gear;
  - quests that reward gear: giver / turn-in and where they stand;
  - per gear item a compact fallback row: name (for the search index before the
    client has the item), quality, required level, slot and armor / weapon
    type (filters over items not loaded yet), stats, weapon damage / speed,
    armor and set (for offline consumers such as the simulator; the client's
    own stats win as soon as it has the item).

Sources:
  - CMaNGOS Classic database (https://github.com/cmangos/classic-db,
    Full_DB/ClassicDB_1_12_1_*.sql.gz): creature_template, creature,
    creature_spawn_entry, creature_loot_template, reference_loot_template(_names),
    gameobject(_template), gameobject_loot_template, instance_template,
    quest_template, creature/gameobject_questrelation, creature/gameobject_involvedrelation,
    item_template. The community reconstruction of the 1.12 server data:
    chances are Classic's, labeled as such on the page.
  - The WoW Forever client's DB2 tables on wago.tools
    (https://wago.tools/db2/<table>/csv?product=wowf): Map (instance names,
    loading screens), MapDifficulty (group size: MaxPlayers of the Normal
    difficulty), LFGDungeons -> ContentTuning (the Forever dungeons' start
    level), LoadingScreens (art file ids), DungeonEncounter
    (Forever-only bosses), UiMap / UiMapAssignment (zone map rectangles),
    AreaTable (area -> zone), ItemSparse (Forever item names, quality,
    required level: Forever wins where it has the item).
  - Hand tables below (INSTANCES, ZONES, CHESTS, UMBRELLA, QUEST_INSTANCES), each line with its
    source; INSTANCES' lfg ids are the Forever client's LFGDungeons rows.

Drop chances (how the loot tables are read, cmangos/mangos-classic LootMgr.cpp):
  - a row with groupid 0 drops on its own with ChanceOrQuestChance %;
    a negative chance is a quest drop (only for players on the quest): left out;
  - item rows sharing a groupid > 0 are one roll: an item with an explicit
    chance is picked with that chance (in table order, until 100 % is used up),
    the rest of 100 % is shared equally by the items with chance 0 ("equal
    chance"); at most one item of a group drops;
  - a row with mincountOrRef < 0 is a reference, rolled on its own with its
    chance whatever its groupid; when it hits, the referenced table is processed
    maxcount times, only its group <groupid> when the row has one;
    an item reached n times independently drops with 1 - prod(1 - p);
  - references named "World Drop" (reference_loot_template_names) are the
    random world drops shared by every mob of a level band: left out of every
    mob (they would add the same few thousand greens to each); their gear goes
    to D.world instead, one entry per item with the mob level band of the
    tables that hold it (the item detail's "Random world drop" row);
  - broad shared references (used by SHARED_MIN_CREATURES creature templates or
    more, directly or through other references: an instance's zone-wide drops,
    the random blues and greens of every world boss and dragon) are not a
    creature's own loot: their items go to the place's shared list (D.shared,
    best chance among the place's creatures), shown apart from the boss
    headings. An item a creature of the place drops as its own stays its row;
  - rows with a team condition (conditions type 6: value1 469 Alliance, 67 Horde; ids 3 and 4
    in this dump) are one faction's loot: Paladin tier and librams drop for the Alliance,
    Shaman tier and totems for the Horde. Both are kept with a side tag, and each side's
    chances are worked out on its own: an equal-chance group shares 100 % among the rows
    that side can roll (unconditioned + its own), so Lucifron's boots are 25 % per faction
    (4 rows each), not 1/3 (unconditioned only) or 1/5 (all). The page decides which side
    to show from the game (faction, and class on Forever, where Horde paladins and Alliance
    shamans exist); the generator never filters by faction. Other conditions (holidays,
    quests, skills, items carried, a team condition joined with a PvP rank) are left out:
    they are not part of the usual loot.
  Only gear (item class 2 weapon, 4 armor with a slot) of quality >= 2 is kept.

Vendors (npc_vendor): gear of quality >= 2 a vendor standing in the open world sells (honor and
reputation quartermasters, a few limited-supply greens and blues). The vendor gets a creature row
(where it stands) and the item a "v<cid>" source; white and grey vendor gear is left out (it would
add thousands of rows nobody hunts). Vendor conditions (reputation, PvP rank) are not checked: the
page says "vendor", the game's merchant window says what you may buy.

Format (ns.LOOT_DATA, packed strings, decoded on demand by Loot.lua):
  v           data version (bump when the format changes)
  generated   date; source = one line naming the sources
  inst[id]    "kind|name|lvlMin|lvlMax|enterLvl|size|zone|ex,ey|map|flags|short,short|art,art|loadingFileId|lfg"
              kind d / r; zone = UiMap id of the entrance zone; ex,ey = entrance in that zone's map
              coordinates in thousandths (0-1000), empty when unknown; flags: f = Forever-only,
              m = lvlMax from public announcements only (medium confidence; the client stores one level);
              size empty = unknown (the page shows "?");
              art = EJ / journal picture names tried in order (Loot.Art adds the path prefixes).
              Ids: the instance map id (GetInstanceInfo's 8th return); wings of one map
              (Scarlet Monastery, Dire Maul, Blackrock Spire, Stratholme) are map * 10 + wing.
              lfg = the group finder's dungeon id (Forever), empty for wings.
  boss[id]    "cid,cid,..." bosses in order, then "r<cid>" for the instance's rares (rank rare /
              rare elite, not in the hand list); a Forever boss with no creature id is
              "e<DungeonEncounter id>=<name>".
  trash[id]   "cid,cid,..." other creatures of the instance with gear drops.
  iquest[id]  "qid,qid,..." quests tied to the instance (own quest-log zone, giver / turn-in inside,
              or QUEST_INSTANCES).
  shared[id]  "item:chance,..." drops of the place (instance id or UiMap id) from broad shared
              tables, best chance first; not in any creature's drops.
  zone[ui]    "name|lvlMin|lvlMax|continent|flags" (UiMap ids, as C_Map uses; flags f = Forever-only)
  rare[ui]    "cid,..."; mob[ui] "cid,..."; zquest[ui] "qid,..."
  cre[b]      bucket b = floor(cid / 256): lines "\\ncid\\tname\\tlvl\\tdisplay\\trank\\twhere\\tdrops\\tcamps"
              lvl "min-max" or "n"; rank 0 normal 1 elite 2 rare elite 3 boss 4 rare;
              where "i<inst>" / "z<uiMap>"; drops "item:chance,..." (chance % with up to 3
              significant digits; "item:chance:A" / ":H" = that faction's loot, with that
              faction's chance; an item whose chance differs per side has one entry per side);
              camps "x,y;x,y" in the where-zone (thousandths).
  quest[b]    b = floor(qid / 256): "\\nqid\\tname\\tlevel\\tminLevel\\tgiver\\tturnin\\twhere\\tchoice\\treward\\tside\\tclasses\\tchain"
              giver / turnin "c<cid>@<ui>:x,y" / "o<object>@<ui>:x,y" / "i<item>" (coords may be empty);
              choice / reward "item,item"; side A / H / empty; classes = class mask (0 = all);
              chain = the earlier steps, first step first: "qid~name~level~giver;..." (quest_template
              PrevQuestId > 0, else the quest whose NextQuestInChain names this one; at most 12 steps).
  item[b]     b = floor(id / 256): "\\nid\\tname\\tq\\treq\\tinv\\tclass.sub\\tstats\\tdmg\\tspeed\\tset\\tsrc[\\tclasses]"
              stats "code value ..." (str agi sta int spi hp mana arm res<school>, e<spell> equip,
              u<spell> use, p<spell> chance on hit); dmg "min-max" (+ "/min-max:school" extra);
              classes: the classes that may use it (class mask, bit = 1 << (class id - 1), only the
              nine Classic classes), left out when every class may (D.itemClasses = true says the field
              is filled: an item row without it is open to all; Forever ItemSparse.AllowableClass, else
              CMaNGOS item_template.AllowableClass; 0 = none of the nine);
              speed ms; src "c<cid>,q<qid>,s<place>,v<cid>,..." where it comes from (drops, quests,
              shared drops of a place, vendors).
  world       ",item:lo-hi[:A|H],...," random world-drop gear (no item row of its own unless another
              source gives one): lo-hi = the mob levels of the world-drop tables holding it; A / H =
              one faction's world drop (team condition). Looked up by string search, never decoded whole.
  short       { word = instance id } for /talod loot <word>.
  group       { word = "id,id,..." } umbrella words for the wings of one place (UMBRELLA).

    python tools/gen_loot.py            # fetch (cache) and write LootData.lua
    python tools/gen_loot.py --refresh  # ignore the cache

See docs/DATA.md.
"""
import collections
import csv
import datetime
import gzip
import io
import json
import math
import pathlib
import pickle
import re
import sys

from gen_fishing import fetch, parse_values, lua_str, CMANGOS_LIST, CMANGOS_RAW

ADDON = pathlib.Path(__file__).resolve().parent.parent
OUT = ADDON / "LootData.lua"
CACHE = ADDON / "tools" / "cache"
WAGO = "https://wago.tools/db2/{}/csv?product=wowf"
DATA_VERSION = 2
MIN_QUALITY = 2           # uncommon and better
MOB_MIN_QUALITY = 3       # world mobs (not rares): only blue and better ...
MOB_MIN_GREEN_CHANCE = 2  # ... or a green with at least this chance (%)
MAX_CAMPS = 8
CAMP_RADIUS = 25          # thousandths of the zone map: spawns closer than this are one camp
BUCKET = 256
# A reference loot table used by this many creature templates or more (directly or through other
# references) is a broad shared table: an instance's "zone drop" list that every mob there rolls, or
# the random blues and greens every world boss and dragon rolls. Its items are not a creature's own
# loot: they go to the place's shared list (D.shared), not to the creature's drops. Decided by breadth
# only; the 8 sits between the widest boss-only tables (Scholomance's shared boss loot: 6 creatures,
# Molten Core epic patterns: 7) and the narrowest broad ones (world bosses and dragons: 9).
SHARED_MIN_CREATURES = 8

WIKI = "https://warcraft.wiki.gg/wiki/"

# ---------------------------------------------------------------------------
# Hand tables
# ---------------------------------------------------------------------------
# Classic instances. id: map id, or map * 10 + wing for wings of one map.
# lvl: the recommended level band (warcraft.wiki.gg instance page, "Level range"
# in its infobox); size: players, only a fallback: the Forever client's MapDifficulty wins (MapSizes);
# size_shared: a hand size that wins over the client, only for wings of one map whose MapDifficulty
# row cannot tell them apart; zone: UiMap id of the zone of the entrance
# (only when the generator's own guess from the ghost entrance is wrong or
# ambiguous); short: command words; bosses: in the order a group meets them
# (the wiki page's boss list), creature names as in creature_template;
# areas: AreaTable ids quests use for the instance (quest_template.ZoneOrSort);
# art: Dungeon Journal picture names (Interface\\EncounterJournal\\UI-EJ-DUNGEONBUTTON-<name>,
# UI-EJ-LOREBG-<name>; checked in game with GetFileIDFromPath, [VERIFY]);
# entrance: (UiMap, x, y in thousandths) for the wings of one map, whose ghost
# entrance is shared: the door of each wing as the wiki page's map shows it
# ([VERIFY] in game: they are approximate); entrance_world: (map, x, y) of a door the template does
# not give; lfg: the group finder's dungeon id (wago.tools Forever LFGDungeons) when that entry is this
# instance alone (never for the wings of one entry), so Loot.Instance can ask the client for its band.
INSTANCES = [
    dict(id=389, lfg=3, kind="d", name="Ragefire Chasm", lvl=(13, 18), short=["rfc", "ragefire"], areas=[2437], art=["RagefireChasm"],
         bosses=["Oggleflint", "Taragaman the Hungerer", "Jergosh the Invoker", "Bazzalan"], src=WIKI + "Ragefire_Chasm"),
    dict(id=43, lfg=1, kind="d", name="Wailing Caverns", lvl=(17, 24), short=["wc", "wailing"], areas=[718], art=["WailingCaverns"],
         bosses=["Lady Anacondra", "Lord Cobrahn", "Kresh", "Lord Pythas", "Skum", "Lord Serpentis",
                 "Verdan the Everliving", "Mutanus the Devourer"], src=WIKI + "Wailing_Caverns"),
    dict(id=36, lfg=5, kind="d", name="The Deadmines", lvl=(17, 26), short=["dm", "vc", "dead", "deadmines"], areas=[1581], art=["Deadmines"],
         bosses=["Rhahk'Zor", "Miner Johnson", "Sneed's Shredder", "Sneed", "Gilnid", "Mr. Smite", "Captain Greenskin",
                 "Edwin VanCleef", "Cookie"], src=WIKI + "Deadmines"),
    dict(id=33, lfg=7, kind="d", name="Shadowfang Keep", lvl=(22, 30), short=["sfk", "shadowfang"], areas=[209], art=["ShadowfangKeep"],
         bosses=["Rethilgore", "Razorclaw the Butcher", "Baron Silverlaine", "Commander Springvale", "Odo the Blindwatcher",
                 "Fenrus the Devourer", "Wolf Master Nandos", "Archmage Arugal"], src=WIKI + "Shadowfang_Keep"),
    dict(id=48, lfg=9, kind="d", name="Blackfathom Deeps", lvl=(24, 32), short=["bfd", "blackfathom"], areas=[719], art=["BlackfathomDeeps"],
         bosses=["Ghamoo-ra", "Lady Sarevess", "Gelihast", "Lorgus Jett", "Baron Aquanis", "Twilight Lord Kelris",
                 "Old Serra'kis", "Aku'mai"], src=WIKI + "Blackfathom_Deeps"),
    dict(id=34, lfg=11, kind="d", name="The Stockade", lvl=(24, 32), short=["stocks", "stockade", "stock"], areas=[717], art=["TheStockade"],
         zone=1453, bosses=["Targorr the Dread", "Kam Deepfury", "Hamhock", "Bazil Thredd", "Dextren Ward"],
         src=WIKI + "The_Stockade"),
    dict(id=90, lfg=13, kind="d", name="Gnomeregan", lvl=(29, 38), short=["gnomer", "gnome", "gnomeregan"], areas=[721], art=["Gnomeregan"],
         bosses=["Grubbis", "Viscous Fallout", "Electrocutioner 6000", "Crowd Pummeler 9-60", "Mekgineer Thermaplugg"],
         src=WIKI + "Gnomeregan"),
    dict(id=47, lfg=15, kind="d", name="Razorfen Kraul", lvl=(29, 38), short=["rfk", "kraul"], areas=[491], art=["RazorfenKraul"], zone=1413,
         bosses=["Roogug", "Aggem Thorncurse", "Death Speaker Jargba", "Overlord Ramtusk", "Agathelos the Raging",
                 "Charlga Razorflank"], src=WIKI + "Razorfen_Kraul"),
    dict(id=1891, map=189, kind="d", name="Scarlet Monastery: Graveyard", lvl=(26, 36), short=["smgy", "gy", "graveyard"],
         areas=[796], art=["ScarletMonastery"], entrance=(1420, 846, 306),
         bosses=["Interrogator Vishas", "Bloodmage Thalnos"], src=WIKI + "Scarlet_Monastery_Graveyard"),
    dict(id=1892, map=189, kind="d", name="Scarlet Monastery: Library", lvl=(29, 39), short=["smlib", "lib", "library"],
         areas=[796], art=["ScarletMonastery"], entrance=(1420, 853, 316),
         bosses=["Houndmaster Loksey", "Arcanist Doan"], src=WIKI + "Scarlet_Monastery_Library"),
    dict(id=1893, map=189, kind="d", name="Scarlet Monastery: Armory", lvl=(32, 42), short=["smarm", "arm", "armory"],
         areas=[796], art=["ScarletMonastery"], entrance=(1420, 857, 301),
         bosses=["Herod"], src=WIKI + "Scarlet_Monastery_Armory"),
    dict(id=1894, map=189, kind="d", name="Scarlet Monastery: Cathedral", lvl=(35, 45), short=["smcath", "cath", "cathedral"],
         areas=[796], art=["ScarletMonastery"], entrance=(1420, 855, 312),
         bosses=["High Inquisitor Fairbanks", "Scarlet Commander Mograine", "High Inquisitor Whitemane"],
         src=WIKI + "Scarlet_Monastery_Cathedral"),
    dict(id=129, lfg=19, kind="d", name="Razorfen Downs", lvl=(37, 46), short=["rfd", "downs"], areas=[722], art=["RazorfenDowns"], zone=1413,
         bosses=["Tuten'kash", "Mordresh Fire Eye", "Glutton", "Amnennar the Coldbringer"], src=WIKI + "Razorfen_Downs"),
    dict(id=70, lfg=21, kind="d", name="Uldaman", lvl=(41, 51), short=["ul", "uld", "ulda", "uldaman"], areas=[1337], art=["Uldaman"],
         bosses=["Revelosh", "Baelog", "Ironaya", "Obsidian Sentinel", "Ancient Stone Keeper", "Galgann Firehammer",
                 "Grimlok", "Archaedas"], src=WIKI + "Uldaman"),
    dict(id=209, lfg=23, kind="d", name="Zul'Farrak", lvl=(44, 54), short=["zf", "zulfarrak"], areas=[1176], art=["ZulFarrak"],
         bosses=["Antu'sul", "Theka the Martyr", "Witch Doctor Zum'rah", "Nekrum Gutchewer", "Shadowpriest Sezz'ziz",
                 "Sergeant Bly", "Hydromancer Velratha", "Gahz'rilla", "Chief Ukorz Sandscalp", "Ruuzlu"],
         src=WIKI + "Zul%27Farrak"),
    dict(id=349, lfg=25, kind="d", name="Maraudon", lvl=(46, 55), short=["mara", "maraudon"], areas=[2100], art=["Maraudon"],
         bosses=["Noxxion", "Razorlash", "Lord Vyletongue", "Celebras the Cursed", "Landslide", "Tinkerer Gizlock",
                 "Rotgrip", "Princess Theradras"], src=WIKI + "Maraudon"),
    # Size: Forever MapDifficulty (map 109, Normal) says 5; its Map row's 20 is the old raid-group cap.
    # /talod probe prints the group finder's answer (GetLFGDungeonInfo 27, max players).
    dict(id=109, lfg=27, kind="d", name="The Temple of Atal'Hakkar", lvl=(50, 56), short=["st", "temple", "sunken"], areas=[1477],
         art=["SunkenTemple"], zone=1435,
         bosses=["Atal'alarion", "Dreamscythe", "Weaver", "Jammal'an the Prophet", "Ogom the Wretched", "Morphaz",
                 "Hazzas", "Avatar of Hakkar", "Shade of Eranikus"], src=WIKI + "Sunken_Temple"),
    dict(id=230, lfg=29, kind="d", name="Blackrock Depths", lvl=(52, 60), short=["brd", "depths"], areas=[1584], art=["BlackrockDepths"],
         zone=1428, size=5,
         bosses=["High Interrogator Gerstahn", "Lord Roccor", "Houndmaster Grebmar", "Gorosh the Dervish", "Grizzle",
                 "Eviscerator", "Ok'thor the Breaker", "Anub'shiah", "Hedrum the Creeper", "Pyromancer Loregrain",
                 "Lord Incendius", "Warder Stilgiss", "Verek", "Fineous Darkvire", "Bael'Gar", "General Angerforge",
                 "Golem Lord Argelmach", "Hurley Blackbreath", "Phalanx", "Ribbly Screwspigot", "Plugger Spazzring",
                 "Ambassador Flamelash", "Anger'rel", "Seeth'rel", "Dope'rel", "Gloom'rel", "Vile'rel", "Hate'rel",
                 "Doom'rel", "Magmus", "Princess Moira Bronzebeard", "Emperor Dagran Thaurissan"],
         src=WIKI + "Blackrock_Depths"),
    dict(id=2291, lfg=31, map=229, kind="d", name="Lower Blackrock Spire", lvl=(55, 60), short=["lbrs"], areas=[1583],
         # One map (229) and one MapDifficulty row (10) for both spires: the client cannot tell them apart.
         # Lower Spire is a 5-player dungeon (WIKI Lower_Blackrock_Spire) [VERIFY] in game.
         art=["BlackrockSpire", "LowerBlackrockSpire"], zone=1428, size_shared=5,
         bosses=["Highlord Omokk", "Shadow Hunter Vosh'gajin", "War Master Voone", "Mother Smolderweb", "Urok Doomhowl",
                 "Quartermaster Zigris", "Halycon", "Gizrul the Slavener", "Overlord Wyrmthalak"],
         src=WIKI + "Lower_Blackrock_Spire"),
    dict(id=2292, lfg=43, map=229, kind="d", name="Upper Blackrock Spire", lvl=(55, 60), short=["ubrs"], areas=[1583],
         # Upper Spire is a 10-player dungeon (WIKI Upper_Blackrock_Spire); same shared map as Lower Spire.
         art=["UpperBlackrockSpire", "BlackrockSpire"], zone=1428, size_shared=10,
         bosses=["Pyroguard Emberseer", "Solakar Flamewreath", "Goraluk Anvilcrack", "Warchief Rend Blackhand", "Gyth",
                 "The Beast", "General Drakkisath"], src=WIKI + "Upper_Blackrock_Spire"),
    dict(id=4291, lfg=33, map=429, kind="d", name="Dire Maul: East", lvl=(55, 60), short=["dme", "dmeast"], areas=[2557],
         art=["DireMaul"], entrance=(1444, 649, 304), size=5,
         bosses=["Pusillin", "Zevrim Thornhoof", "Hydrospawn", "Lethtendris", "Alzzin the Wildshaper"],
         src=WIKI + "Dire_Maul"),
    dict(id=4292, lfg=35, map=429, kind="d", name="Dire Maul: West", lvl=(57, 60), short=["dmw", "dmwest"], areas=[2557],
         art=["DireMaul"], entrance=(1444, 604, 309), size=5,
         bosses=["Tendris Warpwood", "Illyanna Ravenoak", "Magister Kalendris", "Immol'thar", "Prince Tortheldrin"],
         src=WIKI + "Dire_Maul"),
    dict(id=4293, lfg=37, map=429, kind="d", name="Dire Maul: North", lvl=(57, 60), short=["dmn", "dmnorth", "tribute"], areas=[2557],
         art=["DireMaul"], entrance=(1444, 625, 249), size=5,
         bosses=["Guard Mol'dar", "Stomper Kreeg", "Guard Fengus", "Guard Slip'kik", "Captain Kromcrush",
                 "Cho'Rush the Observer", "King Gordok"], src=WIKI + "Dire_Maul"),
    dict(id=289, lfg=2, kind="d", name="Scholomance", lvl=(58, 60), short=["scholo", "sholo", "scholomance"], areas=[2057],
         art=["Scholomance"], size=5,
         bosses=["Kirtonos the Herald", "Jandice Barov", "Rattlegore", "Marduk Blackpool", "Vectus", "Ras Frostwhisper",
                 "Instructor Malicia", "Doctor Theolen Krastinov", "Lorekeeper Polkelt", "The Ravenian",
                 "Lord Alexei Barov", "Lady Illucia Barov", "Darkmaster Gandling"], src=WIKI + "Scholomance"),
    # Stratholme: two runs on one map. The main gate ("live" side, the Scarlet Crusade) and the service
    # entrance ("undead" side, the Baron). Bosses by side as the wiki page's map shows them; the main
    # gate is the ghost entrance, the service entrance is where its exit trigger puts you (CMaNGOS
    # areatrigger_teleport 2221 "Stratholme - Exiting Back Door": map 0, 3233.06, -4048.3).
    dict(id=3291, map=329, kind="d", name="Stratholme: Main Gate", lvl=(58, 60),
         short=["stratlive", "live", "stratmain"], areas=[2017], art=["Stratholme"], size=5,
         bosses=["The Unforgiven", "Timmy the Cruel", "Malor the Zealous", "Cannon Master Willey", "Archivist Galford",
                 "Balnazzar"], src=WIKI + "Stratholme"),
    dict(id=3292, map=329, kind="d", name="Stratholme: Service Entrance", lvl=(58, 60),
         short=["stratud", "stratundead", "ud", "undead"], areas=[2017], art=["Stratholme"], size=5,
         entrance_world=(0, 3233.06, -4048.3),
         bosses=["Magistrate Barthilas", "Baroness Anastari", "Nerub'enkan", "Maleki the Pallid", "Ramstein the Gorger",
                 "Baron Rivendare"], src=WIKI + "Stratholme"),
    dict(id=249, lfg=45, kind="r", name="Onyxia's Lair", lvl=(60, 60), short=["ony", "onyxia"], areas=[2159], art=["OnyxiasLair"],
         size=40, bosses=["Onyxia"], src=WIKI + "Onyxia%27s_Lair"),
    dict(id=409, lfg=47, kind="r", name="Molten Core", lvl=(60, 60), short=["mc", "moltencore"], areas=[2717], art=["MoltenCore"],
         zone=1428, size=40,
         bosses=["Lucifron", "Magmadar", "Gehennas", "Garr", "Shazzrah", "Baron Geddon", "Golemagg the Incinerator",
                 "Sulfuron Harbinger", "Majordomo Executus", "Ragnaros"], src=WIKI + "Molten_Core"),
    dict(id=309, lfg=41, kind="r", name="Zul'Gurub", lvl=(60, 60), short=["zg", "zulgurub"], areas=[1977], art=["ZulGurub"], size=20,
         bosses=["High Priestess Jeklik", "High Priest Venoxis", "High Priestess Mar'li", "Bloodlord Mandokir", "Gri'lek",
                 "Hazza'rah", "Renataki", "Wushoolay", "Gahz'ranka", "High Priest Thekal", "High Priestess Arlokk",
                 "Jin'do the Hexxer", "Hakkar"], src=WIKI + "Zul%27Gurub"),
    dict(id=469, lfg=49, kind="r", name="Blackwing Lair", lvl=(60, 60), short=["bwl", "blackwing"], areas=[2677], art=["BlackwingLair"],
         zone=1428, size=40,
         bosses=["Razorgore the Untamed", "Vaelastrasz the Corrupt", "Broodlord Lashlayer", "Firemaw", "Ebonroc",
                 "Flamegor", "Chromaggus", "Nefarian"], src=WIKI + "Blackwing_Lair"),
    dict(id=509, kind="r", name="Ruins of Ahn'Qiraj", lvl=(60, 60), short=["aq20", "ruins"], areas=[3429],
         art=["RuinsofAhnQiraj", "AhnQiraj"], size=20,
         bosses=["Kurinnaxx", "General Rajaxx", "Moam", "Buru the Gorger", "Ayamiss the Hunter", "Ossirian the Unscarred"],
         src=WIKI + "Ruins_of_Ahn%27Qiraj"),
    dict(id=531, kind="r", name="Temple of Ahn'Qiraj", lvl=(60, 60), short=["aq40", "aq"], areas=[3428],
         art=["TempleofAhnQiraj", "AhnQiraj"], size=40,
         bosses=["The Prophet Skeram", "Lord Kri", "Princess Yauj", "Vem", "Battleguard Sartura", "Fankriss the Unyielding",
                 "Viscidus", "Princess Huhuran", "Emperor Vek'lor", "Emperor Vek'nilash", "Ouro", "C'Thun"],
         src=WIKI + "Temple_of_Ahn%27Qiraj"),
    dict(id=533, kind="r", name="Naxxramas", lvl=(60, 60), short=["naxx", "naxxramas"], areas=[3456], art=["Naxxramas"],
         zone=1423, size=40, entrance_world=(0, 3133.15, -3730.29),
         bosses=["Anub'Rekhan", "Grand Widow Faerlina", "Maexxna", "Noth the Plaguebringer", "Heigan the Unclean",
                 "Loatheb", "Instructor Razuvious", "Gothik the Harvester", "Highlord Mograine", "Thane Korth'azz",
                 "Lady Blaumeux", "Sir Zeliek", "Patchwerk", "Grobbulus", "Gluth", "Thaddius", "Sapphiron", "Kel'Thuzad"],
         src=WIKI + "Naxxramas_(original)"),
]
# The ghost entrance of Naxxramas in instance_template is empty; its exit
# areatrigger (4055, wago AreaTrigger) is where the raid stands outside.

# Forever-only dungeons: names, sizes, bosses and order come from the Forever
# client's Map / MapDifficulty / DungeonEncounter tables; no public database has their
# creatures or loot, so chances stay unknown ("?") until drops you saw fill
# them. Entrances are unknown ([VERIFY] in game).
# lfg: the client's LFGDungeons row (Loot.Instance asks GetLFGDungeonInfo for it at run time).
# lvl: the start level is the client's (LFGDungeons -> ContentTuning MinLevel, which equals MaxLevel on
# Forever: one number per dungeon); build() takes it from the tables and this hand value is only the
# fallback. The top of the band is not in the client: it comes from Blizzard's dungeon announcement
# (FOREVER_NEWS) or the beta notes, medium confidence (flag m) until the client answers.
# [VERIFY] in game: /run for i=3267,3275 do print(i, GetLFGDungeonInfo(i)) end
FOREVER_NEWS = "https://news.blizzard.com/en-us/article/24301455"
FOREVER = [
    dict(id=3065, lfg=3273, lvl=(13, 18), short=["hot", "thanes", "hallofthanes"],
         src="wago.tools Forever Map 3065, DungeonEncounter (map 3065), LFGDungeons 3273 -> ContentTuning 7000; "
             "max: " + FOREVER_NEWS),
    # ContentTuning 5256 also fills TargetLevelMin/Max with 27 / 27, a level no public source gives [VERIFY].
    dict(id=2999, lfg=3272, lvl=(15, 20), short=["rol", "lordaeron"],
         src="wago.tools Forever Map 2999, DungeonEncounter (map 2999), LFGDungeons 3272 -> ContentTuning 5256; "
             "max: " + FOREVER_NEWS),
    # Max 31 per the 2026-10-01 beta notes (the announcement still says 24-29, some guides 26-33) [VERIFY].
    dict(id=2998, lfg=3274, lvl=(26, 31), short=["exc", "excavation"],
         src="wago.tools Forever Map 2998, DungeonEncounter (map 2998), LFGDungeons 3274 -> ContentTuning 6874; "
             "max: https://www.warcrafttavern.com/forever/news/level-30-content-is-now-available-in-the-wow-forever-beta/"),
    dict(id=2959, lfg=3271, lvl=(28, 33), short=["dal", "dalaran"],
         src="wago.tools Forever Map 2959, DungeonEncounter (map 2959), LFGDungeons 3271 -> ContentTuning 4512; "
             "max: " + FOREVER_NEWS),
    dict(id=2970, lfg=3270, lvl=(35, 40), short=["drowned", "drownedcity"],
         src="wago.tools Forever Map 2970, LFGDungeons 3270 -> ContentTuning 4522; max: " + FOREVER_NEWS),
    # A later range change was reported (Icy Veins, not fetched) [VERIFY].
    dict(id=3039, lfg=3275, lvl=(40, 45), short=["krol", "kroldok"],
         src="wago.tools Forever Map 3039, LFGDungeons 3275 -> ContentTuning 6326; max: " + FOREVER_NEWS),
    dict(id=2994, lfg=3269, lvl=(48, 53), short=["alcaz", "alcazprison"],
         src="wago.tools Forever Map 2994, LFGDungeons 3269 -> ContentTuning 6061; max: " + FOREVER_NEWS),
    dict(id=2974, lfg=3268, lvl=(55, 60), short=["blackmaw", "bmh"],
         src="wago.tools Forever Map 2974, LFGDungeons 3268 -> ContentTuning 4550; max: " + FOREVER_NEWS),
    # The client says 60; the announcement says 58-60. The client wins for the start level [VERIFY].
    dict(id=3001, lfg=3267, lvl=(60, 60), short=["shaper", "shapers", "terrace"],
         src="wago.tools Forever Map 3001, LFGDungeons 3267 -> ContentTuning 7033; max: " + FOREVER_NEWS),
]

# Umbrella words: one word for the wings of one place. Loot.ShortName answers the first wing and the
# list (in this order). A full name with spaces works too ("dire maul" -> diremaul). "dm" stays the
# Deadmines (its usual name); Dire Maul's wings are dme / dmw / dmn.
UMBRELLA = {
    "sm": [1891, 1892, 1893, 1894], "scarlet": [1891, 1892, 1893, 1894], "scarletmonastery": [1891, 1892, 1893, 1894],
    "diremaul": [4291, 4292, 4293],
    "brs": [2291, 2292], "blackrockspire": [2291, 2292], "spire": [2291, 2292],
    # Blackrock Mountain: every instance behind its door (WIKI Blackrock_Mountain).
    "blackrock": [230, 2291, 2292, 409, 469], "blackrockmountain": [230, 2291, 2292, 409, 469], "brm": [230, 2291, 2292, 409, 469],
    "strat": [3291, 3292], "strath": [3291, 3292], "stratholme": [3291, 3292],
}

# Quests tied to instances by hand: qid -> ([instance ids], source); replaces what the rules find. A quest
# is otherwise tied to an instance only by its own zone in the quest log (quest_template.ZoneOrSort = the
# instance's area), else by a giver or turn-in standing inside one; never by where the items it asks
# for drop (generic items such as Runecloth drop in a dozen instances). A line here is a quest about
# one instance but filed under a city or a zone: its objective (CMaNGOS quest_template ReqItemId /
# ReqCreatureOrGOId) comes from that instance only, as its warcraft.wiki.gg page says.
QW = WIKI + "Quest:"
QUEST_INSTANCES = {
    1101: ([47], QW + "The_Crone_of_the_Kraul"),         # Razorflank's Medallion: Charlga Razorflank
    1102: ([47], QW + "A_Vengeful_Fate"),                # Razorflank's Heart: Charlga Razorflank
    1445: ([109], QW + "The_Temple_of_Atal%27Hakkar"),   # Fetishes of Hakkar: the temple's Atal'ai
    1446: ([109], QW + "Jammal%27an_the_Prophet"),       # Head of Jammal'an
    1740: ([48, 33], QW + "The_Orb_of_Soran%27ruk"),     # fragments: Twilight Acolytes (BFD), Shadowfang Darksouls (SFK)
    2418: ([70], QW + "Power_Stones"),                   # Dentrium / An'Alleum stones: Shadowforge in Uldaman
    2768: ([209], QW + "Divino-matic_Rod"),              # Sergeant Bly
    2770: ([209], QW + "Gahz%27rilla"),                  # Gahz'rilla's Electrified Scale
    2846: ([209], QW + "Tiara_of_the_Deep"),             # Hydromancer Velratha
    2841: ([90], QW + "Rig_Wars"),                       # Thermaplugg's Safe Combination
    2928: ([90], QW + "Gyrodrillmatic_Excavationators"), # Robo-mechanical Guts: Gnomeregan's machines
    2929: ([90], QW + "The_Grand_Betrayal"),             # kill Mekgineer Thermaplugg
    6922: ([48], QW + "Baron_Aquanis"),                  # Strange Water Globe: Baron Aquanis
    8183: ([309], QW + "The_Heart_of_Hakkar"),           # Heart of Hakkar
    8232: ([109], QW + "The_Green_Drake"),               # Tooth of Morphaz
    8236: ([109], QW + "The_Azure_Key"),                 # Azure Key: Morphaz
    8253: ([109], QW + "Destroy_Morphaz"),               # Arcane Shard: Morphaz
    8257: ([109], QW + "Blood_of_Morphaz"),              # Blood of Morphaz
    9053: ([109], QW + "A_Better_Ingredient"),           # Putrid Vine: Atal'alarion
    9023: ([309, 509], QW + "The_Perfect_Poison"),       # venom sacs: High Priest Venoxis (ZG), Kurinnaxx (AQ20)
    # Stratholme quests filed under the whole city, on the side where they are done.
    5214: ([3291], QW + "The_Great_Fras_Siabi"),         # Fras Siabi, King's Square (main gate side)
    5243: ([3291], QW + "Houses_of_the_Holy"),           # supply crates, main gate side
    5125: ([3292], QW + "Aurius%27_Reckoning"),          # Aurius at the Baron (service entrance side)
}

# Bosses whose loot is a chest rather than their corpse (gameobject_template name).
CHESTS = {
    "Majordomo Executus": "Cache of the Firelord",     # WIKI Majordomo_Executus: loot in the cache
    "Doom'rel": "Chest of The Seven",                    # WIKI The_Seven: the chest after the fight
    "Highlord Mograine": "Four Horsemen Chest",          # WIKI The_Four_Horsemen
}

# Zones: recommended level bands (https://warcraft.wiki.gg/wiki/Zones_by_level_(original)); UiMap ids
# from the Forever client's UiMap table. Cities have no band. Forever-only zones (flag f) have no
# public level band: unknown.
ZONE_SRC = WIKI + "Zones_by_level_(original)"
ZONES = {
    1429: (1, 10), 1426: (1, 10), 1420: (1, 10), 1411: (1, 10), 1412: (1, 10), 1438: (1, 10),
    1436: (10, 20), 1432: (10, 20), 1421: (10, 20), 1413: (10, 25), 1439: (10, 20), 1433: (15, 25),
    1442: (15, 27), 1440: (18, 30), 1431: (18, 30), 1424: (20, 30), 1437: (20, 30), 1441: (25, 35),
    1416: (30, 40), 1417: (30, 40), 1443: (30, 40), 1434: (30, 45), 1445: (35, 45), 1418: (35, 45),
    1435: (35, 45), 1444: (40, 50), 1425: (40, 50), 1446: (40, 50), 1427: (43, 50), 1447: (45, 55),
    1419: (45, 55), 1449: (48, 55), 1448: (48, 55), 1428: (50, 58), 1422: (51, 58), 1423: (53, 60),
    1452: (53, 60), 1451: (55, 60), 1430: (55, 60), 1450: (None, None),
    1453: (None, None), 1454: (None, None), 1455: (None, None), 1456: (None, None), 1457: (None, None), 1458: (None, None),
}
FOREVER_ZONES = [2482, 2521, 2524, 2548, 2652]   # UiMap rows the Classic client does not have

# Item stat types (item_template.stat_typeN, 1.12) -> codes.
STAT = {0: "mana", 1: "hp", 3: "agi", 4: "str", 5: "int", 6: "spi", 7: "sta"}
RES = [("holy_res", "resholy"), ("fire_res", "resfire"), ("nature_res", "resnature"), ("frost_res", "resfrost"),
       ("shadow_res", "resshadow"), ("arcane_res", "resarcane")]
TRIGGER = {0: "u", 1: "e", 2: "p"}
SCHOOL = {0: "", 1: "holy", 2: "fire", 3: "nature", 4: "frost", 5: "shadow", 6: "arcane"}
ALLIANCE, HORDE = 1 | 4 | 8 | 64, 2 | 16 | 32 | 128


# ---------------------------------------------------------------------------
# Reading the sources
# ---------------------------------------------------------------------------
def load_tables(refresh):
    listing = json.loads(fetch(CMANGOS_LIST, "cmangos_full_db.json", refresh))
    dump = next(f["name"] for f in listing if f["name"].endswith(".sql.gz"))
    pk = CACHE / ("loot_tables_" + dump + ".pkl")
    if pk.exists() and not refresh:
        t = pickle.loads(pk.read_bytes())
        if "conditions" in t and "npc_vendor" in t:
            return dump, t
    sql = gzip.decompress(fetch(CMANGOS_RAW + dump, dump, refresh, binary=True)).decode("utf-8", "replace")
    names = ["creature_template", "creature", "creature_spawn_entry", "creature_loot_template", "reference_loot_template",
             "reference_loot_template_names", "gameobject", "gameobject_template", "gameobject_loot_template",
             "instance_template", "quest_template", "creature_questrelation", "creature_involvedrelation",
             "gameobject_questrelation", "gameobject_involvedrelation", "item_template", "conditions", "npc_vendor"]
    t = {}
    for name in names:
        m = re.search(r"CREATE TABLE `%s` \((.*?)\n\)" % name, sql, re.S)
        cols = re.findall(r"^\s*`(\w+)`", m.group(1), re.M)
        rows = []
        for body in re.findall(r"INSERT INTO `%s` VALUES (.*?);\n" % name, sql, re.S):
            rows.extend(dict(zip(cols, r)) for r in parse_values(body))
        t[name] = rows
    pk.write_bytes(pickle.dumps(t))
    return dump, t


def wago(name, refresh):
    csv.field_size_limit(min(sys.maxsize, 2 ** 31 - 1))
    return list(csv.DictReader(io.StringIO(fetch(WAGO.format(name), "wago_wowf_%s.csv" % name, refresh))))


def num(s, f=int):
    try:
        return f(s)
    except (TypeError, ValueError):
        return f(float(s)) if s not in (None, "", "NULL") else 0


def chance_text(p):
    """Probability 0..1 -> percent with up to 3 significant digits ("12.5", "0.02")."""
    pct = p * 100
    if pct >= 100:
        return "100"
    if pct <= 0:
        return "0"
    digits = max(0, 2 - int(math.floor(math.log10(pct))))
    s = ("%." + str(digits) + "f") % pct
    s = s.rstrip("0").rstrip(".") if "." in s else s
    return s if float(s) > 0 else ("%.3g" % pct)


# ---------------------------------------------------------------------------
# Loot tables -> per-item probability
# ---------------------------------------------------------------------------
class Loot:
    def __init__(self, t):
        # Team conditions (type 6): condition id -> "A" (value1 469, Alliance) / "H" (67, Horde).
        self.team = {}
        for r in t["conditions"]:
            if num(r["type"]) == 6 and num(r["value1"]) in (469, 67):
                self.team[num(r["condition_entry"])] = "A" if num(r["value1"]) == 469 else "H"
        self.ref_rows = collections.defaultdict(list)
        for r in t["reference_loot_template"]:
            self.ref_rows[num(r["entry"])].append(r)
        self.names = {num(r["entry"]): r["name"] for r in t["reference_loot_template_names"]}
        self.world = {e for e, n in self.names.items() if "World Drop" in n}
        self.memo = {}
        self.shared, self.users = self.find_shared(t)

    def refs(self, rows):
        return {-num(r["mincountOrRef"]) for r in rows
                if num(r["mincountOrRef"]) < 0 and (not num(r["condition_id"]) or num(r["condition_id"]) in self.team)}

    def usable(self, r, side):
        """Can a player of `side` ("A" / "H") roll this row? Unconditioned rows: yes; team rows: their
        side only; any other condition: no (not the usual loot)."""
        c = num(r["condition_id"])
        if not c:
            return True
        return side is not None and self.team.get(c) == side

    def find_shared(self, t):
        """The broad shared references (see SHARED_MIN_CREATURES): every reference reached, directly or
        through other references, by the loot of at least that many creature templates. Decided by
        breadth (how many creatures use it), never by the reference's name."""
        reach = {}

        def closure(e, depth=0):
            if e not in reach:
                reach[e] = {e}
                if depth < 7:
                    for x in self.refs(self.ref_rows.get(e, [])):
                        reach[e] = reach[e] | closure(x, depth + 1)
            return reach[e]

        clt = collections.defaultdict(list)
        for r in t["creature_loot_template"]:
            clt[num(r["entry"])].append(r)
        lid_reach = {}
        users = collections.Counter()
        for r in t["creature_template"]:
            lid = num(r["LootId"])
            if not lid:
                continue
            if lid not in lid_reach:
                lid_reach[lid] = set()
                for x in self.refs(clt.get(lid, [])):
                    lid_reach[lid] |= closure(x)
            for x in lid_reach[lid]:
                users[x] += 1
        shared = {e for e, n in users.items() if n >= SHARED_MIN_CREATURES and e not in self.world}
        return shared, users

    def table(self, rows, only_group=0, depth=0, mode="all", side=None):
        """{item: probability} of one loot table (see the module doc). only_group > 0: just that
        group, as a reference row with a groupid rolls it. mode "own": leave the broad shared
        references out; "shared": only what comes through them; "all": everything. side "A" / "H":
        what a player of that faction rolls (team-conditioned rows of that side count)."""
        out = {}

        def add(item, p):
            if p > 0:
                out[item] = 1 - (1 - out.get(item, 0)) * (1 - p)

        groups = collections.defaultdict(list)
        for r in rows:
            if not self.usable(r, side):
                continue    # the other faction's row, or a seasonal / quest-bound drop (conditions)
            g, ch, ref = num(r["groupid"]), num(r["ChanceOrQuestChance"], float), num(r["mincountOrRef"])
            if ref < 0:
                # References are rolled on their own, whatever their group (LootTemplate::AddEntry
                # keeps them out of the groups); their groupid picks the referenced table's group.
                if only_group or ch <= 0 or -ref in self.world or depth > 6:
                    continue
                sub = mode
                if -ref in self.shared:
                    if mode == "own":
                        continue
                    sub = "all"    # inside a shared reference: all of it is shared
                p = min(ch, 100) / 100
                times = max(1, num(r["maxcount"]))
                for item, q in self.ref(-ref, g, depth + 1, sub, side).items():
                    add(item, 1 - (1 - p * q) ** times)
            elif mode == "shared":
                continue           # an item of this table itself is not shared
            elif g == 0:
                if not only_group and ch > 0:
                    add(num(r["item"]), min(ch, 100) / 100)
            elif not only_group or g == only_group:
                groups[g].append(r)
        for rs in groups.values():
            # One roll per group: explicit chances in order, then the rest shared by the equal-chance rows.
            explicit = [r for r in rs if num(r["ChanceOrQuestChance"], float) != 0]
            equal = [r for r in rs if num(r["ChanceOrQuestChance"], float) == 0]
            left = 100.0
            for r in explicit:
                ch = num(r["ChanceOrQuestChance"], float)
                p = min(abs(ch), left)
                left -= p
                if ch > 0:
                    add(num(r["item"]), p / 100)
            if equal and left > 0:
                for r in equal:
                    add(num(r["item"]), left / len(equal) / 100)
        return out

    def ref(self, entry, group=0, depth=0, mode="all", side=None):
        key = (entry, group, mode, side)
        if key not in self.memo:
            self.memo[key] = {}
            self.memo[key] = self.table(self.ref_rows.get(entry, []), group, depth, mode, side)
        return self.memo[key]

    def sided(self, rows, mode="all"):
        """{(item, side): probability} of a table for both factions: side "" when both roll it with
        the same chance (as printed), else one entry per faction that can get it ("A" / "H")."""
        a = self.table(rows, mode=mode, side="A")
        h = self.table(rows, mode=mode, side="H")
        out = {}
        for item in set(a) | set(h):
            pa, ph = a.get(item, 0), h.get(item, 0)
            if pa > 0 and ph > 0 and chance_text(pa) == chance_text(ph):
                out[(item, "")] = max(pa, ph)
                continue
            if pa > 0:
                out[(item, "A")] = pa
            if ph > 0:
                out[(item, "H")] = ph
        return out


# ---------------------------------------------------------------------------
# Maps
# ---------------------------------------------------------------------------
class Zones:
    """World position -> (UiMap id, x, y in thousandths) through the client's UiMapAssignment rectangles."""

    def __init__(self, assign, uimaps):
        self.rects = []
        for r in assign:
            ui = num(r["UiMapID"])
            if num(r["OrderIndex"]) != 0 or ui not in uimaps or num(uimaps[ui]["Type"]) != 3:
                continue
            minx, miny, maxx, maxy = (float(r["Region_0"]), float(r["Region_1"]), float(r["Region_3"]), float(r["Region_4"]))
            self.rects.append((ui, num(r["MapID"]), minx, miny, maxx, maxy))
        self.by_ui = {r[0]: r for r in self.rects}

    def coords(self, ui, x, y):
        _, _, minx, miny, maxx, maxy = self.by_ui[ui]
        mx = (maxy - y) / (maxy - miny)
        my = (maxx - x) / (maxx - minx)
        return int(round(mx * 1000)), int(round(my * 1000))

    def locate(self, cmap, x, y, level=None):
        """The zone of a point. Zone rectangles overlap at their edges, so the point goes to the
        rectangle it lies deepest in (distance to the nearest edge over the rectangle's size),
        preferring a zone whose level band holds the creature's level."""
        best = None
        for ui, m, minx, miny, maxx, maxy in self.rects:
            if m != cmap or not (minx <= x <= maxx and miny <= y <= maxy):
                continue
            depth = min(x - minx, maxx - x) / (maxx - minx) + min(y - miny, maxy - y) / (maxy - miny)
            band = ZONES.get(ui)
            fits = 1 if (level and band and band[0] and band[0] - 3 <= level <= band[1] + 3) else 0
            score = (fits, depth) if level else (0, depth)
            if best is None or score > best[0]:
                best = (score, ui)
        if not best:
            return None
        ui = best[1]
        return (ui,) + self.coords(ui, x, y)


def camps(points):
    """Spawn points (x, y thousandths) -> up to MAX_CAMPS camp centers, biggest camps first."""
    clusters = []
    for x, y in points:
        for c in clusters:
            if abs(c[0] / c[2] - x) <= CAMP_RADIUS and abs(c[1] / c[2] - y) <= CAMP_RADIUS:
                c[0] += x
                c[1] += y
                c[2] += 1
                break
        else:
            clusters.append([x, y, 1])
    clusters.sort(key=lambda c: -c[2])
    return [(int(round(c[0] / c[2])), int(round(c[1] / c[2]))) for c in clusters[:MAX_CAMPS]]


# The nine Classic classes' bits (ChrClasses 1-5, 7-9, 11) in an AllowableClass mask.
CLASS_ALL = 1503


def class_mask(raw):
    """AllowableClass -> the Classic classes' mask, or None when every one of them may use the item
    (-1 / 0 = all; Forever writes 32767 and other wide masks; a negative mask is a two's-complement bit set)."""
    r = num(raw)
    if r in (0, -1):
        return None
    m = r & CLASS_ALL
    return None if m == CLASS_ALL else m


def column(row, *names):
    """The first of `names` the CSV has (wago renames columns between builds)."""
    for n in names:
        if n in row:
            return row[n]
    return None


# The difficulty whose MaxPlayers is an instance's group size: Normal (1) for dungeons; raids 40-player (9)
# or 20-player (148). Forever sets Normal to 5 on every 5-player dungeon (Classic Era keeps 10 there).
SIZE_DIFFICULTIES = {"d": (1,), "r": (9, 148)}
SIZES = (5, 10, 20, 25, 40)


def MapSizes(rows):
    """MapDifficulty rows -> size(map, kind): MaxPlayers of the kind's difficulty, None when unknown."""
    by = {}
    for r in rows:
        m, diff, n = num(column(r, "MapID")), num(column(r, "DifficultyID")), num(column(r, "MaxPlayers"))
        if n in SIZES:
            by[(m, diff)] = n

    def size(m, kind):
        for diff in SIZE_DIFFICULTIES[kind]:
            if (m, diff) in by:
                return by[(m, diff)]
        return None
    return size


def StartLevels(lfg_rows, ct_rows):
    """LFGDungeons -> ContentTuning: level(lfg id) = the client's start level of that dungeon, or None."""
    ct = {}
    for r in ct_rows:
        lv = num(column(r, "MinLevel", "MinLevelSquish"))
        if 1 <= lv <= 60:
            ct[num(r["ID"])] = lv
    lfg = {num(r["ID"]): num(column(r, "ContentTuningID")) for r in lfg_rows}

    def level(i):
        return ct.get(lfg.get(i))
    return level


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
def build(refresh):
    dump, t = load_tables(refresh)
    loot = Loot(t)
    W = {n: wago(n, refresh) for n in ("Map", "MapDifficulty", "LFGDungeons", "ContentTuning", "LoadingScreens",
                                       "DungeonEncounter", "UiMap", "UiMapAssignment", "AreaTable", "ItemSparse")}
    uimaps = {num(r["ID"]): r for r in W["UiMap"]}
    zones = Zones(W["UiMapAssignment"], uimaps)
    fmap = {num(r["ID"]): r for r in W["Map"]}
    map_size = MapSizes(W["MapDifficulty"])
    start_level = StartLevels(W["LFGDungeons"], W["ContentTuning"])
    screens = {num(r["ID"]): r for r in W["LoadingScreens"]}
    fitems = {num(r["ID"]): r for r in W["ItemSparse"]}

    items = {num(r["entry"]): r for r in t["item_template"]}

    def gear(iid):
        it = items.get(iid)
        if not it:
            return False
        cls, inv = num(it["class"]), num(it["InventoryType"])
        q = num(fitems[iid]["OverallQualityID"]) if iid in fitems else num(it["Quality"])
        return cls in (2, 4) and inv > 0 and q >= MIN_QUALITY

    def quality(iid):
        return num(fitems[iid]["OverallQualityID"]) if iid in fitems else num(items[iid]["Quality"])

    ct = {num(r["Entry"]): r for r in t["creature_template"]}
    by_name = collections.defaultdict(list)
    for e, r in ct.items():
        by_name[r["Name"]].append(e)
    clt = collections.defaultdict(list)
    for r in t["creature_loot_template"]:
        clt[num(r["entry"])].append(r)
    golt = collections.defaultdict(list)
    for r in t["gameobject_loot_template"]:
        golt[num(r["entry"])].append(r)
    got = {num(r["entry"]): r for r in t["gameobject_template"]}
    go_by_name = {r["name"]: num(r["entry"]) for r in t["gameobject_template"]}

    # Spawns: creature rows (id 0 = several entries in creature_spawn_entry).
    g2e = collections.defaultdict(list)
    for r in t["creature_spawn_entry"]:
        g2e[r["guid"]].append(num(r["entry"]))
    spawns = collections.defaultdict(list)   # cid -> [(map, x, y)]
    for r in t["creature"]:
        ents = [num(r["id"])] if r["id"] != "0" else g2e[r["guid"]]
        for e in ents:
            spawns[e].append((num(r["map"]), float(r["position_x"]), float(r["position_y"])))
    gospawns = collections.defaultdict(list)
    for r in t["gameobject"]:
        gospawns[num(r["id"])].append((num(r["map"]), float(r["position_x"]), float(r["position_y"])))

    drops_memo = {}

    def drops_of(cid, mode="own"):
        """A creature's own gear drops (mode "own") or what it rolls from broad shared tables ("shared")."""
        key = (cid, mode)
        if key not in drops_memo:
            r = ct.get(cid)
            lid = num(r["LootId"]) if r else 0
            probs = loot.sided(clt.get(lid, []), mode=mode) if lid else {}
            drops_memo[key] = {k: p for k, p in probs.items() if gear(k[0]) and p >= 0.00001}
        return drops_memo[key]

    def chest_drops(name, mode="own"):
        e = go_by_name.get(name)
        if not e:
            sys.exit("chest %r not in gameobject_template" % name)
        lid = num(got[e]["data1"])
        return {k: p for k, p in loot.sided(golt.get(lid, []), mode=mode).items() if gear(k[0])}

    # Drop dicts below are {(item, side): probability}, side "" (both factions) / "A" / "H" (Loot.sided).
    shared_out = collections.defaultdict(dict)   # place (instance id or UiMap id) -> {(item, side): best chance}

    def keep_shared(place, drops):
        best = shared_out[place]
        for i, p in drops.items():
            if p > best.get(i, 0):
                best[i] = p

    def level(cid):
        r = ct[cid]
        lo, hi = num(r["MinLevel"]), num(r["MaxLevel"])
        return str(lo) if lo == hi else "%d-%d" % (lo, hi)

    def mid_level(cid):
        r = ct[cid]
        return (num(r["MinLevel"]) + num(r["MaxLevel"])) // 2

    creatures = {}       # cid -> {where, drops, camps}
    used_items = collections.defaultdict(set)   # item -> {"c<cid>", "q<qid>"}

    def keep_creature(cid, where, drops, camp_list=None):
        c = creatures.setdefault(cid, {"where": where, "drops": {}, "camps": []})
        c["drops"].update(drops)
        if camp_list:
            c["camps"] = camp_list
        for i, _ in drops:
            used_items[i].add("c%d" % cid)

    # --- Instances ---------------------------------------------------------
    inst_out, boss_out, trash_out, short = {}, {}, {}, {}
    inst_maps = collections.defaultdict(list)   # map id -> instance ids (wings)
    area_inst = collections.defaultdict(list)    # AreaTable id -> instance ids
    templ = {num(r["map"]): r for r in t["instance_template"]}
    boss_ids = set()
    wing_boss_pos = collections.defaultdict(list)   # map -> [(x, y, inst id)]
    for d in INSTANCES:
        iid, m = d["id"], d.get("map", d["id"])
        if iid in fmap and m != iid:
            sys.exit("wing id %d collides with a map id" % iid)
        inst_maps[m].append(iid)
        for a in d["areas"]:
            area_inst[a].append(iid)
        bosses = []
        for name in d["bosses"]:
            cands = [e for e in by_name.get(name, []) if any(s[0] == m for s in spawns.get(e, []))]
            if not cands:
                cands = [e for e in by_name.get(name, []) if num(ct[e]["LootId"])]
            if not cands:
                # Summoned by a script (Majordomo, the Ring of Law): not spawned, no corpse loot.
                cands = list(by_name.get(name, []))
            if not cands:
                sys.exit("boss %r of %s not found" % (name, d["name"]))
            cands.sort(key=lambda e: (-bool(num(ct[e]["LootId"])), e))
            cid = cands[0]
            bosses.append(cid)
            boss_ids.add(cid)
            drops = dict(drops_of(cid))
            keep_shared(iid, drops_of(cid, "shared"))
            if name in CHESTS:
                drops.update(chest_drops(CHESTS[name]))
                keep_shared(iid, chest_drops(CHESTS[name], "shared"))
            keep_creature(cid, "i%d" % iid, drops)
            for s in spawns.get(cid, []):
                if s[0] == m:
                    wing_boss_pos[m].append((s[1], s[2], iid))
        # Rare creatures of the instance that the list does not name join the bosses.
        boss_out[iid] = bosses
        tm = templ.get(m, {})
        # Group size: a shared-map hand value, else the client's MapDifficulty, else the hand value; never
        # Map.MaxPlayers or CMaNGOS maxPlayers (the old raid-group cap: 10 for every 5-player dungeon).
        size = d.get("size_shared") or map_size(m, d["kind"]) or d.get("size")
        # Entrance: hand coordinates, else the ghost entrance (where a dead player's spirit goes:
        # at the door), converted through the zone rectangles.
        ex = ey = None
        zone = d.get("zone")
        if d.get("entrance"):
            zone, ex, ey = d["entrance"]
        else:
            if d.get("entrance_world"):
                gm, gx, gy = d["entrance_world"]
            else:
                gm, gx, gy = num(tm.get("ghostEntranceMap")), num(tm.get("ghostEntranceX"), float), num(tm.get("ghostEntranceY"), float)
            if gx or gy:
                loc = zones.locate(gm, gx, gy, d["lvl"][0])
                if loc and (zone is None or zone == loc[0]):
                    zone, ex, ey = loc
                elif loc and zone in zones.by_ui:
                    cx, cy = zones.coords(zone, gx, gy)
                    if 0 <= cx <= 1000 and 0 <= cy <= 1000:
                        ex, ey = cx, cy
        ls = screens.get(num(fmap.get(m, {}).get("LoadingScreenID")))
        ls_file = ls and (num(ls["NarrowScreenFileDataID"]) or num(ls["MainImageFileDataID"])) or 0
        inst_out[iid] = dict(kind=d["kind"], name=d["name"], lvl=d["lvl"], enter=num(tm.get("levelMin")) or None,
                             size=size, zone=zone, ex=ex, ey=ey, map=m, flags="", short=d["short"], art=d["art"],
                             ls=ls_file, src=d["src"], lfg=d.get("lfg"))
        for w in d["short"]:
            if w in short:
                sys.exit("short name %r used twice" % w)
            short[w] = iid

    spawn_wing = {}
    for m, iids in inst_maps.items():
        for iid in iids:
            for cid in boss_out[iid]:
                spawn_wing[cid] = iid
    # Trash: every other creature spawned in the instance with gear drops; wings by the nearest boss.
    for m, iids in inst_maps.items():
        per = collections.defaultdict(set)
        for cid, ss in spawns.items():
            if cid in boss_ids or cid not in ct:
                continue
            pts = [(x, y) for (sm, x, y) in ss if sm == m]
            if not pts:
                continue
            if len(iids) == 1:
                wing = iids[0]
            else:
                votes = collections.Counter()
                for x, y in pts:
                    near = min(wing_boss_pos[m], key=lambda b: (b[0] - x) ** 2 + (b[1] - y) ** 2)
                    votes[near[2]] += 1
                wing = votes.most_common(1)[0][0]
            spawn_wing[cid] = wing
            keep_shared(wing, drops_of(cid, "shared"))
            drops = drops_of(cid)
            if not drops:
                continue
            rank = num(ct[cid]["Rank"])
            if rank in (2, 4):
                boss_out[wing].append("r%d" % cid)     # a rare of the instance: shown with the bosses
                boss_ids.add(cid)
            else:
                per[wing].add(cid)
            keep_creature(cid, "i%d" % wing, drops)
        for iid in iids:
            trash_out[iid] = sorted(per[iid])

    # Forever-only dungeons from the client tables.
    enc = collections.defaultdict(list)
    for r in W["DungeonEncounter"]:
        enc[num(r["MapID"])].append(r)
    for d in FOREVER:
        m = d["id"]
        row = fmap[m]
        ls = screens.get(num(row["LoadingScreenID"]))
        ls_file = ls and (num(ls["NarrowScreenFileDataID"]) or num(ls["MainImageFileDataID"])) or 0
        name = row["MapName_lang"]
        lo, hi = d["lvl"]
        lo = start_level(d["lfg"]) or lo
        inst_out[m] = dict(kind="d", name=name, lvl=(lo, max(lo, hi)), enter=None, size=map_size(m, "d"),
                           zone=None, ex=None, ey=None, map=m, flags="fm", short=d["short"],
                           art=[re.sub(r"[^A-Za-z]", "", name)], ls=ls_file, src=d["src"], lfg=d["lfg"])
        es = sorted(enc[m], key=lambda r: (num(r["OrderIndex"]), num(r["ID"])))
        boss_out[m] = ["e%s=%s" % (r["ID"], r["Name_lang"]) for r in es]
        trash_out[m] = []
        for w in d["short"]:
            if w in short:
                sys.exit("short name %r used twice" % w)
            short[w] = m

    # --- Open world: rares and mobs ------------------------------------------
    rare_out = collections.defaultdict(list)
    mob_out = collections.defaultdict(list)
    for cid, r in ct.items():
        if cid in creatures:
            continue
        ss = [s for s in spawns.get(cid, []) if s[0] in (0, 1)]
        if not ss:
            continue
        rank = num(r["Rank"])
        drops = drops_of(cid)
        is_rare = rank in (2, 4)
        if not is_rare:
            drops = {k: p for k, p in drops.items()
                     if quality(k[0]) >= MOB_MIN_QUALITY or p * 100 >= MOB_MIN_GREEN_CHANCE}
            if not drops:
                continue
        lvl = mid_level(cid)
        per_zone = collections.defaultdict(list)
        for sm, x, y in ss:
            loc = zones.locate(sm, x, y, lvl)
            if loc:
                per_zone[loc[0]].append(loc[1:])
        if not per_zone:
            continue
        zone = max(per_zone, key=lambda z: len(per_zone[z]))
        keep_creature(cid, "z%d" % zone, drops, camps(per_zone[zone]))
        keep_shared(zone, drops_of(cid, "shared"))
        (rare_out if is_rare else mob_out)[zone].append(cid)

    # --- Quests ------------------------------------------------------------
    givers = collections.defaultdict(list)
    for r in t["creature_questrelation"]:
        givers[num(r["quest"])].append("c%d" % num(r["id"]))
    for r in t["gameobject_questrelation"]:
        givers[num(r["quest"])].append("o%d" % num(r["id"]))
    enders = collections.defaultdict(list)
    for r in t["creature_involvedrelation"]:
        enders[num(r["quest"])].append("c%d" % num(r["id"]))
    for r in t["gameobject_involvedrelation"]:
        enders[num(r["quest"])].append("o%d" % num(r["id"]))
    starts_item = {num(r["startquest"]): num(r["entry"]) for r in t["item_template"] if num(r["startquest"])}
    # Which instance a creature stands in, and what it drops there (quest items included),
    # for quests that send you there.
    cre_inst = dict(spawn_wing)
    item_inst = collections.defaultdict(set)
    for cid, wing in spawn_wing.items():
        lid = num(ct[cid]["LootId"])
        for r in clt.get(lid, []):
            if num(r["mincountOrRef"]) > 0:
                item_inst[num(r["item"])].add(wing)
    # The zone of every Classic area (AreaTable parent chain) -> UiMap.
    areas = {num(r["ID"]): r for r in W["AreaTable"]}
    area_ui = {}
    for r in W["UiMapAssignment"]:
        if num(r["OrderIndex"]) == 0 and num(r["AreaID"]) and num(r["UiMapID"]) in zones.by_ui:
            area_ui.setdefault(num(r["AreaID"]), num(r["UiMapID"]))

    def zone_of_area(a):
        seen = 0
        while a and seen < 5:
            if a in area_ui:
                return area_ui[a]
            a = num(areas.get(a, {}).get("ParentAreaID"))
            seen += 1
        return None

    def inside_of(ref):
        """The instance (wing) a quest giver / turn-in stands in, or None."""
        n = int(ref[1:])
        if ref[0] == "c":
            return spawn_wing.get(n)
        for sm, x, y in gospawns.get(n, []):
            if sm in inst_maps:
                iids = inst_maps[sm]
                if len(iids) == 1:
                    return iids[0]
                return min(wing_boss_pos[sm], key=lambda b: (b[0] - x) ** 2 + (b[1] - y) ** 2)[2]
        return None

    def place(ref):
        kind, n = ref[0], int(ref[1:])
        pts = spawns.get(n, []) if kind == "c" else gospawns.get(n, [])
        for sm, x, y in pts:
            if sm in (0, 1):
                loc = zones.locate(sm, x, y)
                if loc:
                    return "%s@%d:%d,%d" % ((ref,) + loc)
        return ref

    # Quest chains: the step before each quest (PrevQuestId > 0 = must be done first; a quest
    # another names as NextQuestInChain otherwise).
    qrow = {num(q["entry"]): q for q in t["quest_template"]}
    prev_step = {}
    for q in t["quest_template"]:
        nxt = num(q["NextQuestInChain"])
        if nxt > 0 and nxt not in prev_step:
            prev_step[nxt] = num(q["entry"])
    for q in t["quest_template"]:
        pq = num(q["PrevQuestId"])
        if pq > 0:
            prev_step[num(q["entry"])] = pq

    def chain_of(qid):
        steps, seen, cur = [], {qid}, prev_step.get(qid)
        while cur and cur in qrow and cur not in seen and len(steps) < 12:
            seen.add(cur)
            g = givers.get(cur, [])
            gp = place(g[0]) if g else ""
            name = esc(qrow[cur]["Title"]).replace("~", "-").replace(";", ",")
            steps.append("%d~%s~%d~%s" % (cur, name, num(qrow[cur]["QuestLevel"]), gp))
            cur = prev_step.get(cur)
        return ";".join(reversed(steps))

    quest_out = {}
    iquest = collections.defaultdict(list)
    zquest = collections.defaultdict(list)
    for q in t["quest_template"]:
        qid = num(q["entry"])
        choice = [num(q["RewChoiceItemId%d" % i]) for i in range(1, 7) if num(q["RewChoiceItemId%d" % i])]
        reward = [num(q["RewItemId%d" % i]) for i in range(1, 5) if num(q["RewItemId%d" % i])]
        if not any(gear(i) for i in choice + reward):
            continue
        choice = [i for i in choice if i in items]
        reward = [i for i in reward if i in items]
        # The instance (see QUEST_INSTANCES): the quest's own zone in the quest log when that is an
        # instance, a giver or turn-in standing inside one, or the hand list. Where the items it asks
        # for drop never adds an instance (generic items drop in many); targets only pick the wings
        # of an instance the quest already names.
        where = []
        zs = num(q["ZoneOrSort"])
        if zs > 0 and zs in area_inst:
            where = list(area_inst[zs])
        if len(where) > 1:
            targets = set()
            for k in range(1, 5):
                c = num(q["ReqCreatureOrGOId%d" % k])
                if c > 0 and c in cre_inst:
                    targets.add(cre_inst[c])
                ri = num(q["ReqItemId%d" % k])
                if ri in item_inst:
                    targets |= item_inst[ri]
            if targets & set(where):
                where = [w for w in where if w in targets]
        if not where:
            for ref in givers.get(qid, []) + enders.get(qid, []):
                inside = inside_of(ref)
                if inside and inside not in where:
                    where.append(inside)
        if qid in QUEST_INSTANCES:
            where = list(QUEST_INSTANCES[qid][0])
        where.sort()
        zone = None
        if not where and zs > 0:
            zone = zone_of_area(zs)
        g = givers.get(qid, [])
        giver = place(g[0]) if g else ("i%d" % starts_item[qid] if qid in starts_item else "")
        e = enders.get(qid, [])
        turnin = place(e[0]) if e else ""
        if not where and zone is None and giver and "@" in giver:
            zone = int(giver.split("@")[1].split(":")[0])
        races = num(q["RequiredRaces"])
        side = "A" if races and not races & HORDE else "H" if races and not races & ALLIANCE else ""
        quest_out[qid] = dict(name=q["Title"], level=num(q["QuestLevel"]), min=num(q["MinLevel"]), giver=giver,
                              turnin=turnin, where=where, zone=zone, choice=choice, reward=reward, side=side,
                              classes=num(q["RequiredClasses"]), chain=chain_of(qid))
        for w in where:
            iquest[w].append(qid)
        if zone:
            zquest[zone].append(qid)
        # Every reward gets a row (a potion beside the gear choices too): the quest lists them all.
        for i in choice + reward:
            used_items[i].add("q%d" % qid)

    # Quest givers and turn-ins get a creature row (name, level, display; where they stand).
    for q in quest_out.values():
        for ref in (q["giver"], q["turnin"]):
            m = re.match(r"^c(\d+)(?:@(\d+):(\d+),(\d+))?$", ref or "")
            if not m or int(m.group(1)) in creatures or int(m.group(1)) not in ct:
                continue
            cid = int(m.group(1))
            if m.group(2):
                keep_creature(cid, "z" + m.group(2), {}, [(int(m.group(3)), int(m.group(4)))])
            else:
                keep_creature(cid, "i%d" % spawn_wing[cid] if cid in spawn_wing else "", {})

    # --- Vendors ----------------------------------------------------------------
    # Gear (quality >= 2) a vendor in the open world sells: a creature row for the vendor (where it
    # stands) and a "v<cid>" source on the item.
    vendors = 0
    for r in t["npc_vendor"]:
        i, cid = num(r["item"]), num(r["entry"])
        if not gear(i) or cid not in ct:
            continue
        if cid not in creatures:
            pts = collections.defaultdict(list)
            for sm, x, y in spawns.get(cid, []):
                if sm in (0, 1):
                    loc = zones.locate(sm, x, y)
                    if loc:
                        pts[loc[0]].append(loc[1:])
            if not pts:
                continue
            zone = max(pts, key=lambda z: len(pts[z]))
            keep_creature(cid, "z%d" % zone, {}, camps(pts[zone]))
            vendors += 1
        used_items[i].add("v%d" % cid)

    # --- Random world drops ------------------------------------------------------
    world_out = {}   # item -> [lo, hi, sides]
    for e in sorted(loot.world):
        m = re.search(r"NPC Levels:?\s*~?(\d+)(?:\s*-\s*(\d+))?", loot.names.get(e, ""))
        if not m:
            continue
        lo, hi = int(m.group(1)), int(m.group(2) or m.group(1))
        for (i, side), pr in loot.sided(loot.ref_rows.get(e, [])).items():
            if not gear(i) or pr <= 0:
                continue
            w = world_out.setdefault(i, [lo, hi, set()])
            w[0], w[1] = min(w[0], lo), max(w[1], hi)
            w[2].add(side)

    # --- Shared drops per place ---------------------------------------------
    # An item some creature of the place drops as its own loot is listed there, not again as shared.
    own_at = collections.defaultdict(set)
    for cid, c in creatures.items():
        own_at[c["where"]] |= {i for i, _ in c["drops"]}
    for place, drops in list(shared_out.items()):
        key = ("i%d" if place in inst_out else "z%d") % place
        drops = {k: p for k, p in drops.items() if k[0] not in own_at[key]}
        if place not in inst_out and place not in ZONES and place not in FOREVER_ZONES:
            drops = {}
        shared_out[place] = drops
        for i, _ in drops:
            used_items[i].add("s%d" % place)
    for w, ids in UMBRELLA.items():
        if w in short:
            sys.exit("umbrella word %r is also a short name" % w)
        for i in ids:
            if i not in inst_out:
                sys.exit("umbrella word %r: no instance %d" % (w, i))

    # --- Items -------------------------------------------------------------
    item_out = {}
    for iid, srcs in used_items.items():
        it = items[iid]
        f = fitems.get(iid)
        name = f["Display_lang"] if f and f["Display_lang"] else it["name"]
        q = quality(iid)
        req = num(f["RequiredLevel"]) if f else num(it["RequiredLevel"])
        stats = []
        for k in range(1, 11):
            st, v = num(it["stat_type%d" % k]), num(it["stat_value%d" % k])
            if v and st in STAT:
                stats.append("%s %d" % (STAT[st], v))
        if num(it["armor"]):
            stats.append("arm %d" % num(it["armor"]))
        for col, code in RES:
            if num(it[col]):
                stats.append("%s %d" % (code, num(it[col])))
        if num(it["block"]):
            stats.append("block %d" % num(it["block"]))
        for k in range(1, 6):
            sp, trig = num(it["spellid_%d" % k]), num(it["spelltrigger_%d" % k])
            if sp > 0 and trig in TRIGGER:
                stats.append("%s%d" % (TRIGGER[trig], sp))
        dmg = ""
        if num(it["dmg_max1"], float):
            dmg = "%d-%d" % (num(it["dmg_min1"], float), num(it["dmg_max1"], float))
            for k in range(2, 6):
                if num(it["dmg_max%d" % k], float):
                    dmg += "/%d-%d:%s" % (num(it["dmg_min%d" % k], float), num(it["dmg_max%d" % k], float),
                                         SCHOOL.get(num(it["dmg_type%d" % k]), ""))
        speed = num(it["delay"]) if num(it["class"]) == 2 else 0
        src = ",".join(sorted(srcs, key=lambda s: (s[0], int(s[1:]))))
        item_out[iid] = [name, q, req, num(it["InventoryType"]), "%d.%d" % (num(it["class"]), num(it["subclass"])),
                         " ".join(stats), dmg, speed or "", num(it["itemset"]) or "", src]
        mask = class_mask(f["AllowableClass"] if f and f["AllowableClass"] != "" else it["AllowableClass"])
        if mask is not None:
            item_out[iid].append(mask)

    # --- Zones ---------------------------------------------------------------
    zone_out = {}
    for ui, band in ZONES.items():
        zone_out[ui] = [uimaps[ui]["Name_lang"], band[0], band[1], num(zones.by_ui[ui][1]) if ui in zones.by_ui else "", ""]
    for ui in FOREVER_ZONES:
        if ui in uimaps:
            zone_out[ui] = [uimaps[ui]["Name_lang"], None, None, "", "f"]

    world = {}
    for i, (lo, hi, sides) in world_out.items():
        side = "" if ("" in sides or sides >= {"A", "H"}) else next(iter(sides))
        world[i] = (lo, hi, side)
    return dict(dump=dump, inst=inst_out, boss=boss_out, trash=trash_out, iquest=iquest, zone=zone_out, shared=shared_out,
                world=world,
                rare=rare_out, mob=mob_out, zquest=zquest, creatures=creatures, quests=quest_out, items=item_out,
                short=short, ct=ct, level=level)


# ---------------------------------------------------------------------------
# Writing
# ---------------------------------------------------------------------------
def esc(s):
    return str(s).replace("\t", " ").replace("\n", " ").replace("|", "/")


def field(v):
    return "" if v is None else str(v)


def long_str(s):
    """A Lua long string that cannot end early."""
    level = 0
    while ("]" + "=" * level + "]") in s:
        level += 1
    eq = "=" * level
    return "[" + eq + "[\n" + s + "]" + eq + "]"   # Lua drops the first newline after [[


def drop_text(drops):
    """{(item, side): p} -> "item:chance[:side],..." best chance first."""
    rows = sorted(drops.items(), key=lambda t: (-t[1], t[0][0], t[0][1]))
    return ",".join("%d:%s%s" % (i, chance_text(p), ":" + s if s else "") for (i, s), p in rows)


def write(b):
    today = datetime.date.today().isoformat()
    out = [
        "-- Generated by tools/gen_loot.py. Do not edit by hand: change the generator's",
        "-- hand tables or re-run it (see docs/DATA.md; the format is described there and",
        "-- at the top of the generator).",
        "-- Generated %s from CMaNGOS Classic DB %s (https://github.com/cmangos/classic-db)" % (today, b["dump"]),
        "-- and the WoW Forever client's DB2 tables (https://wago.tools/db2/<table>?product=wowf).",
        "-- Drop chances are Classic's. Plain strings only: Loot.lua decodes what it needs.",
        "local ADDON_NAME, ns = ...",
        "local D = {}",
        "ns.LOOT_DATA = D",
        "D.v = %d" % DATA_VERSION,
        "D.generated = %s" % lua_str(today),
        "D.source = %s" % lua_str("CMaNGOS Classic DB " + b["dump"] + "; WoW Forever client DB2 (wago.tools wowf)"),
        "D.itemClasses = true",
    ]

    def small(name, rows):
        out.append("D.%s = {" % name)
        for k in sorted(rows):
            out.append("    [%d] = %s," % (k, lua_str(rows[k])))
        out.append("}")

    inst = {}
    for iid, d in b["inst"].items():
        ent = "" if d["ex"] is None else "%d,%d" % (d["ex"], d["ey"])
        inst[iid] = "|".join([d["kind"], esc(d["name"]), field(d["lvl"][0]), field(d["lvl"][1]), field(d["enter"]),
                              field(d["size"]), field(d["zone"]), ent, str(d["map"]), d["flags"], ",".join(d["short"]),
                              ",".join(d["art"]), field(d["ls"] or ""), field(d.get("lfg"))])
    small("inst", inst)
    small("boss", {k: ",".join(str(x) for x in v) for k, v in b["boss"].items()})
    small("trash", {k: ",".join(str(x) for x in v) for k, v in b["trash"].items() if v})
    small("iquest", {k: ",".join(str(x) for x in sorted(set(v))) for k, v in b["iquest"].items() if v})
    small("zone", {k: "|".join([esc(v[0]), field(v[1]), field(v[2]), field(v[3]), v[4]]) for k, v in b["zone"].items()})
    small("rare", {k: ",".join(str(x) for x in sorted(v)) for k, v in b["rare"].items()})
    small("mob", {k: ",".join(str(x) for x in sorted(v)) for k, v in b["mob"].items()})
    small("zquest", {k: ",".join(str(x) for x in sorted(set(v))) for k, v in b["zquest"].items()})
    out.append("D.short = { " + ", ".join("[%s] = %d" % (lua_str(w), i) for w, i in sorted(b["short"].items())) + " }")
    out.append("D.group = { " + ", ".join("[%s] = %s" % (lua_str(w), lua_str(",".join(map(str, ids))))
                                          for w, ids in sorted(UMBRELLA.items())) + " }")
    small("shared", {k: drop_text(v) for k, v in b["shared"].items() if v})
    out.append("D.world = " + lua_str("," + "".join("%d:%d-%d%s," % (i, lo, hi, ":" + sd if sd else "")
                                                 for i, (lo, hi, sd) in sorted(b["world"].items()))))

    def buckets(name, rows):
        bk = collections.defaultdict(list)
        for k in sorted(rows):
            bk[k // BUCKET].append(str(k) + "\t" + rows[k])
        out.append("D.%s = {" % name)
        for n in sorted(bk):
            out.append("[%d] = %s," % (n, long_str("\n" + "\n".join(bk[n]) + "\n")))
        out.append("}")

    ct, cre = b["ct"], {}
    for cid, c in b["creatures"].items():
        r = ct[cid]
        drops = drop_text(c["drops"])
        cmp = ";".join("%d,%d" % p for p in c["camps"])
        cre[cid] = "\t".join([esc(r["Name"]), b["level"](cid), str(num(r["ModelId1"])), str(num(r["Rank"])), c["where"],
                              drops, cmp])
    buckets("cre", cre)
    qs = {}
    for qid, q in b["quests"].items():
        where = ",".join("i%d" % w for w in q["where"]) or ("z%d" % q["zone"] if q["zone"] else "")
        qs[qid] = "\t".join([esc(q["name"]), str(q["level"]), str(q["min"]), q["giver"], q["turnin"], where,
                             ",".join(map(str, q["choice"])), ",".join(map(str, q["reward"])), q["side"], str(q["classes"]), q["chain"]])
    buckets("quest", qs)
    buckets("item", {iid: "\t".join(esc(field(x)) for x in row) for iid, row in b["items"].items()})
    OUT.write_text("\n".join(out) + "\n", encoding="utf-8", newline="\n")
    size = OUT.stat().st_size
    print("wrote %s: %.2f MB; %d instances, %d creatures, %d quests, %d items, %d world drops" % (
        OUT.name, size / 1e6, len(b["inst"]), len(cre), len(qs), len(b["items"]), len(b["world"])))


def main():
    write(build("--refresh" in sys.argv))


if __name__ == "__main__":
    main()
