# Data that goes stale

Some data is copied from the game's databases and can go out of date (content patches, Forever
changes, a wrong value reported in game). **To update the data (all of it or one
entry), check each entry below**, refresh it from its source, run `python tests/run.py`, and note
the date in the CHANGELOG.

| Data | Where | Source online | How to refresh |
|---|---|---|---|
| Gear enhancements: enchants, armor kits, shield spikes, counterweights, spurs, scopes, stones, oils; their recipes (skill, reagents, tools, where learned) and how each reagent is made | `EnhanceData.lua` (generated, never edit by hand) | Wowhead Classic profession lists `https://www.wowhead.com/classic/spells/professions/<enchanting\|leatherworking\|blacksmithing\|engineering\|mining\|tailoring>` and tooltips `https://nether.wowhead.com/classic/tooltip/spell/<id>` / `.../item/<id>` | `python tools/gen_enhancements.py --refresh` (plain run reuses `tools/cache/`). Check the "skip" lines it prints. |
| Profession recipes for the leveling planner: difficulty colors, skill-ups, reagents, trainer cost, patterns (item, source, vendor price), tools; item vendor prices and auction averages | `ProfessionData.lua` (generated, never edit by hand) | Wowhead Classic `https://www.wowhead.com/classic/spells/professions/<name>` (`secondary-skills/cooking`, `secondary-skills/first-aid`), `.../items/recipes/<name>`, spell tooltips | `python tools/gen_professions.py --refresh` (plain run reuses `tools/cache/`); corrected from the Forever client tables (see below). Auction averages are Classic Era's. |
| Training ranks (character level per rank, secondary-skill books and quests), specialization recipes, cooldown recipes (transmutes, Mooncloth), recipes learned at 1 that Wowhead lists at their yellow skill | `RANK_LEVEL`, `RANK_NOTES`, `SPEC_RULES`, `COOLDOWN`, `FROM_START` in `tools/gen_professions.py` (hand lists); yields come from `makes_of` (Wowhead's `[id, min, max]` averaged, never below 1) | Wowhead Classic trainer / quest pages | Edit the lists, re-run the generator. |
| Vendor-sold reagents and how raw materials are gathered | `VENDOR_ITEMS`, `GATHER_PATTERNS` in `tools/gen_enhancements.py` (hand lists). **`VENDOR_ITEMS` is the only source of a vendor price**: Wowhead's `buyprice` is set on herbs, leathers and raid materials no NPC sells. A recipe pattern gets a price only when Wowhead lists a vendor as its source. | Item pages `https://www.wowhead.com/classic/item=<id>` ("Sold by" / "Gathered from") | Edit the lists, re-run the generator. |
| New kinds of gear improvement (e.g. a new "Scope"-like item, arcanums, shoulder enchants from reputation) | `ITEM_PATTERNS` in `tools/gen_enhancements.py`; reputation / quest enchants are not covered yet | Wowhead Classic | Add a pattern (and slot rule in `slots_for_item`), re-run. |
| Notable enemy auras (big cooldowns, crowd control) by spell ID | `NOTABLE` in `Core.lua` | `https://www.wowhead.com/classic/spell=<id>` | Check IDs still exist / names match; add new ones. |
| Class key spells (range readout) | `CLASS_KEY_SPELLS` in `Core.lua` | `https://www.wowhead.com/classic/spell=<id>` (range) | Check IDs and ranges. |
| Range-probe items, duel interact range by race | `ns.ITEM_PROBES`, `INTERACT_DUEL_RANGE` in `Core.lua` | Wowhead Classic item pages (range in the tooltip) | Check each ID and its range. |
| Capital city map IDs (census: allies only counted there) | `CAPITALS` in `Census.lua` | UiMap IDs: `https://wago.tools/db2/UiMap` (Classic Era build) | Check the six IDs. |
| Auction mail subjects (English: "Outbid", "Auction expired", "Auction cancelled", "Auction successful") | `Economy.DescribeMail` in `Economy.lua` | The game's GlobalStrings (`AUCTION_OUTBID_MAIL_SUBJECT`, `AUCTION_EXPIRED_MAIL_SUBJECT`, ...): `https://www.townlong-yak.com/framexml/live/GlobalStrings.lua` | Prefer the GlobalStrings when present; check the English text. |
| Minimum auction deposit per listing (WoW Forever 1 silver, Classic Era 1 copper) | `Desk.MIN_DEPOSIT_FOREVER` / `Desk.MIN_DEPOSIT` in `AuctionDesk.lua` (`Desk.MinDeposit()`) | None: seen on the deposits the game charged | After a game patch: `/talod probe`, line "deposit:" (the lowest deposit charged on your posts); change the constant if it differs |
| Weapon and armor types each class can ever use (Classic 1.12; WoW Forever adds druid polearms and rogue one-handed axes) | `CLASS_WEAPONS` / `CLASS_ARMOR` / `FOREVER_WEAPONS` in `Market.lua` (`Junk.ClassCanUse`) | Warcraft Tavern, WoW Forever weapon skill trainers (warcrafttavern.com/forever/guides/weapon-trainers/) | After a class or weapon-skill change in a patch: compare with the trainer pages and update the tables |
| Zone fishing levels, where each goal fish is caught, goal item / quest IDs, Classic UiMap → area; day/night and seasonal fish, Extravaganza schedule | `FishingData.lua` (generated, never edit by hand) | CMaNGOS Classic DB `https://github.com/cmangos/classic-db` (`skill_fishing_base_level`, fishing / reference loot, items, quests, `game_event`); wago.tools Forever (`wowf`) `AreaTable`, `UiMapAssignment`; warcraft.wiki.gg fish pages | `python tools/gen_fishing.py --refresh`; the hand lists in the generator carry their sources. Forever may differ (get-away rule, event schedule). |
| Loot: which creature drops which gear and its Classic chance (bosses, trash, rares, world mobs with blue+ or 2 %+ green drops), creature levels and display ids, rare / mob camps, quests that reward gear (giver, turn-in, rewards, side), instance boss lists (creature ids), entrances (ghost entrance), instance and Classic item rows (name, quality, required level, slot, armor / weapon type, stats, damage, speed, set: the fallback before the client has an item) | `LootData.lua` (generated by `tools/gen_loot.py`, never edit by hand; format at the top of the generator) | CMaNGOS Classic DB `https://github.com/cmangos/classic-db` (`creature_template`, `creature`, `creature_spawn_entry`, `creature_loot_template`, `reference_loot_template(_names)`, `gameobject(_template)`, `gameobject_loot_template`, `instance_template`, `quest_template`, quest relations, `item_template`, `conditions`, `npc_vendor`); loot-table rules: cmangos/mangos-classic `LootMgr.cpp`. Broad shared references (used by 8 or more creature templates, `SHARED_MIN_CREATURES`: an instance's zone-wide drops, the world bosses' random blues and greens) are decided by breadth, not by name, and listed per place (`D.shared`, kind `shared`), never in a boss's own drops. Random world drops (references named "World Drop") are left out of every mob; their gear (quality 2+) is listed once in `D.world` with the mob level band of its tables (item detail "Random world drop"). Team conditions (`conditions` type 6: 469 Alliance, 67 Horde) are kept as a side tag (`item:chance:A` / `:H`) with each faction's own chance (equal-chance groups count the rows that faction rolls); the page shows your faction's rows, both for a Horde paladin / Alliance shaman (WoW Forever) or an unknown faction, and "Both factions" on request; other conditions (holidays, quests, skills, PvP rank) are left out. Vendors: gear (quality 2+) sold by an open-world vendor (`npc_vendor`) is a `v<cid>` source with the vendor's creature row; vendor reputation / rank conditions are not checked. Quests are tied to an instance by their own quest-log zone (`ZoneOrSort`), else a giver / turn-in inside it, else `QUEST_INSTANCES`; never by where the items they ask for drop. Quest chains (the earlier steps of a gear quest, up to 12): `quest_template.PrevQuestId` > 0, else the quest whose `NextQuestInChain` names it; each step's giver from the quest relations. A quest's status (done, in your log, ready to turn in, available, locked) is read from the client's quest log at run time, never generated | `python tools/gen_loot.py --refresh` (plain run reuses `tools/cache/`). It stops on a boss name it cannot find. Forever may differ: the page labels chances "Classic", and the client's own item data wins at run time. |
| Loot from the Forever client: instance names, sizes, loading-screen art (file ids), the Forever-only dungeons and their bosses in order, zone map rectangles (spawn and entrance coordinates), zone names, Forever item names / quality / required level | `LootData.lua` (`tools/gen_loot.py`) | wago.tools Forever (`wowf`): `Map`, `LoadingScreens`, `DungeonEncounter`, `UiMap`, `UiMapAssignment`, `AreaTable`, `ItemSparse`; the group-finder dungeon ids from `LFGDungeons` (hand-copied into `INSTANCES` as `lfg`; `Loot.Instance` asks `GetLFGDungeonInfo` for the level band and size on Forever, generated band as fallback) (`https://wago.tools/db2/<table>/csv?product=wowf`) | Same command. The Forever client has no Encounter Journal tables (wago lists none), so creature ids, levels, loot and entrances of the Forever-only dungeons are unknown: chances `?` until drops you saw fill them. |
| Loot hand tables: Classic instances (recommended level band, size, short names for commands, boss names in order, the wing of each boss, AreaTable ids quests use, Dungeon Journal art names, entrance of the wings), bosses whose loot is a chest (`CHESTS`), zone level bands (`ZONES`), Forever-only dungeons kept (`FOREVER`), umbrella command words for the wings of one place (`UMBRELLA`: sm, diremaul, brs, blackrock, strat), quests tied to instances by hand (`QUEST_INSTANCES`) | `INSTANCES`, `CHESTS`, `ZONES`, `FOREVER_ZONES`, `FOREVER`, `UMBRELLA`, `QUEST_INSTANCES` in `tools/gen_loot.py` | Each instance line names its warcraft.wiki.gg page (`https://warcraft.wiki.gg/wiki/<instance>`: level range, bosses; Stratholme's two sides from its page, the service entrance from CMaNGOS `areatrigger_teleport` 2221); each `QUEST_INSTANCES` line names its `https://warcraft.wiki.gg/wiki/Quest:<title>` page; zone bands `https://warcraft.wiki.gg/wiki/Zones_by_level_(original)`; Forever lines name their wago table rows; art names are checked in game (`/talod probe`, `GetFileIDFromPath`) | Edit the lists, re-run the generator. |
| Fishing gear (pole / hat / boots bonus, required skill and level) and lures (bonus, minutes, skill) | `GEAR`, `LURES` in `FishingGear.lua` | `https://nether.wowhead.com/classic/tooltip/item/<id>` | Check each ID's fishing bonus and requirements; add new items. |
| Lure enchant ID → bonus | `Fishing.LURE_BONUS` in `Fishing.lua` | `https://wago.tools/db2/SpellItemEnchantment` (Classic Era) | Check 263 / 264 / 265 / 266 / 2603. |
| Fishing pool names (English) | `POOL_NAMES`, `POOL_PATTERNS` in `FishingGear.lua` | `https://www.wowhead.com/classic/objects/fishing-pools` | Compare names; other languages get no pool tag. |
| Sell junk: Miscellaneous › Junk items a quest asks for (gray or white, with a vendor price) | `Junk.QUEST_IDS` in `Market.lua`, between `-- BEGIN junk-quest-items` and `-- END junk-quest-items` (generated by `tools/gen_junk_keep.py`, never edit by hand) | CMaNGOS Classic DB `https://github.com/cmangos/classic-db` (`item_template` class / subclass / quality / SellPrice, `quest_template` `ReqItemId1-4`, `ReqSourceId1-4`) | `python tools/gen_junk_keep.py` (reuses `tools/cache/`; `--refresh` fetches again, `--check` only compares). Forever may file items differently [VERIFY]. |
| Sell junk: items never sold by id (Light Feather, leatherworking scales, Darkmoon Faire turn-ins) and tools kept by id | `Junk.NEVER_IDS`, `Junk.TOOL_IDS` in `Market.lua` (hand lists) | `https://www.wowhead.com/classic/item=<id>`; CMaNGOS Classic DB `item_template` | Check each ID's name and class; add new ones. Recipe reagents come from `ProfessionData.lua` at run time. |
| Statistic IDs for the Audit page (gold acquired, peak, sources, activity, professions) | `Audit.FIELDS` in `Audit.lua` | `https://wago.tools/db2/Achievement` (Forever build `wowf`; checked on 1.60.1.70862, 2026-11-08) | Check each ID's name still matches; update `Audit.DATA_BUILD`. |
| Alert sounds (SoundKit fallbacks) | `ns.ALERT_SOUNDS` in `Alerts.lua` | `https://wago.tools/db2/SoundKit` | Check the fallback IDs. |
| Loot page hand tables: wing subzone names (English client text) for Scarlet Monastery, Dire Maul and Blackrock Spire; whose territory each Classic zone is (instance ranking); armor / weapon proficiency spell ids ("Usable by me"); Pick Pocket and Skinning spell ids (loot windows that are not a corpse) | `WING_SUBZONES`, `ZONE_SIDE` in `LootUI.lua`; `ARMOR_SPELL`, `WEAPON_SPELL`, `NOT_A_CORPSE` in `Loot.lua` | Subzones and territory: each instance's / zone's warcraft.wiki.gg page (`https://warcraft.wiki.gg/wiki/<name>`); spells: `https://www.wowhead.com/classic/spell=<id>` | Check names and ids in game: `/talod probe` prints the proficiency spells the client answers and the last loot window's kind. Other languages' subzone names match nothing (the page then lists the wings to pick). |
| Best in Slot hand tables: armor kinds each class can wear (mail / plate from level 40) for the filter's defaults; the classes that dual wield and from which level (when the game does not answer `IsPlayerSpell(674)`, Dual Wield); 1 weapon DPS = 14 attack power (the fast pass rates a weapon's damage as attack power) | `WEAR`, `DW_CLASS` in `LootBis.lua`; `Estimate` in `LootBis.lua` | Armor and dual wield: each class's warcraft.wiki.gg page (`https://warcraft.wiki.gg/wiki/<Class>_(Classic)`, Armor and Dual Wield sections); 14 AP per weapon DPS: `https://warcraft.wiki.gg/wiki/Attack_power` | The filter's armor chips can be changed by the player; the fast pass only orders candidates (every pick is simulated). |

**WoW Forever corrections (since 2026-11-08, after the full launch on 2026-11-04).** Forever's client is not
Classic Era: it renames items ("Elixir of Minor Strength", "Enchant Bracer - Inferior Stamina"), changes reagents
(new Mote of Magic, 247786), yellow / grey skill on ~600 recipes, yields, the profession of a few recipes, sell
prices, and re-numbers some recipes (Minor / Lesser / Healing Potion ... are 1244431+). `tools/forever_db2.py` reads
the Forever client's DB2 tables from wago.tools (`https://wago.tools/db2/<table>/csv?product=wowf`: SkillLineAbility,
SpellReagents, SpellEffect, ItemSparse, SpellName; cached as `tools/cache/wago_wowf_*.csv`) and both profession
generators apply it by default (`--classic` = Era numbers only). Wowhead's Forever database
(`https://www.wowhead.com/forever`) answers automated requests with 403, so Wowhead Classic still supplies what
the client tables lack: where a recipe is learned and its orange skill (server-side; lowered to the yellow and
marked `learnGuess` when Forever's yellow is lower), trainer costs, patterns and vendors, tools, icons, enchant
effect text and the old auction averages (Classic Era's market: TALOD's own prices replace them in game). The
client tables also hold Season of Discovery recipes, so only recipes Wowhead Classic lists (and their re-numbered
Forever versions) are kept. Rerun with `--refresh` after a Forever patch (new `wowf` build on
`https://wago.tools/api/builds`). Fishing's AreaTable / UiMapAssignment now come from `wowf` too (same 57 areas,
43 maps as Era on 1.60.1.70862).

Wowhead Classic is the Classic Era database. WoW Forever is vanilla content on a newer engine and
may differ (and Wowhead Classic also lists Season of Discovery spells: the generator drops spell IDs
≥ 40000). When Forever-specific data turns up, prefer it and note where it came from here.

## Leveling goal (LootGoals.lua, generated block)

Loot's Leveling goal (mobs per hour against a mob of your level) reads your health, armor, defense, dodge, parry
and Spirit from the game (`UnitHealthMax`, `UnitArmor`, `UnitDefense`, `GetDodgeChance`, `GetParryChance`,
`UnitStat`); a hidden one gives `?`. Only what the client cannot answer is a table:

| What | Where | Source | Refresh |
|---|---|---|---|
| Mob health and mob damage per second by level, 1-60: the median over every normal creature template of that level (MinLevel = MaxLevel, Rank 0, not a critter or a creature without a type), made non-decreasing (pool adjacent violators weighted by the template count) so no level has weaker mobs than the one below it **[VERIFY]**. Health = `MinLevelHealth` x `HealthMultiplier`; damage per second = ((`MinMeleeDmg` + `MaxMeleeDmg`) / 2 x `DamageMultiplier` + `MeleeAttackPower` / 14 x the attack time) / `MeleeBaseAttackTime` | `LootGoals.lua` `G.MOB_HP`, `G.MOB_DPS` (between the generator's markers) | CMaNGOS Classic DB `https://github.com/cmangos/classic-db` (`creature_template`; dump z2815 for the committed values) | `python tools/gen_leveling.py` (cache) or `--sql <dump>` |
| Vendor food by required level (Tough Jerky 1, Haunch of Meat 5, Mutton Chop 15, Wild Hog Shank 25, Cured Ham Steak 35, Roasted Quail 45): health per second while eating = the food spell's aura 84 amount (per 5 s) / 5 | `G.FOOD` (same block) | CMaNGOS Classic DB (`item_template.spellid_1`, `spell_template` `EffectBasePoints1` + `EffectBaseDice1`) | same command |
| Health per second from Spirit out of combat, per class (druid 0.11 x Spi + 1, hunter 0.43 x Spi - 5.5, mage 0.11 x Spi + 1, paladin 0.25 x Spi, priest 0.15 x Spi + 1.4, rogue 0.84 x Spi - 13, shaman 0.28 x Spi - 3.6, warlock 0.12 x Spi + 1.5, warrior 1.26 x Spi - 22.6), x 1.5 while sitting **[VERIFY]** | `G.SPIRIT_HP`, `G.SIT_REGEN` (hand) | CMaNGOS mangos-classic `src/game/Entities/Unit.cpp` `Unit::OCTRegenHPPerSpirit`, `Player.cpp` `Player::RegenerateHealth` (`https://github.com/cmangos/mangos-classic`) | Edit by hand. |
| 10 seconds from one kill to the next pull **[VERIFY]** | `G.BETWEEN` (hand) | none: a modelling choice, said in the gain's assumptions | Edit by hand. |

Not counted yet (said with every Leveling gain): mana (a mana user's swap that moves Intellect, Spirit or mana per
5 sec is marked partly unknown), druid forms' armor, pets, pulls of more than one mob. Stamina gives no mobs per
hour here: all damage taken is eaten back whatever the pool's size.

## Simulator (Sim.lua, SimData.lua, SimClasses*.lua, SimBuffs.lua)

What the game answers at run time is read from it (through `ns.Secret`) and wins over the tables: your stats
(`UnitStat`, `UnitAttackPower`, `GetCritChance`, `GetHitModifier`, spell power / crit / hit, `GetManaRegen`),
weapon damage and speed (`UnitDamage`, `UnitAttackSpeed`, the item tooltip through `C_TooltipInfo`), weapon skill
(`UnitAttackBothHands`), talents (`C_Traits` on Forever, the rank spells through `IsPlayerSpell`, else the talent
trees by name), the spells you know and their best rank (`IsPlayerSpell` / `IsSpellKnown`), cast time
(`C_Spell.GetSpellInfo` / `GetSpellInfo`), base cooldown (`GetSpellBaseCooldown`: the unmodified cooldown, so cooldown talents are still added), cost (`GetSpellPowerCost`), each damage spell's numbers from its own text (`C_Spell.GetSpellDescription` / `GetSpellDescription`, English: "X to Y ... damage", "N ... damage over S sec", "weapon damage plus N"; taken over the table when within 3x of it; a client whose text already holds your spell power has that share taken off), item
stats (`GetItemStats`) and whether an item has an effect (`GetItemSpell`). Each setup records the source of what it
used (`setup.sources`); `/talod probe` prints what this client answers.

| Data | Where | Source online | How to refresh |
|---|---|---|---|
| Spell ranks: base points, weapon-damage kind of each effect, coefficients, cost, cooldown, GCD, cast time, school (Forever and Classic Era). Forever's base points differ from Era's by 20-65 % for the same spell IDs (Shadow Bolt R10 268 vs 482-538, Wrath R8 91 vs 236-264, Lightning Bolt R10 353 / 2.5 s / 0.714 vs 419-467 / 3.0 s / 0.857, Aimed Shot +350 / 2.0 s vs +600 / 3.0 s) **[VERIFY in game, every class: `/talod probe` "spell text" lines show the game's text next to the table's value for each damage spell you know: whether the text's numbers are the damage, already level-scaled, or hold your spell power]**. The game's text wins at run time; where it does not read, a Forever result says "≈ estimate" | `SimData.lua` (generated, never edit by hand); pinned by `sim35_golden_data` (`tests/scenarios_sim35.lua`): a regeneration that moves a pinned value fails until the test is changed on purpose | wago.tools DB2 `https://wago.tools/db2/<table>/csv?product=wowf` and `?product=wow_classic_era`: `SpellName`, `Spell`, `SpellEffect`, `SpellMisc`, `SpellCastTimes`, `SpellCooldowns`, `SpellPower`, `SpellLevels`, `SkillLineAbility` | `python tools/gen_sim.py --refresh` (plain run reuses `tools/cache/`). The modelled spells are `MODELS` in the generator. Per rank also `costPct`, `dotCrit` and `learn` (see "Forever talents, the rune range and the sources" below). |
| Talent ranks: Era rank spells and each rank's value (`Talent`); Forever: the class's live trait tree, the talent's trait spell, maximum rank and each rank's value from the trait curve (see "Forever talents, the rune range and the sources" below) | `SimData.lua`; `TALENTS` in `tools/gen_sim.py` (keys, Classic rank-1 spell, effect index), `FOREVER_TALENT` (the live tree's spell where Forever moved or merged a talent: Weaponmaster 1290261 for the three weapon specializations, Call of Thunder 16120, Conflagrate 1293817, Trueshot Aura 1299346, Holy Shock 1311606), `FOREVER_TALENTS_EXTRA` | Era: `https://wago.tools/db2/Talent/csv?product=wow_classic_era`, `SpellEffect`; Forever: `https://wago.tools/db2/<table>/csv?product=wowf` for `TraitTree`, `TraitCond`, `TraitNode`, `TraitNodeXTraitNodeEntry`, `TraitNodeEntry`, `TraitDefinition`, `TraitDefinitionEffectPoints`, `CurvePoint`, `SpellEffect`; what each talent does: the client's text (`Spell.Description`) and `https://warcraft.wiki.gg/wiki/Warrior_talents_(Classic)` | Re-run the generator; the `[VERIFY]` lines at the top of `SimData.lua` list the values to check against the in-game talent text. |
| Talent values the client table does not hold usefully (Deep Wounds 20/40/60 %, Flurry 10-30 %, Unbridled Wrath 8-40 %, Sword Specialization 1-5 %, Anger Management 1 rage / 3 s) | `TALENT_VALUES` in `tools/gen_sim.py` (hand table, source per line) | `https://warcraft.wiki.gg/wiki/Deep_Wounds_(Classic)`, `.../Flurry_(Classic)`, `.../Unbridled_Wrath_(Classic)`, `.../Sword_Specialization_(Classic)`, `.../Anger_Management` | Edit the table, re-run. |
| Execute: damage per extra rage by rank (3 / 6 / 9 / 12 / 15) | `EXECUTE_PER_RAGE` in `tools/gen_sim.py` | `https://warcraft.wiki.gg/wiki/Execute_(Classic)` | Edit, re-run. |
| Class stat conversions (warrior: 2 AP per Strength, no AP from Agility, 20 Agility per 1 % crit at 60; scaled by level below 60 **[VERIFY]**) | `CLASS_STATS` in `tools/gen_sim.py` | `https://warcraft.wiki.gg/wiki/Attack_power`, `https://warcraft.wiki.gg/wiki/Agility` (Classic sections) | Edit, re-run. |
| Procs and imbues by hand (Crusader 1 PPM, Fiery Weapon ~6 PPM, Ironfoe ~0.6 PPM, Thrash Blade ~1 PPM); Hand of Justice: Era 2 % with a 2 s internal cooldown, the client's (`ProcChance`, `ProcCategoryRecovery`, typed in the hand table; Forever stores 3 % but its text says `${$h/3}%` with "Attacks against Dwarves are $s2 times as likely": 1 % against the dummy **[VERIFY in game]**); values from the client's spell tables. A weapon enchant's spell is checked against the client's `SpellItemEnchantment` row (the generator stops on a mismatch): Fiery Weapon is 13897 (40 Fire on both clients), not 6297 "Fiery Blaze" (9-13) as before | `PROCS` in `tools/gen_sim.py` | `https://warcraft.wiki.gg/wiki/Enchant_Weapon_-_Crusader`, `.../Enchant_Weapon_-_Fiery_Weapon`, `.../Ironfoe`, `.../Thrash_Blade`; wago.tools `SpellAuraOptions` (ProcChance, ProcCategoryRecovery), `Spell` (text), `SpellItemEnchantment` | Add a line (key `e<enchant>` or `i<item>`), re-run. Other item procs: the "Item effects" table below. |
| Buffs subtracted from your sheet (Battle Shout, Blessings of Might / Kings, Mark / Gift of the Wild, Strength of Earth, Grace of Air, Trueshot Aura, Holy Strength); their values decoded from the client tables | `BUFF_NAMES` in `tools/gen_sim.py` | wago.tools `SpellName`, `SpellEffect` | Add a name, re-run. Any other buff labels a run "with your current buffs". |
| Target armor by level (median `Armor` of normal creatures of each level, 1-59; 60-62 a straight line from 59 to the boss value at 63, because the database's 60-62 medians (3791 / 4091 / 4391) are on its emulator scale, above the live boss value **[VERIFY]**) | `SimData.lua` `armor` | CMaNGOS Classic DB `https://github.com/cmangos/classic-db` (`creature_template`) | `python tools/gen_sim.py --refresh`. |
| Level 63 (raid boss) armor: **3731** **[VERIFY]**. Sources disagree: CMaNGOS gives 4691 (most level-63 bosses) or 3795, an emulator's values; the live game's boss armor measured from logs is "somewhere around 3740" (Swipe damage, Blizzard forum) and 3731 is the value the public Classic simulators and theorycraft use. Picked: 3731 (measured in the live game) | `BOSS_ARMOR_63` in `tools/gen_sim.py` | `https://us.forums.blizzard.com/en/wow/t/boss-armor-value-question/444825` (log analysis); CMaNGOS `creature_template` rank 3 for the other value | Edit, re-run. |
| Pet scaling | `PETS` in `tools/gen_sim.py` (warlock: see "Caster models") | — | — |

### Forever talents, the rune range and the sources

**Talents (Forever).** Each class has one live trait tree: the tree with `TraitCond` point-spend gates (1082 shaman,
1089 druid, 1091 hunter, 1100 paladin, 1111 rogue, 1112 mage, 1114 priest, 1116 warlock, 1117 warrior: 18-19 gate
rows each). The generator stops if one of them loses its gates, or if another tree gains 10 or more (a new live tree
not in `LIVE_TREES`). The client's `Talent` table and the trees 1058 (mage, 1 gate row), 1081 (shaman) and 1083
(druid) are stale copies of Classic trees and are not read on Forever. A talent is its trait spell (`TraitNode` ->
`TraitNodeXTraitNodeEntry` -> `TraitNodeEntry` (maximum rank) -> `TraitDefinition.SpellID`). A rank's value is the
`TraitDefinitionEffectPoints` row for (definition, `EffectIndex`) read on its `CurvePoint` curve at x = rank: the
curve must have a point at every rank 1..max (the generator stops otherwise; nothing is interpolated or clamped),
and every row must be `OperationType` 0 ("set", the curve value replaces the effect's base points; any other
operation stops the generator). Effects are matched by `EffectIndex`, not by their order in `SpellEffect`.

In `SimData.lua` a Forever talent holds `ranks` (the trait spell), `max`, and one of:
- `values` (one per rank): the curve, or, where the effect has no curve row, the spell's own value grown by `per`.
  Only these entries use the curve in the engine;
- `per` / `value` / `curve` and `handWins`, for keys with a hand table (`TALENT_VALUES`: Unbridled Wrath, Flurry,
  Ignite, Winter's Chill, ...): the engine still reads the hand table first, so for these keys the curve is recorded
  only (Unbridled Wrath stays 8-40 % in the engine though its curve says 12-60 %);
- `gone` (value 0): a modelled key no live tree holds.

`effIndex` names the effect when it is not effect 0 (Weaponmaster's three specializations, Winter's Chill's chance on
effect 1); `effs` holds every effect's values by `EffectIndex` (`effs[i + 1]` = effect i, `[]` where there is none),
the curve rows on effects the spell has no `SpellEffect` row for included (Dual Wield Specialization's effect 2),
for talents with curves on two or more effects. The live tree's spells in the rune range (Maelstrom Weapon 408498,
Mental Dexterity 415140, ...) and Rend and Tear are added as their own keys, named after the spell; no model reads
them yet, and their `values` are the first effect whose curve is not all 0 (Eclipse: effect 1, the cast-time cut
-170 / -330 / -500 ms). Reductions keep the client's sign (Maelstrom Weapon -4..-20, Decimation -20 / -40).

Every curve-backed entry (114) carries `verify = "[VERIFY] curve .., spell .."` (the line repeated at the top of
`SimData.lua`) and `alt`: the spell row's own value per rank (grown by `per` where the key has one; 0 where the spell
holds 0), the other end of the range until the game's talent text confirms the curve **[VERIFY in game: the talent
tooltip at each rank]**. Entries with no curve say `noCurve`. At run time a marked value is used like any other; a
Forever setup lists in its notes the marked talents whose run-time value comes from the curve (`Sim.NoteCurveTalents`,
called by `Sim.Execute`: "talent values from the client's curve, to check: Improved Seals, Vengeance, ..."); a
`handWins` key and a rank the game has confirmed are not listed. The marks on gains come from the rules: each such
talent a setup has taken is a ranged rule (curve against `alt`; a `handWins` key its hand value against `curve`; a
confirmed rank no range), and a gain that flips between the ends is marked "±?" ("Simulator rules", Talents). `confirmed` records what the game has shown, per rank:
`{ check, build, ranks, value }` (`CONFIRMED_TALENTS`). Fire Power: the spell's own description on Forever
1.60.1.70938 (spell 11124, "3 % per Fire effect, up to 12 %") gives rank 3 = 3; the curve is 1 / 2 / 3, linear
through 0, but the read is the spell row's text, not the talent at a rank, so ranks 1 and 2 keep their mark.

**The rune range (398000-499999).** Both clients carry Season of Discovery rune spells under the names and levels of
real ranks. Inside the range a spell rank is kept on Forever only when it is in the class's live tree
(`learn = "tree"`) or its Forever `SkillLineAbility` row teaches it normally (`AcquireMethod` 0 or 2, `SpellLevels`
level 2 or more: `learn = "trained"`; 3 is a rune); on Era nothing in the range is kept. Outside the range nothing
changes. The rule applies to every class's spell ranks (warrior, paladin and shaman included). `item_spell_kept` in
the generator holds the same rule for the spells an item row names (equip, use and proc spells; Era's Quel'Serrar
names 465693, a Season of Discovery clean-up spell), but nothing calls it yet: item spells are not filtered.
Exorcism is the six trained ranks 879, 5614, 5615, 10312, 10313, 10314 (Undead / Demon only); the rune series
415068-415073 is no rank.

**What `data_integrity` (`tests/scenarios.lua`) checks in this data:** no spell rank in the range on Era; every
Forever spell rank in the range is in its listed set and carries `learn`; every Forever talent in the range is in
that set; no two ranks of one spell at one level when one is in the range; Exorcism's six ranks on both clients;
talent values per rank (Lethality, Two-Handed Weapon Specialization, Improved Slam, Aggression, Opportunity,
Unbridled Wrath's recorded curve, Vengeance, Improved Seals, Fire Power, Incineration, Improved Bane of Agony,
Searing Light, Rend and Tear, Eclipse, Winter's Chill), several effects (Improved Slam's cooldown, Opportunity on
Garrote, Dual Wield Specialization's effect 2), the live-tree spell of Call of Thunder, Weaponmaster, Mental
Dexterity and Maelstrom Weapon; the [VERIFY] mark on Lethality and on Improved Seals, as many marked entries as
curve-backed ones, each with `alt`; Fire Power's rank-3 confirmation with ranks 1-2 still marked; `handWins` on every
hand-table key; Arcane Shot's `costPct` 11 with no flat cost and the hunter's base mana at 34 and
60; Corruption's `dotCrit` (Forever yes, Era no); no Lava Burst ID anywhere in the Forever data. The run-time side is
in `sim_model_percent_cost` (Arcane Shot 100 at 34, 189 at 60 with no cost from the game; no percent cost resolves
to 0 at levels 1, 60 and 70; base mana from the game less gear and enchants, the table for unreadable gear, the table's
ends; `setup.derived`) and `sim_left_curve_talent_notes` (the ret paladin's notes name Improved Seals and Vengeance; hand-table keys and Fire Power at rank 3 are not named; Era has
none). `tests/run.py` also runs the generator's stops on injected input (a new gated tree, a live tree without gates,
a non-set operation, a missing curve point).

**Other per-rank fields.** `costPct`: the cost as a share of base mana (`SpellPower.PowerCostPct`; Forever's Arcane
Shot 11 %, Multi-Shot 13.9 %; on both clients Bestial Wrath, Judgement, Power Infusion, Shadowform, Stormstrike).
The data keeps the flat part in `cost` (0 for these); when the game reports no cost, `Sim.ReadSpells` adds
costPct x base mana at your level and says where the base mana came from (`costFrom = "game"` or `"table"`), so an
unread cost is never free. A run that used the table records it on the setup: `setup.derived` holds
`"baseMana:table"` (`Sim.RecordDerived`, called by `Sim.Execute`); nothing reads it yet, the gain code gets its
reader when the simulator rules are merged in. Base mana is not in either
client's tables on wago.tools. For your own character it is read from the game: maximum mana
(`UnitPowerMax` with `Enum.PowerType.Mana`) less what Intellect gives (`UnitStat` with `LE_UNIT_STAT_INTELLECT`; the
first 20 points 1 each, then 15 each) less what worn gear adds (each item's `ITEM_MOD_MANA_SHORT` from
`C_Item.GetItemStats` on Forever, the global `GetItemStats` elsewhere, and its "+N mana" enchant from `manaEnchants`,
the client's `SpellItemEnchantment` rows whose equip spell raises maximum mana); when an equipped item, its mana stat
or its enchant cannot be read (a secret, an item not loaded, an enchant ID missing from the client's table:
`enchantIds`), the base mana is unknown and the table is used (and recorded), never a guessed 0. Percent
maximum-mana effects (talents, buffs) are not taken off **[VERIFY]**. The bare values 0 and 4 stand in only where a
client lacks those two constants. Otherwise `baseMana`
(per class, levels 1-60) comes from the CMaNGOS Classic database (`player_classlevelstats.basemana`, the 1.12 values,
the same download as the armor table). The two disagree on Forever: a level-17 priest there has 329 (844 mana, 53
Intellect; the game's Arcane Shot cost 36 = 11 % of it), the table 389 **[VERIFY on Forever: the table is Classic's]**.
Arcane Shot from the table at level 34: 11 % of 910 = 100; at 60: 11 % of 1720 = 189. A Forever value with a `Variance` is a range
centred on it, width = value x variance (Lightning Bolt rank 1: 16, 0.143 -> 15-17; Major Mana Potion 1350-2250, as
Classic). The midpoints are unchanged, but a result can move where the range is drawn at random (a combat rogue's
Eviscerate, 108 -> 54-162). **[VERIFY]** how Forever scales such a value with the level: Holy Strike (10333) holds
93 at spell level 60 with 3.2 per level, which does not give the 45-58 its text shows at level 17. `CLIENT_READS` holds what the game reports where its tables say otherwise (Stormstrike's base cooldown 8 s,
6 s in `SpellCooldowns`; such entries say `fromGame`). `dotCrit`: the spell's periodic damage can
crit (`SpellMisc.Attributes_8` bit 0x200; set on Forever only). Points per level were already in each effect (the
eighth field: Lightning Bolt rank 10 is 353 + 2.1 per level).

**Sources, builds and how to rebuild.** All from wago.tools DB2 exports of the clients' own tables,
`https://wago.tools/db2/<table>/csv?product=wowf` and `?product=wow_classic_era`, cached in `tools/cache/`
(`SOURCES` in the generator; the same lines open `SimData.lua`):

| Set | Tables | Build | Exported |
|---|---|---|---|
| Forever spell and trait tables | `SpellName`, `Spell`, `SpellEffect`, `SpellMisc`, `SpellPower`, `SpellLevels`, `SpellCastTimes`, `SpellCooldowns`, `SpellDuration`, `SpellAuraOptions`, `SpellClassOptions`, `SpellCategories`, `SkillLineAbility`, `Talent`, `TraitTree`, `TraitCond`, `TraitNode`, `TraitNodeXTraitNodeEntry`, `TraitNodeEntry`, `TraitDefinition`, `TraitDefinitionEffectPoints`, `CurvePoint` | not recorded at fetch time; the Forever client installed that day was 1.60.1.70938 | 2026-11-15 |
| Forever item tables | `ItemEffect`, `ItemSet`, `ItemSetSpell`, `SpellItemEnchantment`, `SpellProcsPerMinute` | 1.60.1.70888 (`https://wago.tools/api/builds`, created 2026-11-10) | 2026-11-10 |
| Era tables | every table read for Era | not recorded at fetch time | 2026-11-10 |

wago.tools serves only the current build, so the committed data is reproduced only from those cache files. A plain
run (`python tools/gen_sim.py`) reads the cache and stops when a table is missing from it (fetching that one table
would mix today's build with the cached ones). `--refresh` fetches every table again, all at the current build, and
refuses to run without `--builds wowf=<build>,era=<build>` (the current builds on `https://wago.tools/api/builds`),
which it writes into the header. Blizzard describes what Forever changed at `https://news.blizzard.com/`.

Mechanics written into `Sim.lua` (Classic rules, our own code from these public descriptions):

| Mechanic | Rule used | Source |
|---|---|---|
| Armor | reduction = armor / (armor + 400 + 85 × attacker level), at most 75 % | `https://warcraft.wiki.gg/wiki/Armor` (Classic formula) |
| Melee miss | 5 % + 0.1 % per defense point over your skill; over 10 points: 5 % + 0.2 % per point, and the first 1 % of hit does not count | `https://warcraft.wiki.gg/wiki/Hit` and `https://warcraft.wiki.gg/wiki/Weapon_skill` (Classic) |
| Dual wield | white miss + 19 % (27 % against a level 63 boss at 300 skill, 24 % at your level); specials have no penalty **[VERIFY]**. The older "× 0.8 + 20 %" (`https://warcraft.wiki.gg/wiki/Dual_wield`) was replaced: tested flat 19 % | `https://github.com/magey/classic-warrior/wiki/Attack-table` ("Dual wield" section, PTR and live tests) |
| Dodge / parry / block | 5 % + 0.1 % per point of the gap; parry and block only from the front (off by default: you stand behind). Creatures 3+ levels above you parry about 14 % (measured 13.97 %, weapon skill makes no clear difference) **[VERIFY]**; block at most 5 % **[VERIFY]** | `https://warcraft.wiki.gg/wiki/Attack_table`; parry and block cap: `https://github.com/magey/classic-warrior/wiki/Attack-table` |
| Glancing blows | white only: 10 % + 2 % per point of the target's defense over 5 × your level; damage between 1.3 − 0.05 × gap (≤ 0.91) and 1.2 − 0.03 × gap (≤ 0.99) | `https://warcraft.wiki.gg/wiki/Glancing_blow` |
| Crit against higher targets | mobs: 0.2 % less per point of their defense above your skill, the skill counted up to 5 × your level (more skill never lowers it), plus 1.8 % from auras against targets 3+ levels above: 4.8 % against a level 63 boss at 300 and at 305 skill **[VERIFY: the wiki calls the 1.8 % its best estimate]**; players: 0.04 % per point | `https://github.com/magey/classic-warrior/wiki/Attack-table` ("Crit" section); players: `https://warcraft.wiki.gg/wiki/Critical_strike` (Classic) |
| Extra attacks (Hand of Justice, Thrash Blade, Ironfoe, Sword Specialization) | always a main-hand white swing, whichever hand procced; an extra attack never procs another | `https://github.com/magey/classic-warrior/wiki/Attack-table`, `https://warcraft.wiki.gg/wiki/Hand_of_Justice` |
| Weapon skill per weapon type | the sheet's skill for the weapons you hold (`UnitAttackBothHands`: racials and items in it), the skill lines (`GetSkillLineInfo`, rank + modifier, English names **[VERIFY other languages]**) for other types; unknown = no gain ("?"); level × 5 for every type when the game gives no skill at all | the game (Skills page reads); racials: `https://warcraft.wiki.gg/wiki/Racial_traits` (Classic) |
| Attack table | white: one roll (miss, dodge, parry, glancing, block, crit, hit); specials: a hit roll then a crit roll | `https://warcraft.wiki.gg/wiki/Attack_table` |
| Weapon damage | min..max + AP / 14 × weapon speed; instant attacks use the normalized speed (2H 3.3, 1H 2.4, dagger 1.7); off hand 50 % | `https://warcraft.wiki.gg/wiki/Attack_power`, `https://warcraft.wiki.gg/wiki/Normalization` |
| Spell hit | 96 / 95 / 94 % for targets 0 / 1 / 2 levels above, 83 % at 3, 11 % less per level after; at most 99 % | `https://warcraft.wiki.gg/wiki/Spell_hit` (Classic) |
| Partial resists | average resisted = 0.75 × resistance / (5 × your level), target resistance + 8 per level above you; in 25 % steps | `https://warcraft.wiki.gg/wiki/Resistance` (Classic) |
| Rage from damage | 7.5 × damage / c, c = 0.0091107836 L² + 3.225598133 L + 4.2652911 | `https://warcraft.wiki.gg/wiki/Rage` (Classic) |
| Battle Shout | 2 minutes | `https://warcraft.wiki.gg/wiki/Battle_Shout_(Classic)` |

### Simulator rules (Era / Forever)

The combat rules that differ between Classic Era (1.12) and Forever live in one table, `Sim.Rules` (`Sim.lua`, after
`Sim.RageConversion`). A model asks for a rule there (`Sim.Rules.Use(plan, name)` in its `Prepare`, once per run)
instead of writing the number into its code; the client picks the side (`ns.IS_FOREVER`). Every side carries a
confidence tag: **confirmed** (Era: the Classic reference or established Classic theorycraft; Forever: stated by
Blizzard), **guide** (community guides or measurements), **classic** (Forever: the Classic value carried over, nothing
says it changed), **guess**. Anything not confirmed has a **[VERIFY]** note (the "Check" below). A side whose
"Applied" says "not applied" or "(to change)" states a value the code does not compute with: the table shows it
"(not applied)", a result that reads it is marked like an unconfirmed one, and it is never range-evaluated.

Ratings. Each rating kind has its own conversion rule, never the hit scale: hit 10 and crit 14 to 1 % (client
tooltips), spell crit 14 (the other end 10: Forever items carry the generic crit stat), expertise and haste
guesses (haste only on test items). Dodge, parry and block rating have no rule: the client's item data does carry them (68, 9 and 13 items),
but avoidance does not change damage against a target that does not hit back.

Talents. A talent entry of the generated data with `verify` and `alt` (Forever: the value per rank from the client's
trait curve, `values`, and from the spell rows, `alt`) is a ranged rule `talent.<CLASS>.<key>` of the family "talent"
(`Rules.TalentEntry`): best the curve's value, the other end `alt`. A setup that has taken it records it (`Sim.Prepare`);
its other end is played on a copy of the setup with that talent's value moved, never a pin.

Ranges. A rule whose value is uncertain has a sourced range (low / high); its value sits at one end. Every run
(`Sim.Execute`, unless `ranges = false`) evaluates the ranged rules its plans read at the other end only: the main
run's fights are played again (all of them, up to `Sim.RANGE_FIGHTS`) with the rule set for that run's own plans
(`Sim.Prepare(setup, variant, pins)`: set while the plan is built, undone before it returns, also on an error; nothing
in it pauses, so a cancelled or failed run leaves no rule changed), only for the setups whose plan reads the rule, and
each comparison moves by the mean paired change. Narrowness: most rules act on one part of the damage (a talent on
crits, the rage factor on what rage buys, the hit suppression on hit), so a gain can move far more than DPS does:
their other end is played whenever a comparison of the run reads them and their range is at least
`Sim.RANGE_NARROW` (2 %) of the value wide (the main-hand and off-hand rage factors, about 1 % wide, are not). A rule
marked `uniform` moves every swing alike (the speed baseline): a screen plays the first setup that reads it alone at
the other end for up to `Sim.SCREEN_FIGHTS` (60) fights, paired with its main-run fights, for the share s of DPS it
moves (plus 2 errors); a gain moves by at most s × |gain| (a weapon swap's too) and its end is played only when some
gain lies within that bound plus 2 errors of 0, or two items' gains for the same slot within both bounds plus 2 errors
of each other; the stat weights move with DPS (no weight ends). A gain flips when one end is a gain and the
other a loss, the move between them is beyond the range pass's own noise and one end is beyond 2 errors; a rank flips the same way for the difference of two
items for the same slot (the choice the order decides). What the player sees (`Loot.RuleMarks`, the one place in Loot.lua): a gain that flips is partly unknown, " ±?"
and "a game rule not yet confirmed (on Forever) can flip this gain"; one that does not flip is shown as it is and keeps the rules' names
(`g.rules`) for the details; an estimate (≈) flips by its weights at the ends (`Rules.AtEnds`). Saved: the run record's
12th field (the run's rules), a gain's 8th field ("!rule" sign flip, "^rule" rank flip, "@rule" a rule only it read),
the weights record's 4th and 5th fields (their rules; "rule/stat/low/high" in DPS per point).

Interface: `Rules.Get(name [, client])` -> value, tag, side; `Rules.Tag`, `Rules.Family`; `Rules.Range(name)` -> best,
low, high; `Rules.Ranged(name)`; `Rules.Use(p, name)` (value, recorded in `p.rules`; `Sim.Prepare` copies them to
`plan.rules`); `Rules.Unconfirmed(what)` -> true / false, names, families (`what`: names, a plan, a set or a list of
those); `Rules.RangedOf(what)`; `Rules.Pin(name, value)` -> undo (for runs prepared after it); `Rules.AtEnds(name, fn)`
-> { low, high, lo, hi, flips }; `Rules.HitCrit(stats [, client, rating])` -> melee hit, spell hit, melee crit, spell crit
from an item's keys (Forever: one hit stat, an item's "hit" is also spell hit, both keys count once, rating 10 to a
percent with `rating`; crit apart);
`Rules.WhiteRage(setup, p [, bear])` -> the run's white-hit rage (`perDamage`, `critMul`, per-hand rage of one landed
swing); `Rules.Applied`, `Rules.Width`, `Rules.PinAll`. A run's result carries `rules = { names, families }` when it
used an unconfirmed rule, and each gain / weight `rules`, `range[rule] = { low, high, seLow, seHigh }`,
`rangeFlips[rule]` and `rankFlips[rule]`; `rangeOrderFlips[rule]` when any two items' order flips. Rules read: the
models' (`Rules.Use` in `Prepare`), the engine's own (`Sim.Prepare`: the attack table for melee, the spell rules and
DoT rules for casters, the poisons, the class rules a model leaves to the engine) and an item's (`Sim.AddStats`).

Applied in this version: an item's hit and crit (`Sim.AddStats`, `Sim.EstimateDelta`: on Forever an item's hit is
rating, 10 to a percent, and also spell hit and the reverse, an item listing both counts once; crit stays melee, ranged
and spell apart, as the client's getters show), the hit suppression against a boss
(`Sim.MeleeTable`), the spell hit cap (`Sim.SpellHitChance`: at most 83 % + `spell.hitCapBoss`), Forever Lethality
(the rogue model, 10 / 20 per rank, 6 / 12 the other end), and rage from white hits (warrior, bear). Era: 7.5 × damage / c(level), a crit doubles it only
through its damage. Forever: factor × the weapon's base (unhasted) speed, × 2 on a crit, no damage term, no c(level),
no Dual Wield Specialization: two-hander 4.5 (range 3.46 to 4.5), main hand 3.46, off hand 1.73, bear 3.46 × the
form's speed; misses, dodges and parries 0; special attacks, Heroic Strike and Maul 0 from their hit; extra attacks
count as the swinging weapon's white hit; glancing blows give full rage. The other rows are ready for the models that
will read them ("Applied: ... (to change)" names the code that does not follow the rule yet).

Forever sources: Blizzard's beta development notes (`https://us.forums.blizzard.com/en/wow/t/forever-beta-development-notes/2360696`),
final class tuning (`https://us.forums.blizzard.com/en/wow/t/major-class-final-tuning/2399448`), the warrior / priest
class deep dive (`https://worldofwarcraft.blizzard.com/news/24301514`), the panel recap
(`https://news.blizzard.com/en-us/article/24303313`); community rage measurements in the beta (levels 20-30):
`https://us.forums.blizzard.com/en/wow/t/2355684`, `https://kami-labs.fr/en/wow-forever/rage-du-guerrier-wow-forever/`;
hit-cap guides: `https://www.method.gg/wow-forever/how-does-hit-chance-work-in-wow-forever`,
`https://conquestcapped.com/guides/wow-forever/wow-forever-hit-cap/`, `https://www.warcrafttavern.com/forever/guides/stats/`.
Classic sources: `https://github.com/magey/classic-warrior/wiki/Attack-table`, `https://warcraft.wiki.gg/wiki/Rage`,
`https://warcraft.wiki.gg/wiki/Resistance`, `https://warcraft.wiki.gg/wiki/Armor`, `https://warcraft.wiki.gg/wiki/Attributes_(pre-6.0)`.
Tests: `tests/scenarios_sim_rules.lua`. The table below is written by `tools/gen_sim_rules.py` from `Sim.lua`
(renderer `tests/sim_rules_md.lua`); `sim_rules_docs` fails when they disagree.

| Rule | Family | Era value (tag) | Forever value (tag) | Source / where applied |
|---|---|---|---|---|
| `rage.refundAvoided` | rage | 0.8 (range 0 to 0.8) (guess **[VERIFY]**) (not applied) | 0.8 (range 0 to 0.8) (guess **[VERIFY]**) (not applied) | Era: used by Classic simulators; no primary source. Check: rage back after a dodged Mortal Strike. Applied: not applied; Forever: not stated for Forever. Check: rage back after a dodged special attack. Applied: not applied |
| `rage.taken.armorAssumed` | rage | armor (confirmed) (not applied) | 0.3 (range 0.2 to 0.4) (guess **[VERIFY]**) (not applied) | Era: Classic: 2.5 x damage taken (after armor) / c(level). Applied: not applied (no incoming damage); Forever: Blizzard development notes Oct 8: an assumed 20-40 % reduction by level (table not published). Check: the assumed armor share per level for rage from damage taken. Applied: not applied (no incoming damage) |
| `rage.white.avoided` | rage | 0 (confirmed) | 0 (guess **[VERIFY]**) | Era: Classic: no rage from your missed, dodged or parried swings; Forever: not stated for Forever. Check: rage from a dodged or parried swing |
| `rage.white.critMul` | rage | 1 (confirmed) | 2 (confirmed) | Era: Classic: no separate crit factor (rage follows damage); Forever: Blizzard development notes: +100 % rage on a crit (warriors Oct 1, bears Oct 8) |
| `rage.white.extraAttack` | rage | white (confirmed) | white (guess **[VERIFY]**) | Era: Classic: extra attacks are white main-hand swings; Forever: not stated; extra attacks (Sword Specialization, Windfury Totem, Hand of Justice) count as the swinging weapon's white hit. Check: rage from an extra attack |
| `rage.white.glancing` | rage | damage (confirmed) | full (guess **[VERIFY]**) | Era: Classic: rage follows the glancing blow's damage; Forever: not stated; a landed swing gives its full speed-based rage. Check: rage from a glancing blow (full, or scaled like its damage) |
| `rage.white.k2h` | rage | - | 4.5 (range 3.46 to 4.5) (guide **[VERIFY]**) | Forever: community measurement (beta, levels 20-30): two-hander about 4.5 x speed. Check: rage per two-hand swing at level 60 (4.5 x speed, or the one-hand 3.46) |
| `rage.white.kBear` | rage | - | 3.46 (range 3.46 to 4.5) (guess **[VERIFY]**) | Forever: no figure for bears; the one-hand factor x the form's attack speed. Check: rage per bear swing (one-hand or two-hand factor) |
| `rage.white.kMH` | rage | - | 3.46 (range 3.46 to 3.5) (guide **[VERIFY]**) | Forever: community measurement (beta): main hand about 3.46 x speed (later rage formula's 3.5). Check: rage per one-hand main-hand swing at level 60 |
| `rage.white.kOH` | rage | - | 1.73 (range 1.73 to 1.75) (guide **[VERIFY]**) | Forever: community measurement (beta): off hand about 1.73 x speed (later rage formula's 1.75). Check: rage per off-hand swing at level 60 |
| `rage.white.model` | rage | damage (confirmed) | speed (confirmed) | Era: Classic rage formula: 7.5 x damage / c(level); Forever: Blizzard class deep dive (warrior): rage from damage dealt is normalized to the weapon's speed, not its damage |
| `rage.white.ohSpecBonus` | rage | yes (confirmed) | no (confirmed) | Era: Classic: off-hand rage follows its damage, Dual Wield Specialization included; Forever: Blizzard development notes Oct 1: Dual Wield Specialization no longer adds off-hand rage |
| `rage.white.perDamage` | rage | 7.5 (confirmed) | - | Era: Classic rage formula; c(level) = Sim.RageConversion |
| `rage.yellow` | rage | 0 (confirmed) | 0 (guide **[VERIFY]**) | Era: Classic: special attacks give no rage from their damage; Forever: community guide: Heroic Strike's hit gives no rage (as Classic). Check: rage from Heroic Strike / Maul hits |
| `offhand.dwsHit` | hitcrit | - | 0 (confirmed) | Forever: Blizzard development notes Oct 1: Dual Wield Specialization no longer grants hit |
| `offhand.furiousPrecision` | hitcrit | - | 4 / 7 / 10 (confirmed) (not applied) | Forever: Blizzard development notes Oct 1. Applied: not applied (not in the talent data) |
| `offhand.furiousPrecisionOnSheet` | hitcrit | - | no (guess **[VERIFY]**) (not applied) | Forever: an off-hand-only bonus is probably not in the sheet's hit. Check: does GetHitModifier include Furious Precision. Applied: not applied |
| `racial.dwarfHit` | hitcrit | - | 1 (confirmed) | Forever: Blizzard development notes Oct 26: Dwarf +1 % hit. Applied: the sheet's hit (GetHitModifier) |
| `racial.humanCrit` | hitcrit | - | 1 (confirmed) | Forever: Blizzard development notes Oct 26: Human +1 % crit. Applied: the sheet's crit (GetCritChance) |
| `racial.orcCrit` | hitcrit | - | 0 (confirmed) | Forever: Blizzard final tuning: Orc Savage removed. Applied: the sheet |
| `stats.critRatingPerPct` | hitcrit | 1 (confirmed) | 14 (confirmed) | Era: Classic: an item's crit is listed in percent; Forever: client tooltips of 13036 and 18821, build 70938: 14 crit rating, "by 1.0%". Applied: Rules.HitCrit (an item's stats), Sim.EstimateDelta |
| `stats.crossFeed` | hitcrit | no (confirmed) | no (guess **[VERIFY]**) | Era: Classic: Agility gives melee crit, Intellect spell crit; Forever: unknown. Check: does Intellect raise melee crit and Agility spell crit. Applied: the Classic conversions |
| `stats.expertiseRatingPerPoint` | hitcrit | - | 10 (range 10 to 14) (guess **[VERIFY]**) (not applied) | Forever: not measured on Forever (hit 10, crit 14 to 1 %). Check: expertise rating per 1 % on an item tooltip. Applied: not applied (the simulator reads no expertise rating) |
| `stats.hasteRatingPerPct` | hitcrit | - | 10 (range 10 to 14) (guess **[VERIFY]**) (not applied) | Forever: not measured on Forever (hit 10, crit 14 to 1 %). Check: haste rating per 1 % on an item tooltip. Applied: not applied (the simulator reads no haste rating) |
| `stats.hitRatingPerPct` | hitcrit | 1 (confirmed) | 10 (confirmed) | Era: Classic: an item's hit is listed in percent; Forever: the client (1.60.1.70938): an item with hit rating 10 says "Improves your chance to hit by 1.0%". Applied: Rules.HitCrit (an item's stats), Sim.EstimateDelta |
| `stats.sheetCritPerSkill` | hitcrit | 0.04 (guide **[VERIFY]**) | 0.04 (confirmed) | Era: Classic theorycraft: 0.04 % crit per point of weapon skill. Check: the sheet's crit after swapping to a weapon of another skill. Applied: Sim.WithItem (a main-hand swap of another skill); Forever: the client (1.60.1.70938): 17 skill points moved the sheet's melee crit by 0.68. Applied: Sim.WithItem (a main-hand swap of another skill) |
| `stats.spellCritRatingPerPct` | hitcrit | 1 (confirmed) | 14 (range 10 to 14) (guess **[VERIFY]**) | Era: Classic: an item's spell crit is listed in percent; Forever: not measured: crit rating is 14 to 1 % (two client tooltips), hit rating 10. Check: spell crit rating per 1 % spell crit (14 like crit, or 10) on an item tooltip. Applied: Rules.HitCrit (an item's stats), Sim.EstimateDelta |
| `stats.unifiedCrit` | hitcrit | no (confirmed) | no (confirmed) | Era: Classic: melee crit and spell crit are separate; Forever: the client (1.60.1.70938): melee 4.74, ranged 7.42 and spell 6.51 % crit on one character, each its own getter (a guide's quote of one crit stat refuted). Applied: Sim.AddStats, Sim.EstimateDelta; the sheet's values are the game's |
| `stats.unifiedHit` | hitcrit | no (confirmed) | yes (confirmed) | Era: Classic: melee / ranged hit and spell hit are separate; Forever: Blizzard panel recap: spell, melee and ranged hit chance are combined. Applied: Sim.AddStats (an item's hit); the sheet's values are the game's |
| `racial.weaponSkill` | table | 5 (confirmed) | 0 (confirmed) | Era: Classic racial weapon skill (+5). Applied: the game's skill numbers; Forever: Blizzard panel recap: no racial grants weapon skill. Applied: the game's skill numbers |
| `table.armorConstant60` | table | 5500 (confirmed) | 5500 (confirmed) | Era: Classic armor: armor / (armor + 400 + 85 x level). Applied: Sim.ArmorReduction; Forever: the client (1.60.1.70938): GetArmorEffectiveness(5500, 60) = 0.5, (5500, 63) = 0.4887: armor / (armor + 400 + 85 x level), at most 75 %. Applied: Sim.ArmorReduction |
| `table.blockedCanCrit` | table | yes (confirmed) (not applied) | yes (classic **[VERIFY]**) | Era: Classic two-roll system: a blocked special can crit. Applied: Sim.YellowRoll does not (to change); Forever: Classic value. Check: crit-blocks. Applied: as Era |
| `table.critSuppressionBoss` | table | 4.8 (confirmed) | 4.8 (classic **[VERIFY]**) | Era: Classic: 3 % from defense + 1.8 % aura suppression vs 63. Applied: Sim.MeleeTable; Forever: Classic value. Check: crit lost against level 63. Applied: Sim.MeleeTable |
| `table.dwMiss` | table | 19 (confirmed) | 19 (guide **[VERIFY]**) | Era: Classic: +19 % miss for dual-wield white swings. Applied: Sim.MeleeTable; Forever: guides quote about 24 % / 27-29 % totals, consistent with +19. Check: dual-wield miss penalty. Applied: Sim.MeleeTable |
| `table.glanceChanceBoss` | table | 40 (confirmed) | 40 (classic **[VERIFY]**) | Era: Classic: 10 % + 2 % per defense point above level x 5 (40 % vs 63). Applied: Sim.MeleeTable; Forever: Blizzard's beta known issues call the chance correct. Check: glancing chance against level 63. Applied: Sim.MeleeTable |
| `table.glanceDamageBoss` | table | 0.65 (confirmed) | 0.65 (classic **[VERIFY]**) | Era: Classic: 65 % damage at 300 skill vs 63, 85 % at 305, 95 % at 308. Applied: Sim.MeleeTable; Forever: Blizzard's beta known issues: the reduction vs higher levels was wrong (being fixed). Check: glancing damage against level 63. Applied: Sim.MeleeTable |
| `table.glancePlayers` | table | no (confirmed) (not applied) | no (classic **[VERIFY]**) | Era: Classic: players are never glanced. Applied: Sim.MeleeTable glances players (to change; PvE runs never set a player target); Forever: Classic value. Check: glancing against players. Applied: as Era |
| `table.hitCapBoss` | table | 9 (confirmed) | 9 (range 8 to 9) (guide **[VERIFY]**) | Era: Classic attack table: 8 % miss + 1 % suppression. Applied: Sim.MeleeTable; Forever: guides disagree: 8 % (two, from an Oct 15 build) and 9 %. Check: hit needed against a level 63 boss. Applied: Sim.MeleeTable, through table.hitSuppression. Follows `table.hitSuppression` |
| `table.hitSuppression` | table | 1 (confirmed) | 1 (range 0 to 1) (classic **[VERIFY]**) | Era: Classic: the first 1 % of hit is lost against targets 11+ defense above. Applied: Sim.MeleeTable (Rules.Get); Forever: Classic value; the 8 % guides imply none. Check: hit suppression against level 63. Applied: Sim.MeleeTable (Rules.Get) |
| `table.hsQueuedOffHand` | table | yes (confirmed) | no (guide **[VERIFY]**) (not applied) | Era: Classic attack table. Applied: plan.tables.ohQueued; Forever: two guides: no longer in the beta. Check: off-hand miss while Heroic Strike is queued. Applied: plan.tables.ohQueued (still on: to change) |
| `table.meleeCritMul` | table | 2 (confirmed) | 2 (classic **[VERIFY]**) | Era: Classic: melee and ranged crits deal 200 %; Forever: not documented for Forever. Check: melee crit damage |
| `table.parryBoss` | table | 14 (confirmed) | 14 (classic **[VERIFY]**) | Era: Blizzard (Classic): 14 % parry for a mob 3 levels above. Applied: Sim.MeleeTable; Forever: Classic value. Check: boss parry chance. Applied: Sim.MeleeTable |
| `table.skillAbovePerPoint` | table | 0.04 (confirmed) (not applied) | 0.04 (confirmed) (not applied) | Era: Classic attack table (skill above defense). Applied: Sim.MeleeTable uses 0.1 (to change); Forever: beta measurement: about 0.04 % per point; the client (1.60.1.70938): the sheet's crit moves 0.04 per skill point. Check: miss per point of weapon skill. Applied: Sim.MeleeTable uses 0.1 (to change) |
| `spell.binaryResist` | spell | yes (confirmed) (not applied) | yes (classic **[VERIFY]**) | Era: Classic resistance reference. Applied: Sim.SpellHit's binary path ignores it (to change); Forever: Classic value. Check: binary spell resists. Applied: as Era |
| `spell.critMul` | spell | 1.5 (confirmed) | 1.5 (classic **[VERIFY]**) | Era: Classic: spell crits deal 150 %; Forever: not documented for Forever. Check: spell crit damage |
| `spell.downrankPenalty` | spell | - | none (range none to tbc) (guess **[VERIFY]**) | Forever: the client (1.60.1.70938), one priest at levels 18-21 with the same gear: a rank 1 damage spell (max level 6) kept its whole bonus (no penalty for damage seen); rank 1 Lesser Heal's bonus fell about 15 % from 18 to 21, near k / level with k about 15 (not the later rule's (6 + 5) / level); rank 2 unchanged. Check: a low rank's damage with known spell power at several levels (level-based downranking). Applied: the spell coefficients (none); the other end scales them per rank |
| `spell.fiveSecondRule` | spell | 5 (confirmed) | 5 (classic **[VERIFY]**) | Era: Classic: no Spirit regen for 5 s after spending mana; Forever: not documented for Forever. Check: five-second rule |
| `spell.hitCapBoss` | spell | 16 (confirmed) | 16 (range 16 to 17) (guide **[VERIFY]**) | Era: Classic: 83 % to hit level 63, at most 99 %. Applied: Sim.SpellHitChance (Rules.Get: at most 83 + this); Forever: guides quote 17 %; the 1 % that always misses is unconfirmed. Check: spell hit needed against level 63. Applied: Sim.SpellHitChance (Rules.Get: at most 83 + this) |
| `spell.levelResist` | spell | 8 (confirmed) | 8 (classic **[VERIFY]**) | Era: Classic resistance reference (some sources 5 per level). Applied: Sim.AverageResist; Forever: Classic value. Check: level-based resistance of bosses. Applied: Sim.AverageResist |
| `spell.partialBands` | spell | 25 (confirmed) | 25 (classic **[VERIFY]**) | Era: Classic: partial resists in 25 % steps. Applied: Sim.SpellHit; Forever: Classic value. Check: partial resist steps (25 % or 10 %). Applied: Sim.SpellHit |
| `spell.rankPenalty` | spell | yes (confirmed) (not applied) | no (confirmed) | Era: Classic: the low-level and low-rank coefficient penalty. Applied: not applied (the spell coefficients carry no rank penalty here: to change); Forever: the client's tooltips (1.60.1.70938): rank 1 Frostbolt 0.39-0.42, Fireball 0.42-0.47, Shadow Bolt, Lightning Bolt and Smite likewise, the full cast-time coefficient (+-0.03 from tooltip rounding). Applied: the spell coefficients (no penalty) |
| `spell.warlockSpirit` | spell | 0.25 (confirmed) (not applied) | 0.25 (classic **[VERIFY]**) | Era: Classic attribute reference. Applied: classStats.WARLOCK.spiRegen is 0.2 (to change); Forever: Classic value; Life Tap scales with Spirit (guide). Check: warlock Spirit regen |
| `stats.manaPerInt` | spell | 15 (confirmed) | 15 (confirmed) | Era: Classic attribute reference. Applied: classStats manaPerInt; Forever: the client (1.60.1.70938): 15 mana per Intellect. Applied: classStats manaPerInt |
| `dot.canCrit` | dotcrit | no (confirmed) | yes (confirmed) (not applied) | Era: Classic: DoT ticks never crit; Forever: Blizzard development notes: DoTs, HoTs and poisons can crit. Applied: not applied (DoT ticks never crit here) |
| `dot.critMul` | dotcrit | - | 1.5 (range 1.5 to 2) (guess **[VERIFY]**) (not applied) | Forever: not stated; the spell crit multiplier (Pandemic doubles it, guide). Check: crit damage of a DoT tick. Applied: not applied (DoT ticks never crit here) |
| `dot.snapshot` | dotcrit | yes (confirmed) | no (guide **[VERIFY]**) (not applied) | Era: Classic: a DoT keeps the spell power it was cast with; Forever: guide: DoTs update with buffs. Check: DoT ticks follow spell power changes. Applied: not applied (DoTs keep their cast's spell power) |
| `poison.dotCanCrit` | dotcrit | no (confirmed) | yes (guide **[VERIFY]**) (not applied) | Era: Classic: Deadly Poison ticks never crit; Forever: rogue and warlock guides; the Blizzard notes that make DoTs crit name no poison. Check: a Deadly Poison tick that crits. Applied: not applied (Deadly Poison ticks never crit here) |
| `poison.canCrit` | poison | yes (guess **[VERIFY]**) | - | Era: Instant Poison as a spell hit (the code); not sourced. Check: can Instant Poison crit on Era. Applied: Sim.SpellHit (Instant Poison) |
| `poison.deadlyAP` | poison | 0 (confirmed) | 0.009 (range 0.00225 to 0.045) (guide **[VERIFY]**) (not applied) | Era: Classic: poisons do not scale with attack power; Forever: Blizzard final tuning: Deadly Poison AP coefficient 0.009 (unit not stated). Check: Deadly Poison's tick with known attack power (unit of the 0.009). Applied: not applied |
| `poison.instantAP` | poison | 0 (confirmed) | 0.01 (guide **[VERIFY]**) (not applied) | Era: Classic: poisons do not scale with attack power; Forever: Blizzard final tuning: Instant Poison AP coefficient 0.01 (per hit, unit not stated). Check: Instant Poison's damage with known attack power. Applied: not applied |
| `finisher.apScaling` | other | no (confirmed) (not applied) | yes (guess **[VERIFY]**) | Era: 1.12: no attack power term (added later). Applied: classHand eviscerateAP / ruptureAP / ripAP (to change); Forever: not stated for Forever (the data tables' values are used). Check: finisher damage with known attack power. Applied: classHand |
| `haste.rescaleSwing` | other | yes (confirmed) (not applied) | yes (classic **[VERIFY]**) | Era: an attack speed change rescales the swing in progress. Applied: NextSwing (to change); Forever: Classic value. Check: Flurry on the swing in progress |
| `judgement.consumesSeal` | other | yes (confirmed) | no (confirmed) | Era: Classic: Judgement uses up the seal. Applied: SimClassesHybrids.lua p.judge.consumes; Forever: Blizzard panel recap: seals are not consumed by Judgement. Applied: SimClassesHybrids.lua p.judge.consumes |
| `modifiers.samePercentAdd` | other | yes (confirmed) (not applied) | yes (classic **[VERIFY]**) | Era: Classic spell modifiers. Applied: SimClassesPhysical.lua multiplies (to change); Forever: Classic value. Check: Improved Eviscerate with Aggression |
| `proc.physicalUsesArmor` | other | yes (confirmed) (not applied) | yes (confirmed) | Era: physical damage procs are reduced by armor. Applied: Sim.lua item procs fall to Fire (to change); Forever: physical damage procs are reduced by armor. Applied: as Era |
| `rogue.dualWieldSpec` | other | 10 / 20 / 30 / 40 / 50 (confirmed) | - | Era: the client's own talent data. Applied: talent data |
| `rogue.lethality` | other | - | 10 / 20 (range 6 / 12 to 10 / 20) (guide **[VERIFY]**) | Forever: the client's per-rank trait values (effect points by curve) give 10 / 20, as the guides; the talent table read gives 6 / 12. Check: Lethality's crit damage per rank (10 / 20 or 6 / 12). Applied: the rogue model (Rules.Use) |
| `sealOfCommand.table` | other | spell (guess **[VERIFY]**) | spell (guess **[VERIFY]**) | Era: patch 1.3.0 note: can be resisted, not dodged. Check: Seal of Command's hit table. Applied: CommandFires; Forever: as Era; Judgement is a ranged attack on Forever; the client's text: 70 % of normal weapon damage. Check: Seal of Command's hit table. Applied: CommandFires |
| `speed.baseline` | other | - | 1 (confirmed) | Forever: client tooltip of 460939, build 70938: the 15 % faster swings and casts were Might of Stormwind (a world buff), no baseline. Applied: Sim.Fight: swings (hasteMul) |
| `weaponType.critSpec` | other | yes (confirmed) (not applied) | yes (guess **[VERIFY]**) | Era: Classic talents. Applied: not applied: the sheet's crit stays on a swap (to change); Forever: Blizzard: Weaponmaster / Hack and Slash merge the specializations; values not published. Check: Weaponmaster / Hack and Slash crit per weapon type |
| `windfury.icd` | other | 0 (guess **[VERIFY]**) | 0 (guess **[VERIFY]**) | Era: data tables. Check: Windfury Weapon's internal cooldown. Applied: SimData hybrid.wfIcd; Forever: data tables; the client's text: a 20 % chance of 2 extra attacks (no cooldown named). Check: Windfury Weapon's internal cooldown. Applied: SimData hybrid.wfIcd |
| `windfury.table` | other | white (guess **[VERIFY]**) | - | Era: the code's choice; no source settles white or special. Check: can Windfury Weapon attacks glance. Applied: WindfuryFires |

### Gains: stat weights, the estimate, the target

- Stat weights are measured both ways (`Sim.WEIGHT_STEP`; hit and spell hit step 2 %: against a boss the first 1 % is
  lost): `w` DPS per point added, `wd` DPS per point taken away, each with its error. Saved as
  `stat:w:err:wd:errd` (older records: the up side only).
- The estimate (≈, `Sim.EstimateDelta`): each stat on the side the item moves it; hit and crit as the simulator applies
  them (Forever: one hit stat, an item's hit rating 10 to a percent, crit apart; `Sim.AddStats` / `Rules.HitCrit`). Its error: the weights' errors × the
  stat change and half the gap between the two sides × the change (the step), in quadrature; "≈ same" inside 2 errors,
  shown "± x" like a simulation.
- Procs in the estimate: a modelled item proc (`SimData` procs `i<item>`) is worth `Sim.PROC_ESTIMATE[kind]` (extra
  attacks, school damage, a stat buff by its uptime) from what the run saw (`procCtx`: landed melee hits per second per
  hand, an average main-hand white swing, the weapons' speeds, the spell hit chance; the run record's 13th field), with
  25 % of its value as error (`Sim.PROC_ESTIMATE_ERROR`); the worn item's is taken away. An unmodelled proc keeps
  "effect not counted".
- The target (`Sim.TargetOf`, the one place that decides it): a run's `targetOffset` wins (Best in Slot's own target
  chips, "Your level" included); else by context (`Sim.ContextTargetOffset`): your level + 3 in a dungeon or a raid
  (`GetInstanceInfo`'s "party" / "raid"), your own level elsewhere; read again after a loading screen. A gain says it
  as a note (item detail and hover): "against a typical target of your level" / "against a level-N boss". When the game
  does not tell the place (the call fails or its answer is hidden) the run uses your own level and the target is a
  ranged input (`Sim.TARGET`, own level to +3) through the range pass: a gain whose sign or rank flips between the two
  is marked "±?", and its note says "target level unknown: rated against your own level".
- A weapon swap (main hand, off hand, ranged) with the variant picked for you runs its own best variant, picked as the
  base's (a two-hander against dual wield, an imbue that follows the weapon); other swaps and a forced variant share the
  base's. The gain keeps `variant` when it differs.

### Class model audit fixes (sim-physical, sim-casters)

| Rule | Where | Source |
|---|---|---|
| Cat Form attacks every 1.0 s and Bear Form every 2.5 s whatever the weapon: the paws' speed is the form's; haste = form speed ÷ the sheet's speed (never the held weapon's speed ÷ the paws') **[VERIFY Forever]** | `FORM_SPEED`, `D.ReadGame` in `SimClassesPhysical.lua` | `https://warcraft.wiki.gg/wiki/Cat_Form`, `https://warcraft.wiki.gg/wiki/Bear_Form` (Classic) |
| An item's generic "+N Attack Power" equip effect raises ranged attack power too (its spell applies aura 99 melee AP and aura 124 ranged AP); when the game reports a ranged AP stat for the item that is the ranged part; melee-only AP (`ITEM_MOD_MELEE_ATTACK_POWER_SHORT`) none **[VERIFY in game: `/dump GetItemStats` on a +Attack Power item]** | `RangedFromAP` in `Sim.lua` | client `SpellEffect` (`EffectAura` 99 / 124) of the item equip spells, `https://wago.tools/db2/SpellEffect?product=wow_classic_era`; `https://warcraft.wiki.gg/wiki/Attack_power` |
| `GetSpellBaseCooldown` gives the unmodified cooldown: Improved Mind Blast, Improved Arcane Shot and Improved Judgement always apply on top (`cdGame` is never set from it) | `Sim.ReadSpells` | `https://warcraft.wiki.gg/wiki/API_GetSpellBaseCooldown` ("the (unmodified) cooldown") |
| A cost from `GetSpellPowerCost` already has cost talents in it: Efficiency (and the casters' cost talents) only on a table cost **[VERIFY in game: `/dump C_Spell.GetSpellPowerCost(19434)` at 0/5 and 5/5 Efficiency]** | `ShotCost` in `H.Prepare` | `https://warcraft.wiki.gg/wiki/API_C_Spell.GetSpellPowerCost` (the cost you would pay now) |
| Winter's Chill: Era +2 % crit per stack on Frost spells only; Forever's talent only raises the damage of your next Cone of Cold (no variant casts it: no effect) | `MG.Prepare`, `MagePre` | client text, spells 11180 / 12579 (`https://wago.tools/db2/Spell?product=wowf`, `...?product=wow_classic_era`); `https://warcraft.wiki.gg/wiki/Winter%27s_Chill_(Classic)` |
| Destruction with Demonic Sacrifice (the DS / Ruin build): a sacrificing variant (Touch of Shadow +15 % Shadow, read from the client) | `WL.VARIANTS.destructionSac` | client spells 18789 / 18791; `https://warcraft.wiki.gg/wiki/Demonic_Sacrifice_(Classic)`, `https://warcraft.wiki.gg/wiki/Warlock_talents_(Classic)` (Ruin tier 5 Destruction, Demonic Sacrifice tier 5 Demonology) |
| Your own Battle Shout leaves the sheet as base × (1 + Improved Battle Shout) (5 % per rank), the amount the model casts; an attack power buff's live value (`C_UnitAuras.GetPlayerAuraBySpellID` `points[1]`: Battle Shout / Blessing of Might with their caster's talents) wins for every class when the client gives it **[VERIFY Forever has the call]**; unreadable -> your own shout's scale, else the base value and a run note | `W.BuffScale`, `AuraPoints` and the `BuffScale` hook in `SubtractBuffs` | `https://warcraft.wiki.gg/wiki/Improved_Battle_Shout` (Classic: +5 % per rank) |
| Buffs with a party / raid area aura give the group only those effects: Trueshot Aura 100 melee + 100 ranged AP (rank 3); Era's client also has a caster-only +200 ranged AP effect (6 / aura 124) that the model does not add either **[VERIFY in game: an MM hunter's ranged AP with the aura on and off]** | `buffs()` in `tools/gen_sim.py`; `p.tsa` | client `SpellEffect` of 19506 / 20905 / 20906 (Effect 35 vs 6); `https://warcraft.wiki.gg/wiki/Trueshot_Aura_(Classic)` (party aura) |
| Forever Shadowform: Shadow crits ×(1 + 0.5 × 2) (+100 % crit damage bonus, aura 108 / modifier 15) and Shadow spells cost 50 % less (aura 72, school mask 32); a cost read in form already has the cut; Era's Shadowform has neither | `PR.Prepare` | client text and effects of 15473 (`https://wago.tools/db2/Spell?product=wowf`, `SpellEffect`) |
| Mana per 5 from items runs while casting (not paused by the five-second rule): Paladin, Shaman, Hunter, Druid and the casters | `RegenTick` (hybrids), `ManaTick` (physical, casters) | `https://warcraft.wiki.gg/wiki/Mana_regeneration` (Classic) |
| Points per level: an effect's value = average + `EffectRealPointsPerLevel` × (min(your level, the spell's `MaxLevel`) − its `SpellLevel`), for every hybrid value (Flametongue, Windfury and Rockbiter AP, seals, judgements, Lightning Bolt, Chain Lightning, shocks), the druid's spells and the Arcane Missiles missile (its own levels: `trLevel` / `trMaxLevel`); hybrid refs carry their `level` / `maxLevel` | `At` (hybrids), `PointsAt` (druid), `C.Points`; `tools/gen_sim.py` refs / `tr` | client `SpellLevels`, `SpellEffect.EffectRealPointsPerLevel` (wago.tools, both clients) |
| Weight stats name every stat the fight uses: Enhancement Strength, Elemental / casters Spirit and mana per 5 (step 10), Paladin Intellect and mana per 5; druid per spec (melee or spell stats, never both) | `weightStats`, `Sim.WEIGHT_STEP.mp5` | — (what each model reads) |
| Flurry: a crit gives 3 charges for the next swings; the swing that crit does not use one | `UseFlurry` (warrior, shaman) | `https://warcraft.wiki.gg/wiki/Flurry_(Classic)` |
| A cat at 5 combo points with no usable finisher (Ferocious Bite below its level, Rip running in shred_rip_bite) keeps using its builder | `CatAct` | — (priority choice) |
| Bestial Wrath costs its mana; Nature's Grace starts on any spell crit (Moonfire too) | `PetAct`, `CasterAct` | client table (cost); `https://warcraft.wiki.gg/wiki/Nature%27s_Grace_(Classic)` |
| Forever Fire Power: +value % per Fire effect of yours on the target (Fireball / Pyroblast burn, Ignite, Fire Vulnerability), at most 4; value per rank as the talent table reads (`per = rank`), so its size is **[VERIFY in game: the talent tooltip at 3/3]**; Era: +value % on every Fire spell | `FireSmul` | client text of 11124 (`https://wago.tools/db2/Spell?product=wowf`); `https://warcraft.wiki.gg/wiki/Fire_Power_(Classic)` |
| Slice and Dice after the opener only at 5 combo points when it is down (a 2-point one lasts about as long as building 5 and took every finisher) | `R.Act` | — (priority choice; durations from the client text) |
| Era Bloodthirst ranks: only entries with a cost or a cooldown (the client lists its heal and proc-aura helpers under the same name) | `castOnly` in `tools/gen_sim.py` | client `SpellPower` / `SpellCooldowns` (wago.tools Era) |
| Forever Force of Will / Improved Immolate read `per = rank` (the client value is Era's per-rank value); neither is in a Forever trait tree (`TraitDefinition`) **[VERIFY]** | `TALENTS` in `tools/gen_sim.py` | wago.tools `TraitDefinition`, `SpellEffect` (wowf) |
| An unreadable ranged crit / skill stands in from melee crit / level × 5, labelled (`sources.rcrit = "melee crit"`, `sources.rangedSkill = "level"`) | `H.ReadGame` | — |

### Buff switches (SimBuffs.lua: consumables, world buffs, party buffs, target debuffs)

Every number is read from the client's own tables per client by `switches()` in `tools/gen_sim.py` (the "buff
switches" section): the spell's `SpellEffect` rows (stats, attack power, crit, spell power by school, damage done,
mana per 5, mana, haste, armor and resistances off the target, damage taken by school, flat damage taken), its
`SpellMisc` duration, `SpellAuraOptions.CumulativeAura` (stacks), `SpellItemEnchantment` (weapon oils, stones,
Windfury Totem's proc chance and spell) and `ItemEffect` (an item's cooldown and shared cooldown category), from
`https://wago.tools/db2/<table>/csv?product=wowf` and `...?product=wow_classic_era`. Forever keeps its own copies of
the world buffs under new IDs (Rallying Cry 1304452, Songflower 1304690, Warchief's Blessing 1304594, the Darkmoon
fortunes 13047xx, the Dire Maul buffs 13047xx) and its top Curse of the Elements is 1311680 (every magic school):
those are used there **[VERIFY in game: `/talod probe` lists the switch auras on you with their IDs]**. The hand
columns below are ours, each with its source.

| Rule | Where | Source |
|---|---|---|
| The switch list: top ranks, the auras totems put up (Strength of Earth 25362, Grace of Air 25360, Mana Spring 10494, Tranquil Air 25909), Windfury Totem rank 3 (enchant 564, proc spell 10610), Expose Armor at 5 combo points (`EffectPointsPerResource` × 5) | `SWITCH_LIST` in `tools/gen_sim.py` | client `SpellName` / `SpellEffect` / `SpellItemEnchantment`; `https://warcraft.wiki.gg/wiki/Windfury_Totem`, `https://warcraft.wiki.gg/wiki/Expose_Armor` |
| One flask at a time | `group = "flask"` | client text of 17626-17628 ("You can only have the effect of one flask at a time") |
| Elixirs: Forever one battle and one guardian elixir (Mongoose, Giants, Greater Agility, (Greater) Arcane, Greater Firepower, Shadow / Frost Power are battle; Greater Intellect and Mageblood guardian); Classic Era 1.12 lets elixirs of different effects stack and the same effect overwrite (agility, strength, spell power, each school) **[VERIFY both in game: drink two battle elixirs]** | `slot`, `eraGroup`, `SWITCH_RULES` | `https://warcraft.wiki.gg/wiki/Elixir` (the battle / guardian categories, and that earlier elixirs stacked unless they had the same effect) |
| Juju Power does not stack with Elixir of the Giants; Juju Might with Winterfall Firewater (Era rule) **[VERIFY]** | `eraGroup` | `https://warcraft.wiki.gg/wiki/Juju_Power`, `https://warcraft.wiki.gg/wiki/Juju_Might` |
| One "Well Fed" food buff; one Darkmoon fortune; one rune (Demonic / Dark: one shared cooldown) | `group` | client `SpellName` ("Well Fed"), `https://warcraft.wiki.gg/wiki/Well_Fed`, `https://warcraft.wiki.gg/wiki/Sayge`; client `ItemEffect.SpellCategoryID` 1153 |
| Potions share one 2-minute cooldown (category 4), runes another (category 1153), Juju Flurry 1 minute: the item's own `ItemEffect` cooldown; a switch with a shared category allows one switch | `cd`, `cat` in `SimData.lua`; `B.Resolve` | client `ItemEffect` (`CoolDownMSec`, `CategoryCoolDownMSec`, `SpellCategoryID`) |
| Used in the fight: Mighty Rage Potion and Juju Flurry at the pull and again when the cooldown is over; mana potion / rune when the mana you miss covers the most it restores (checked every 5 s), then its cooldown; restores the average of the client's range; a buff ends after its duration or with the fight | `B.Start`, `UseTick`, `B.CHECK` | — (priority choice); durations and amounts from the client tables |
| Rage items only for rage users (warrior, bear), mana items only with mana | `PowerFits` | — |
| One temporary enchant per weapon (oil, stone, poison, imbue); Windfury Totem's enchant takes the main hand from any other (a rogue's main-hand poison, a shaman's imbue, a stone) **[VERIFY]**; sharpening stones on sharp weapons, weightstones on blunt ones; none in Cat / Bear Form | `WeaponSwitch`, `WeaponFits`, `B.Resolve` | `https://warcraft.wiki.gg/wiki/Windfury_Totem` (Classic: enchants the main-hand weapon), `https://warcraft.wiki.gg/wiki/Sharpening_stone`, `https://warcraft.wiki.gg/wiki/Weightstone` |
| Windfury Totem: 20 % per main-hand hit (enchant table), one extra swing with +315 AP (Era; Forever 246) from the proc spell; never from an extra attack **[VERIFY]** | `WindfuryFire` | client `SpellItemEnchantment` 564, `SpellEffect` 10610 |
| Faction: Raid ready gives Alliance the blessings, Horde the totems (Classic: paladins Alliance, shamans Horde) **[VERIFY Forever]**; Custom lets you pick any | `faction` | `https://warcraft.wiki.gg/wiki/Paladin`, `https://warcraft.wiki.gg/wiki/Shaman` (faction-only classes until The Burning Crusade) |
| Blessing of Might and Battle Shout stack (different spells); your own Battle Shout / Trueshot Aura (in your model's rotation) makes the switch add nothing | `OWN` | client spells 25291 / 25289 (separate auras); `W.BuffScale` above |
| Sunder Armor and Expose Armor do not stack (one major armor debuff); Faerie Fire and Curse of Recklessness add | `group = "armor:major"` | `https://warcraft.wiki.gg/wiki/Expose_Armor` (Classic: does not stack with Sunder Armor) **[VERIFY]** |
| Armor never below 0; resistances never below 0 (the level-based part is not a resistance a curse removes) | `Sim.Prepare` (`max(0, armor − armorPen)`), `Debuff` | `https://warcraft.wiki.gg/wiki/Armor`, `https://warcraft.wiki.gg/wiki/Resistance` |
| Damage taken per school multiplies with every other multiplier (Curse of the Elements / Shadow ×1.1, Shadow Weaving / Fire Vulnerability 3 % × stacks, Darkmoon damage ×1.1 on every school); flat damage taken (Judgement of the Crusader) is added to the hit before the multipliers **[VERIFY]**; DoT ticks take their spell's school, Ignite's ticks not again (they come from a crit that already had them) | `Sim.SpellHit`, `Sim.Deal`, `DEAL_ALIAS` | client `SpellEffect` auras 87 / 14 / 79 |
| Forever's Shadow Weaving and Fire Vulnerability raise only their caster's damage (aura 270, "Fire damage taken from the Mage"): another player's do nothing | `B.Resolve` (`ownOnly`) | client text and effects of 15258 / 22959 (`https://wago.tools/db2/Spell?product=wowf`) |
| A priest with Shadow Weaving / a mage with Improved Scorch: another player's full stacks (5, `CumulativeAura`) stay on the target all fight and the model's own add none | `EXT`, `setup.extStacks`, `PR.Start`, `MG.Start` | client `SpellAuraOptions` |
| Percent stat buffs (Kings, Spirit of Zandalar, a Darkmoon fortune, Mol'dar's Moxie) multiply each other and apply after the flat ones (Mark of the Wild, Songflower), and scale every later point (an item's Strength) | `B.Apply`, `setup.statPct` in `Sim.AddStat` | `https://warcraft.wiki.gg/wiki/Blessing_of_Kings` ("total stats") |
| Forever's crit aura 290 (Mongoose, Leader of the Pack, Moonkin Aura, Songflower, Rallying Cry, Slip'kik's) counts melee and spell crit; Era keeps them apart (52 melee / 57 spell / 552 spell by school) | `sw_decode` | client `SpellEffect` |
| Cast speed (Forever's Warchief's Blessing and Might of Stormwind: +15 %): every cast's time ÷ (1 + it); a cast-speed buff on your sheet (the game's cast times hold it) is taken off under "None" the same way | `st.castHaste`, `plan.castMul`, `f.castMul` (casters, Ret / Elemental, druid, Aimed Shot) | client 1304594, 460939 |
| Might of Stormwind (Forever, Alliance, spell 460939): +300 health, 15 % haste to spells and attacks, 10 mana per 5 s, no effect in a raid instance: a world switch named by the client, never in Raid ready nor inside a raid instance (dropped "no effect inside a raid instance"); while it is up the sheet's swing speed and cast times hold it, so "None" takes it off (speed × 1.15), "Your current buffs" keeps it once; a hidden answer for it leaves the speed a guess (`derived.speedBuff`) | `SimBuffs` HAND, `B.Resolve`, `SubtractBuffs` | client tooltip of 460939, build 70938 |
| "None" also takes a consumable or world buff you have off your sheet (it was "with your current buffs" before) | `Sim.Buffs.AsBuff` in `SubtractBuffs` | — |
| Raid ready: a typical raid set per role (melee / ranged / caster) from the Classic world buffs and consumables; a caster's own school elixir first; rogues and shamans keep their own poisons / imbues | `RAID`, `SCHOOL_ELIXIR`, `KEEP_OWN` in `SimBuffs.lua` | `https://warcraft.wiki.gg/wiki/World_buff`, `https://warcraft.wiki.gg/wiki/Consumable` (our selection) |

### Paladin and Shaman models (SimClassesHybrids.lua)

Game first as above (stats, mana and regen through `GetManaRegen`, spell power and crit per school, talents, spells
known, cast times, cooldowns, costs) plus the imbues on your weapons (`GetWeaponEnchantInfo`, enchant IDs). From the
client tables (generated): every rank's values, the spell the text takes a number from (`refs`: Seal of Command
70 % of weapon damage and its coefficient, the Judgement damage of each seal, Windfury's attack power and two extra
attacks, Flametongue's per-swing value, Rockbiter's attack power, Holy Shock's damage spell, Forever's Consecration
damage), durations, aura periods, proc chance / charges / internal cooldown / stacks (Seal of Command's 1 s cooldown,
Stormstrike's 2 charges on Era and 1 on Forever, Clearcasting's single charge, Forever's 5 Vengeance stacks).

| Data | Where | Source online | How to refresh |
|---|---|---|---|
| Modelled spells and talents (paladin lines 184 / 594 / 267, shaman 375 / 373 / 374) | `HYBRID_MODELS`, `HYBRID_TALENTS` in `tools/gen_sim.py` | wago.tools `SkillLineAbility`, `Talent` (Era), the trait tables (Forever, below), `Spell`, `SpellDuration`, `SpellAuraOptions` (both products); what each talent does: the client text and `https://warcraft.wiki.gg/wiki/Paladin_talents_(Classic)`, `https://warcraft.wiki.gg/wiki/Shaman_talents_(Classic)` | `python tools/gen_sim.py` |
| Class stat conversions: 2 AP per Strength, 1 % crit per 20 Agility, 15 mana per Intellect, 1 % spell crit per 54 (paladin) / 59.5 (shaman) Intellect; 1/5 mana per Spirit per 2 s tick **[VERIFY]**; shamans no AP from Agility **[VERIFY on Forever]**. Intellect / Spirit are converted by the engine (one place for every class) | `HYBRID_CLASS_STATS` | `https://blizzardwatch.com/2019/06/17/wow-classic-primary-secondary-stats-attributes/`, `https://warcraft.wiki.gg/wiki/Mana_regeneration` | Edit, re-run. |
| Seal of Command: 7 procs per minute (chance per swing = 7 × speed / 60) | `HYBRID.socPPM` | `https://classic.wowhead.com/forums&topic=41068/ret-paladins-and-slow-weapons`; PPM rule `https://warcraft.wiki.gg/wiki/Procs_per_minute` | Edit, re-run. |
| Judgement of Command: half damage to a target that is not stunned | `HYBRID.judgementOfCommandShare` | client text (`$/2;`), `https://warcraft.wiki.gg/wiki/Seal_of_Command` (patch 1.9.0) | Edit, re-run. |
| Seal of Righteousness / Flametongue per swing = value × weapon speed / 100 (the client text's value/87 or /77 .. value/25 range, slowest weapons 4.0 s) **[VERIFY]** | `HYBRID.perSwingDivisor` | client text; `https://warcraft.wiki.gg/wiki/Seal_of_Righteousness` (damage over time the same at any speed) | Edit, re-run. |
| Forever Seal of Righteousness spell power per swing: 7.65 % (fast) to 12 % (slow) | `HYBRID.sorSpFast` / `sorSpSlow` | client `SpellDescriptionVariables` 1023 (wago.tools `wowf`) | Edit, re-run. |
| Era Vengeance 3 / 6 / 9 / 12 / 15 % per rank | `HYBRID.vengeanceEra` | client spells 20050, 20052-20055; `https://warcraft.wiki.gg/wiki/Vengeance_(Classic)` | Edit, re-run. |
| Windfury Weapon: 20 % per hit, two extra attacks, no internal cooldown on Era, never from its own attacks (Forever cooldown **[VERIFY]**) | `HYBRID.wfChance`, `wfIcd` | client text; `https://warcraft.wiki.gg/wiki/Windfury_Weapon` (Classic section) | Edit, re-run. |
| Elemental Focus 10 % | `HYBRID.elementalFocusChance` | client: Era `SpellAuraOptions.ProcChance`, Forever the talent's effect | Edit, re-run. |
| Flurry (shaman) 10-30 % on the next 3 swings | `HYBRID_TALENT_VALUES` | `https://warcraft.wiki.gg/wiki/Flurry_(Classic)` | Edit, re-run. |
| Consecration 1 tick a second, Flame Shock every 3 s when no period is in the tables | `HYBRID.consecrationTick`, `flameShockTick` | `https://warcraft.wiki.gg/wiki/Consecration`, `https://warcraft.wiki.gg/wiki/Flame_Shock` | Edit, re-run. |
| Buffs known not to move the sheet (seals, auras, Lightning / Water Shield) and Seal of the Crusader / Blessing of Wisdom subtracted | `NEUTRAL_BUFF_NAMES`, `HYBRID_BUFF_NAMES` | wago.tools `SpellName`, `SpellEffect` | Add a name, re-run. |

Mechanics in `SimClassesHybrids.lua` (our own code from these descriptions):

| Mechanic | Rule used | Source |
|---|---|---|
| Judgement | Era: uses the seal up (seal again: a global cooldown and the seal's mana); Forever: keeps the seal | client text (Forever: "Does not consume the Seal") |
| Seal of Command proc | a spell hit roll (it can be resisted, not dodged), then your melee crit for double damage **[VERIFY]**; no proc while no seal | `https://warcraft.wiki.gg/wiki/Seal_of_Command` (patch 1.3.0) |
| Exorcism | used only where the client's version hits any target (Forever) | client text |
| Mana | spent per cast; regen every 2 s at your out-of-casting rate after 5 s without a cast, else the in-casting rate | `https://warcraft.wiki.gg/wiki/Five_second_rule` |
| Stormstrike | Era: the next 2 Nature spells +20 % for 12 s; Forever: 150 % weapon damage, the next Lightning Bolt / Chain Lightning / Earth Shock +20 % | client text and tables |
| Elemental / Lightning Mastery (spell 16166) | Era: the next spell crits and is free; Forever: Lightning Bolt 0.5 s faster and no Chain Lightning cooldown for 15 s | client text and tables |

### Caster models (SimClassesCasters.lua: Mage, Warlock, Priest)

Read from the game (through `ns.Secret`): spell power and spell crit **per school** (`GetSpellBonusDamage`,
`GetSpellCritChance`), spell hit (`GetSpellHitModifier`), maximum mana (`UnitPowerMax`), regen out of and while
casting (`GetManaRegen`), the spells and ranks you know with their cast time, cooldown and cost, your talents, and
the warlock's pet (`UnitExists("pet")`, its Firebolt rank through `IsSpellKnown(id, true)`: language-free). `/talod
probe` prints these and a spell's text as the game writes it next to the generated base damage, to check one
against the other.

| Data | Where | Source online | How to refresh |
|---|---|---|---|
| Caster spell ranks (base points, points per level up to the rank's maximum level, per-tick and direct spell power coefficients, tick period, duration, cost, cast time, cooldown, school; Arcane Missiles' missile from the spell it triggers) | `SimData.lua` (generated) | wago.tools DB2 (`wowf`, `wow_classic_era`): the tables above plus `SpellDuration`; skill lines mage 6 / 8 / 237, warlock 354 / 355 / 593 + the Imp's 188, priest 613 / 56 / 78 (`SkillLine`) | `python tools/gen_sim.py`; spells are `MODELS["MAGE"/"WARLOCK"/"PRIEST"]`. Spell IDs 398000-499999 follow the rune-range rule ("Forever talents, the rune range and the sources" below). Forever names Curse of Agony "Bane of Agony" (both names listed). |
| Auras the models use (Fire Vulnerability, Winter's Chill, Clearcasting, Combustion, Shadow Trance, Shadow Vulnerability, the Demonic Sacrifice buffs, Shadow Weaving): value and duration | `SimData.lua` (`extra` in `MODELS`) | wago.tools `SpellEffect`, `SpellDuration` | Re-run. Forever swaps the Demonic Sacrifice buffs (18789 raises Shadow there, Fire on Era): the model picks the one whose school is Shadow. |
| Caster talents (52 rows: rank spells, Forever trait max rank, value) | `TALENTS["MAGE"/"WARLOCK"/"PRIEST"]` in `tools/gen_sim.py` | wago.tools `Talent` (Era); Forever: `TraitTree`, `TraitCond`, `TraitNode`, `TraitNodeXTraitNodeEntry`, `TraitNodeEntry`, `TraitDefinition`, `TraitDefinitionEffectPoints`, `CurvePoint`; `SpellEffect`; what each does: `https://warcraft.wiki.gg/wiki/Mage_talents_(Classic)`, `.../Warlock_talents_(Classic)`, `.../Priest_talents_(Classic)` | Re-run; Forever values are the trait curve, every one `[VERIFY]` with `alt` (see "Forever talents, the rune range and the sources"). |
| Talent values the client table does not hold usefully: Ignite 8-40 %, Arcane Concentration 2-10 %, Winter's Chill 20-100 %, Nightfall 2 / 4 %, Improved Shadow Bolt 4-20 %, Improved Life Tap 10 / 20 %, Improved Imp 10-30 % | `TALENT_VALUES` in `tools/gen_sim.py` | `https://warcraft.wiki.gg/wiki/Ignite_(Classic)`, `.../Arcane_Concentration`, `.../Winter's_Chill_(Classic)`, `.../Nightfall_(Classic)`, `.../Improved_Shadow_Bolt_(Classic)`, `.../Improved_Life_Tap`, `.../Improved_Imp` | Edit, re-run. |
| Caster stat conversions (15 mana per Intellect; Intellect per 1 % spell crit at 60: mage **59.5**, priest **59.2**, warlock 60.61 **[VERIFY in game]**, scaled by level below 60; mana per Spirit per 2 s tick: mage / priest 1/4, warlock 1/5 **[VERIFY]**). Sources disagree: the older wiki chart (mage 69.88, priest 66.45, marked outdated) is not used; Classic guides give mage 59.5 and priest 59.2 (one Wowhead page lists priest 59.5; 59.2 is the better supported) | `CLASS_STATS` in `tools/gen_sim.py` | `https://blizzardwatch.com/2019/06/17/wow-classic-primary-secondary-stats-attributes/`, `https://www.icy-veins.com/wow-classic/shadow-priest-dps-pve-stat-priority`, `https://warcraft.wiki.gg/wiki/Intellect`, `https://warcraft.wiki.gg/wiki/Mana_regeneration` | Edit, re-run. Only item swaps use them: your sheet (crit, mana, regen) is read from the game. |
| Pet scaling (the Imp: none of your stats in Classic; 5 % crit, our assumption **[VERIFY]**; its mana not modelled) | `PETS["WARLOCK"]` in `tools/gen_sim.py` | `https://warcraft.wiki.gg/wiki/Patch_2.0.1` ("All pets will now receive a percentage of their master's ... spell damage" came with 2.0.1, so Classic pets get none). Forever's client holds a pet scaling aura (`Warlock Pet Scaling`, 416189: spell damage, attack power, hit, crit, resistances) whose shares the server sets **[VERIFY]** | Edit `masterSp` once Forever's share is known. |
| Buffs the models know (forms, armors, Demonic Sacrifice: nothing moved, never "with your current buffs"); caster stat buffs subtracted (Arcane Intellect / Brilliance, Divine Spirit, Prayer of Spirit, Blood Pact) | `MODEL_BUFF_NAMES`, `CASTER_BUFF_NAMES` in `tools/gen_sim.py` | wago.tools `SpellName`, `SpellEffect` | Add a name, re-run. |

Forever's spell base values are lower than Era's for many ranks (Shadow Bolt rank 10, spell 25307: 268 against Era's 482-538; Smite rank 8 170 against 371-415; Mind Blast and Frostbolt within about 10 %). This is the client's own data, not a reading error: Forever's `SpellEffect` rows have the same row IDs, spell power coefficients and `SpellLevels` as Era, `ScalingClass` and `Coefficient` are 0 (no level-scaled value: `EffectBasePointsF` is the value itself, the average, with `Variance` the spread kept from Era's range), and only the base points and the points per level differ (Shadow Bolt 1.9 against 3.1). Whether the server adds a hidden multiplier on top is **[VERIFY in game]**: `/talod probe` prints the game's spell text next to the generated number.

Caster mechanics (our own code from these public descriptions):

| Mechanic | Rule used | Source |
|---|---|---|
| Spell damage | base (average of the rank's points, plus points per level up to its maximum level) + coefficient × spell power of the school; the coefficient from the client table (per tick for DoTs) | `https://warcraft.wiki.gg/wiki/Spell_power_coefficient`; values: the client tables |
| Spell crit | your school's crit (game) + spell-modifier talents; crits do 150 % (Ice Shards / Ruin raise the bonus) | `https://warcraft.wiki.gg/wiki/Spell_critical_strike` (patch 5.0.4 note: a 50 % bonus before) |
| DoTs | one hit roll when applied, no partial resist and no crit on ticks **[VERIFY]**; ticks = duration / period; debuffs on the target count at each tick; a new cast restarts the DoT | `https://warcraft.wiki.gg/wiki/Damage_over_time` |
| Channels | Arcane Missiles: one missile per second, each rolls hit, crit and resists; Mind Flay: one roll, then ticks | client tables (period, triggered spell); `https://warcraft.wiki.gg/wiki/Arcane_Missiles_(Classic)`, `.../Mind_Flay_(Classic)` |
| Five-second rule | regen ticks every 2 s; for 5 s after a spell that cost mana completes only the casting regen (talents, Mage Armor) runs | `https://warcraft.wiki.gg/wiki/Mana_regeneration` (patch 1.4.0) |
| Evocation | below 12 % mana: 8 s channel, regen × (1 + 1500 %) | client table (aura 110); `https://warcraft.wiki.gg/wiki/Evocation_(Classic)` |
| Life Tap | health into mana at the rank's value (+ Improved Life Tap); health is not modelled (the dummy never hits back) | client table; `https://warcraft.wiki.gg/wiki/Life_Tap_(Classic)` |
| Ignite | a Fire crit adds its share to a pool burnt over 2 ticks in 4 s (a new crit refreshes it) | `https://warcraft.wiki.gg/wiki/Ignite_(Classic)` |
| Fire Vulnerability / Winter's Chill / Shadow Weaving | stacks to 5; +3 % Fire taken / +2 % crit on Frost spells (Era only; Forever: see the audit fixes) / +3 % Shadow taken per stack (Fire Vulnerability and Shadow Weaving values from the client); duration from the client table | `https://warcraft.wiki.gg/wiki/Improved_Scorch_(Classic)`, `.../Winter's_Chill_(Classic)`, `.../Shadow_Weaving_(Classic)` |
| Combustion | +10 % Fire crit per Fire spell, gone after 3 crits | `https://warcraft.wiki.gg/wiki/Combustion_(Classic)` |
| Clearcasting / Inner Focus / Presence of Mind / Shadow Trance | next spell free / free and +25 % crit / next cast instant / next Shadow Bolt instant | client tables; `https://warcraft.wiki.gg/wiki/Clearcasting`, `.../Inner_Focus`, `.../Presence_of_Mind`, `.../Nightfall_(Classic)` |
| Improved Shadow Bolt | a Shadow Bolt crit: +4-20 % Shadow damage taken for the next 4 Shadow Bolts, 12 s (Shadow ticks in between count it too) | `https://warcraft.wiki.gg/wiki/Improved_Shadow_Bolt_(Classic)` |
| Conflagrate | needs your Immolate on the target and uses it up | `https://warcraft.wiki.gg/wiki/Conflagrate_(Classic)` |
| Shadowform | +Shadow damage (client value: 15 % Era, 10 % Forever); Forever also ×2.0 Shadow crits and half the Shadow mana cost (audit fixes); no Holy spells while in it | client table; `https://warcraft.wiki.gg/wiki/Shadowform_(Classic)` |
| The Imp | Firebolt on its own cast timer and random stream (own hit roll by level, average level resist, 5 % crit), its best rank by level or the one it knows | `https://warcraft.wiki.gg/wiki/Imp_(Classic)`; scaling: Patch 2.0.1 above |
### Rogue, Hunter and Druid models (SimClassesPhysical.lua)

Read from the game first: a rogue's weapon imbues (`GetWeaponEnchantInfo` enchant IDs), a hunter's ranged weapon
(`UnitRangedDamage`, the bow's tooltip, `GetRangedCritChance`, `UnitRangedAttack`), the pet when it is out
(`UnitExists("pet")`, `UnitLevel`, `UnitAttackSpeed`, `UnitDamage`, `UnitAttackPower` on `"pet"`), a druid's form
(`GetShapeshiftFormID`) and, in Cat or Bear Form, the paws (`UnitDamage` / `UnitAttackSpeed`). Spell durations,
damage per combo point (`EffectPointsPerResource`), tick periods (`EffectAuraPeriod`) and Ferocious Bite's damage
per extra energy (`EffectChainAmplitude`, Era) come from the client tables (`SpellDuration`, `SpellEffect`).

| Data | Where | Source online | How to refresh |
|---|---|---|---|
| Rogue / Hunter / Druid spells, talents (`MODELS`, `TALENTS` "rogue / hunter / druid" section); Season of Discovery rune spells by the rune-range rule (IDs 398000-499999, below), one spell per level | `SimData.lua` | wago.tools `SpellName`, `SpellEffect`, `SpellMisc`, `SpellDuration`, `SkillLineAbility`, `Talent` (Era), the Forever trait tables (`TraitTree`, `TraitCond`, `TraitNode`, `TraitNodeXTraitNodeEntry`, `TraitNodeEntry`, `TraitDefinition`, `TraitDefinitionEffectPoints`, `CurvePoint`); what each does: the client's text and `https://warcraft.wiki.gg/wiki/Rogue_talents_(Classic)`, `.../Hunter_talents_(Classic)`, `.../Druid_talents_(Classic)` | `python tools/gen_sim.py`. Forever values: the trait curve, every one `[VERIFY]` with `alt` (see "Forever talents, the rune range and the sources"). |
| Poisons by temporary enchant (Instant I-VI, Deadly I-V): the imbue spell's enchant and the same-named Nature damage spell | `SimData.lua` `poisons` (generated) | wago.tools `SpellName`, `SpellEffect` | Re-run. |
| Poison chances: Instant 20 %, Deadly 30 % (5 stacks) + Improved Poisons **[VERIFY Forever]** | `CLASS_HAND.ROGUE` | `https://warcraft.wiki.gg/wiki/Instant_Poison_VI_(Classic)`, `https://warcraft.wiki.gg/wiki/Deadly_Poison_V_(Classic)` | Edit, re-run. |
| Relentless Strikes 20 % per combo point, 25 energy; Seal Fate 20-100 %; Ruthlessness 20-60 %; rogue Sword Specialization 1-5 % | `TALENT_VALUES.ROGUE`, `CLASS_HAND.ROGUE` | `https://warcraft.wiki.gg/wiki/Relentless_Strikes_(Classic)`, `.../Seal_Fate_(Classic)`, `.../Ruthlessness_(Classic)`, `.../Sword_Specialization_(Classic)` | Edit, re-run. |
| Eviscerate + 3 % attack power per combo point (patch 1.12.0) | `CLASS_HAND.ROGUE.eviscerateAP` | `https://wowpedia.fandom.com/wiki/Eviscerate`, `https://wowclassicdb.com/tbc/spell/31016` | Edit, re-run. |
| Rupture's attack power share by combo points 4 / 10 / 18 / 21 / 24 %; Rip 6 % per point (24 % at 4-5); Ferocious Bite 3 % per point **[VERIFY: later-patch numbers]** | `CLASS_HAND` | `https://wowclassicdb.com/tbc/spell/26867`, `.../27008`, `.../24248` | Edit, re-run. |
| Energy: 20 every 2 s, 100 at most (+ Vigor) | `CLASS_HAND` | `https://warcraft.wiki.gg/wiki/Energy` | Edit, re-run. |
| Class stats: rogue 1 AP per Str and per Agi, 1 ranged AP per Agi, 29 Agi per 1 % crit; hunter 1 / 1, 2 ranged AP per Agi, 53 Agi per 1 % crit; druid 2 AP per Str, 1 per Agi in Cat Form only, 20 Agi per 1 % crit, 15 mana per Int, 60 Int per 1 % spell crit **[VERIFY]**, 1/5 mana per Spirit per 2 s tick **[VERIFY]** (all scaled by level below 60 like the warrior's; Int / Spi converted by the engine) | `CLASS_STATS` | `https://www.warcrafttavern.com/forever/guides/stats/`, `https://warcraft.wiki.gg/wiki/Agility`, `https://warcraft.wiki.gg/wiki/Intellect` | Edit, re-run. |
| Hunter pet: Classic pets do not scale with the hunter's stats (share of ranged AP 0 on both clients, **[VERIFY Forever]**); out of sight: 2.0 s, damage level × 0.75-1.25, AP 2 × Str − 20 with Strength by level, 5 % crit, happy 125 % **[VERIFY]**; focus 100, 5 per second; Claw 25, Bite 35 focus | `CLASS_HAND.HUNTER`; `petStats` (generated) | `https://warcraft.wiki.gg/wiki/Claw_(pet_ability)`, `https://warcraft.wiki.gg/wiki/Bite_(pet_ability)`, `https://warcraft.wiki.gg/wiki/Focus`, `https://warcraft.wiki.gg/wiki/Pet_happiness`, CMaNGOS `pet_levelstats` (creature_entry 1) and core `Pet::InitStatsForLevel` (`https://github.com/cmangos/mangos-classic`) | Edit, re-run. |
| Blood Frenzy 50 / 100 %; Nature's Grace 0.5 s | `TALENT_VALUES.DRUID` | `https://warcraft.wiki.gg/wiki/Blood_Frenzy_(Classic)`, `https://warcraft.wiki.gg/wiki/Nature%27s_Grace_(Classic)` | Edit, re-run. |

Mechanics written into `SimClassesPhysical.lua`:

| Mechanic | Rule used | Source |
|---|---|---|
| Combo points | builders add 1 on a hit (5 at most); finishers use them all | `https://warcraft.wiki.gg/wiki/Combo_points` |
| Slice and Dice | 6 + 3 s per combo point, haste from the client value | the client's text (`Spell.Description`) |
| Rupture | 6 + 2 s per combo point, a tick every 2 s, base + points per combo point | the client's text and tables |
| Rip | 12 s, a tick every 2 s, cannot crit | the client's text; `https://www.warcrafttavern.com/wow-classic/guides/feral-druid-pve-dps/` |
| Ferocious Bite | all energy: each extra point adds the client's per-energy damage | the client's text |
| Ranged attacks | one roll: miss, crit, hit; no dodge, parry, glancing or block **[VERIFY]**; crit × 2 (+ Mortal Shots) | `https://warcraft.wiki.gg/wiki/Attack_table`, wowpedia attack table |
| Auto Shot | its own timer (weapon speed ÷ quiver haste ÷ haste effects); a cast holds the next shot until it ends | `https://warcraft.wiki.gg/wiki/Auto_Shot` |
| Aimed / Multi-Shot | weapon damage at the normalized ranged speed (2.8) + ammunition + bonus; Forever: they share a cooldown | the client's text; `https://warcraft.wiki.gg/wiki/Normalization` |
| Arcane Shot | Arcane damage, ranged hit roll, no armor; spell damage by the client's coefficient | the client's tables |
| Pet | its own white table (glancing) and specials, its own crit, Frenzy haste after crits, Bestial Wrath +50 % for 18 s | the client's tables; `https://www.warcrafttavern.com/guides/wow-classic-pve-beast-mastery-hunter-guide/` |
| Cat / Bear Form | paws from the sheet in form (1.0 s / 2.5 s, the form's speed; haste from the sheet's speed against it); weapon damage does not matter on Era; Forever paws follow the weapon's DPS **[VERIFY]** | `https://kami-labs.fr/en/wow-forever/armes-druide-farouche-wow-forever/`, Blizzard forum "druid cat and bear form attack speed and damage in classic" |
| Mana | 2 s ticks: full regeneration 5 s after the last spend, the casting rate inside | `https://warcraft.wiki.gg/wiki/Five_second_rule` |
| Spell crit | × 1.5, Vengeance adds its share of the bonus | `https://warcraft.wiki.gg/wiki/Vengeance_(Classic)` |

### Sets, enchant procs, racials (SimSets.lua; `tools/gen_sim.py` "Sets, weapon enchant procs and racials")

Game first: an item's set is GetItemInfo's set ID (16th return) once the client has the item **[VERIFY Forever: `/talod probe`
prints it]**, the client tables' pieces until then; the pieces you wear are counted from what you wear; race from `UnitRace`,
racials from `IsPlayerSpell` on the racial's spell IDs; the sheet already holds every active set stat bonus, racial stat
multiplier and racial weapon skill (nothing is added to it: only what an item swap changes is).

| Data | Where | Source online | How to refresh |
|---|---|---|---|
| Set pieces and bonuses: threshold -> bonus spell -> its effects, packed per set (`sets`, `setItems`); stat bonuses (Str / Agi / Int / Spi, attack power, ranged AP, crit, hit, spell hit, spell crit, spell damage per school, mp5, weapon skill), melee-hit procs with the client's chance, +x % ability damage by class mask; everything else "effect not counted"; bonuses with no effect on a dummy that never hits back left out (armor, resistances, Stamina, healing, threat, speed, defense) | `SimData.lua` (generated) | wago.tools `ItemSet`, `ItemSetSpell`, `SpellEffect`, `SpellAuraOptions`, `SpellProcsPerMinute`, `SpellClassOptions`, `SpellMisc`, `SpellDuration` (both clients) | `python tools/gen_sim.py` (`--refresh` to fetch again). |
| What each aura / modifier number means (`SET_STAT_AURAS`, `SET_NONE_AURAS`, `SET_NONE_OPS`, `SET_MELEE_PROC` 0x4 / 0x10, `SET_SKILL_LINES`) | `tools/gen_sim.py` | `https://wowdev.wiki/Spell.dbc` (EffectAura, SpellModOp, ProcFlags), checked against each bonus's client text (`Spell.Description`) | Edit, re-run. |
| Set proc rates the client leaves to the server (chance 100 / 101): none filled (`SET_PROC_RATES` empty), those procs read "effect not counted" (e.g. Bloodfang 8-piece: "a chance", no rate) | `tools/gen_sim.py` | `https://warcraft.wiki.gg/wiki/Bloodfang_Armor` | Add a rate with its source, re-run. |
| Weapon enchant procs: Crusader 1, Fiery Weapon 6, Lifestealing 6 PPM (effects and school from the client: Holy Strength +100 Str, Fiery Weapon Fire, Life Steal Shadow leech); Icy Chill 1.6 / Unholy Weapon 3 PPM: no damage (slow, target damage down: the dummy never attacks); Demonslaying: demons only, "effect not counted" | `PROCS` | `https://warcraft.wiki.gg/wiki/Procs_per_minute`, `https://warcraft.wiki.gg/wiki/Enchant_Weapon_-_Demonslaying`; wago.tools `SpellItemEnchantment` (enchant -> proc spell) | Edit, re-run. |
| Berserking: Era 10 % melee / ranged / casting at full health (the dummy never hits: the lowest value **[VERIFY]**; the client text names one value, `$26635m1%`), 10 s, 3 min, 5 rage / 10 energy / 7 % base mana; Forever a flat 10 %, 15 s (client) **[VERIFY: a guide says 10 s]**, no cost | `RACIALS` -> `racials` | client text and SpellEffect / SpellCooldowns / SpellPower / SpellDuration; `https://www.icy-veins.com/wow-classic/race-guide-to-trolls`, `https://www.icy-veins.com/wow-forever/troll-race-guide` | Re-run. |
| Blood Fury: Era +25 % base melee attack power (UnitAttackPower's first return; no ranged, no spell power), 15 s, 2 min, 1.5 s GCD; Forever +10 % attack power, ranged attack power and spell power, 15 s, 2 min | `RACIALS` | client text; `https://warcraft.wiki.gg/wiki/Blood_Fury`, `https://wowpedia.fandom.com/wiki/Blood_Fury` | Re-run. |
| Command +5 % pet damage (the Imp's; a hunter pet read from the game already has it **[VERIFY]**); Expansive Mind Era +5 % Intellect, Forever +5 % maximum mana; The Human Spirit Era +5 %, Forever +10 % Spirit (items' stats get them; the sheet already has them) | `RACIALS` | the clients' text (`Spell.Description`) and SpellEffect auras 107 / 108 / 137 / 178 | Re-run. |
| Racial weapon skills (Human Swords / Maces, Orc Axes, Dwarf Guns, Troll Bows / Thrown on Era; none on Forever, which has crit racials instead): read from the game (sheet, skill lines), never added | - | client SpellEffect aura 98 (Era); Forever 20574 / 20597 are +1 % crit (in GetCritChance) | - |
| Not damage-relevant here: Perception (stealth detection), Stoneform (armor, immunities), Shadowmeld, Will of the Forsaken, Cannibalize, Endurance, Hardiness, Regeneration, resistances; Beast Slaying (+5 % vs Beasts: the dummy has no creature type) | - | the clients' text | - |
| Runes (engravings) and gems: probed (`C_Engraving`, item link gem fields, `GetItemGem`), noted "effect not counted" when present | `SimSets.lua` | - | - |

### Item effects and item procs (Sim.lua `Sim.ItemStats`, `Sim.ItemFx`, `Sim.ItemEffects`; `tools/gen_sim.py` "Item effects")

An item's "Equip:" stats (hit, crit, attack power, spell power, mp5, weapon skill, spell hit / crit) are spells, not
stats: the generated item rows keep them as spell ids (`e9333 e15464`), and the game's `GetItemStats` may leave them
out **[VERIFY per client: `/dump GetItemStats("item:19384")` (Master Dragonslayer's Ring, +48 attack power and +1 %
hit) on Era and Forever]**. So, per stat: the game's number when `GetItemStats` has it, else (an item the client has
loaded) the tooltip's "Equip:" lines (`C_TooltipInfo` on Forever, a hidden scanning tooltip in `Tooltip.lua` on Era),
else (not loaded, or no tooltip to read) the client tables below. An effect none of them can count makes the gain
"effect not counted" (partly unknown), never 0. Every effect of an item is looked at, not only the first.

Reads are never final (Forever client 1.60.1.70938, measured): a loaded item's tooltip can come back with only some of
its Equip lines (Hand of Justice 1 of 2 at +0 s, both at +1 s) and an item's data is dropped again later. A read with
fewer effect lines than the item has effect spells (the generated row's, or the client's list) is not complete: the
row's stats fill in what is missing and the gain is marked. The fullest read so far is kept and never replaced by a
read with fewer lines; it is read again after `Sim.KEEP_SECONDS` (5 s) or when `GET_ITEM_INFO_RECEIVED` names the item.
Forever reads `C_TooltipInfo` only (a hidden tooltip there carries other addons' lines); Era's scanning tooltip counts
only the game's Equip / Use / Chance on hit lines.

Forever's `C_Item.GetItemStats` carries Equip effects as stat keys (measured): 19384 `ITEM_MOD_ATTACK_POWER_SHORT` 48 and
`ITEM_MOD_HIT_RATING_SHORT` 10 (its tooltip "1.0%": 10 rating = 1 % hit, read so; the item's spell hit is its hit), Hand of
Justice attack power 12, "damage and healing up to N" `ITEM_MOD_SPELL_POWER_SHORT` N (N spell damage and N healing: no
1/3 rule), `ITEM_MOD_EXPERTISE_RATING_SHORT` 10 (tooltip "1.0%"). Each stat is taken once: the game's key first, the
tooltip's line only where the keys lack it. Rating keys pass on raw under keys of their own (`hitRating`,
`critRating`, `spellHitRating`, `spellCritRating`, `expertiseRating`); the rating-to-percent rule belongs to the
simulator's rules, and until those are merged a temporary adapter converts with the measured scales: hit 10 = 1 %,
crit 14 = 1 % (two items), spell hit and spell crit as hit and crit **[VERIFY]**. School damage keys
(`ITEM_MOD_NATURE_DAMAGE_DONE_SHORT`, `..._FIRE_...`, measured on 2564 and 13007) are that school's spell damage. Healing
alone counts as 1/3 spell damage, said apart ("its healing counted as 1/3 spell damage"). Weapon skill keys
(`ITEM_MOD_AXES_SHORT` ...) are that skill; keys the simulator does not model (expertise,
`ITEM_MOD_PHYSICAL_DAMAGE_DONE_SHORT`) mark the gain.

Completeness: a loaded read is complete only when its keys hold every stat the item's `x:` list names, and, for a `z`
item with keys of its own, every stat its Classic row's spells give (one key is not all of them). An incomplete read is
never kept (worn memos, Loot's items, saved simulations measured with it are measured again). A complete read is kept
for the session: item data can drop again seconds after a full read (a zone change, login, level-up or gear change;
timing **[VERIFY]**), and a later "not loaded" neither drops nor marks it, nor asks the game again. A `z` item still not
loaded about 10 s after its one load request (at most one request a second over all items) "may not be in the game
yet (Classic stats shown)" for the session (21801-21804, 19908, 20258, 19921, 20259 and 22988 measured never to load). A tooltip the game would not give, or a secret
line, is "unknown"; with no tooltip read and no row, a missing `GetItemSpell` (or one that names nothing) is "unknown".

| Data | Where | Source online | How to refresh |
|---|---|---|---|
| What each item effect spell does, per client (`fx[spell]`: `s:` stats, `f:` feral stats, `n` nothing to count, `p` a proc, `m:` counted and marked, `x:` not counted and why), for every Equip / Chance on hit spell of the generated gear rows | `SimData.lua` (generated) | wago.tools `SpellEffect`, `Spell` (text), `SpellMisc`, `SpellDuration`, `SpellAuraOptions`, `SpellProcsPerMinute`, `SpellName` (both clients); aura numbers as for sets (`SET_STAT_AURAS`, Era's spell crit 552, `ITEM_NONE_AURAS`, `HIT_NONE_AURAS`) | `python tools/gen_sim.py`. |
| Feral attack power ("+N Attack Power in Cat, Bear, and Dire Bear forms only", client text): counted for a druid in Cat or Bear form only (`GetShapeshiftFormID` 1, 5, 8 **[VERIFY Forever]**), 0 by rule otherwise (known, not unknown); a stat limited to another form is not counted. The cached tables have no `SpellShapeshift`: the client's text names the forms | `feral` in `items_post`; `IsDruid` in `Sim.lua` | the clients' `Spell.Description` | Re-run. |
| An item's effect spells where the client lists other ones than the generated row (`itemFx`), Use effects (`u`) included. An item in the client's `ItemSparse` is known to it: with no effect row, its effects are what the client says (none, or stats of its own), never the generated (Classic) row's. Spells and flags are whole space-separated tokens (`x:int.mp5.sta` is three stats, never a spell 5). Flags after the spells: `x` stats of Forever's own (`x:ap.hit...`: the stats Forever's item table names; a loaded item's read is complete only once `GetItemStats` holds each, else the gain is marked); `w` the client list points at no `ItemEffect` row; `y` a client list that keeps some effects drops a stat spell of the row; `z` a Forever item with Equip stats missing from the `ItemSparse` export (about 2,700 of the 4,500 gear rows are): the row's Classic stats are counted and the gain marked ("Classic stats used (Forever's may differ)", marked ±?, only while the item is not loaded: a loaded item's `GetItemStats` keys are Forever's own values, measured on every loaded item with stats). The generator prints the counts; its output does not depend on Python's hash seed | `SimData.lua` | wago.tools Era `ItemEffect` (ParentItemID), Forever `ItemXItemEffect` + `ItemEffect`, both clients' `ItemSparse` | Re-run. |
| Forever turned many Equip spells into item stats of its own (`ItemSparse.StatModifier_bonusStat`: 31 hit, 32 crit, 38 attack power, 43 mp5, 45 spell power, 41 / 42 healing / spell damage ...; e.g. Master Dragonslayer's Ring: Stamina, attack power, hit rating and no Equip spell), valued from an item-level budget the tables do not state. Such an item (any stat kind besides 1, 3-7, 12-15, 50) the client has not loaded is "effect not counted" (`itemFx` ending in `x`); once loaded, `GetItemStats` gives them **[VERIFY: the key names and whether hit / crit come as ratings or percent on Forever]**. Era's `ItemSparse` holds no such stats | `FOREVER_ROW_STATS` in `tools/gen_sim.py` | wago.tools `ItemSparse` (both clients) | Re-run. |
| Forever: bonus healing gear also gives 1/3 as much spell damage (healing-only Equip spells and "Increases healing done ... by up to N" lines count N/3 spell power), counted and marked (`m:rule`) **[VERIFY the rounding and the tooltip text]**; its "+1 % hit" spells carry a spell hit effect too (one hit stat): a loaded item's spell hit is its hit when the game gives none **[VERIFY]** | `tools/gen_sim.py` `items_post`, `Sim.lua` `EquipLine` / `Sim.ItemStats` | Blizzard's Forever deep dive panel recap, `https://news.blizzard.com/en-us/article/24303313`; the clients' `SpellEffect` | - |
| Item procs (`procs["i<item>"]`), each with its rate's source (`src`): an Equip proc aura (42) on a melee hit with the client's rate (`ProcChance` under 100 or `SpellProcsPerMinute`) and internal cooldown (`ProcCategoryRecovery`): `client`; a Chance on hit spell: the client's rate where it has one (`client`), else (no `SpellAuraOptions` row, or 100 / 101, placeholders) the item's procs per minute from CMaNGOS `item_template.spellppmRate_N` (`cmangos`); the hand table: `wiki` (Hand of Justice: Era `client`, Forever `hand`). On Forever a rate that is not `client` is counted and the gain marked partly unknown ("its proc rate is assumed") **[VERIFY]**. Kinds the engine runs: extra attacks, magic-school damage or a health leech, a buff on you of Strength / Agility / attack power / crit / melee haste with the client's duration. A proc with no rate, physical damage, a damage-over-time part, a debuff on the target the engine does not model, a buff of another stat or one with no duration is "effect not counted" | `SimData.lua` (generated); `PROC_STAT_AURAS`, `HIT_NONE_EFFECTS` in the generator | wago.tools tables above; CMaNGOS Classic `item_template` (`https://github.com/cmangos/classic-db`) | Re-run. Hand-table procs (`PROCS`) win over these; a weapon enchant's hand spell must be its `SpellItemEnchantment` row's (the generator stops otherwise, also when the row is missing). |
| "Equip:" line patterns (English only **[VERIFY other languages: a line that matches none is "effect not counted"]**): "Improves your chance to hit / get a critical strike (with spells) by N%", "+N Attack Power", "+N ranged Attack Power", "+N Attack Power in Cat, Bear, and Dire Bear forms only", "Increases damage and healing done by magical spells and effects by up to N", "Increases damage done by <School> spells and effects by up to N", "Restores N mana per 5 sec", "Increases healing done by spells and effects by up to N", "Increased <weapon skill> +N"; nothing to count: dodge, parry, block, defense, resistance, speed, health regeneration, stealth, gathering skills; not counted first: "when fighting", "against", "targets", "your pet"; "Chance on hit:" and "chance on ... extra attack" lines are the item's proc (counted when it has one), "Use:" lines are not counted | `EQUIP_TEXT`, `EQUIP_NONE`, `EQUIP_NC` in `Sim.lua` | the clients' `Spell.Description` of the item spells (e.g. 15464 "Improves your chance to hit by $s1%.", Forever "${$s1}.1%") | Edit. |
| The stat weights' ≈ estimate leaves out an item proc the simulator runs: such an item (or one replacing it) needs its own simulation (Loot page "needsSim"; Best in Slot's quiet estimate gives none) | `Loot.lua` `Estimate`, `LootBis.lua` `B.EstimateQuiet` | - | - |

### Best in Slot search: choosing items (LootBis.lua)

| Rule | Where | Why |
|---|---|---|
| The leaders' full sims run on a seed block of their own (`B.FULL_BLOCK`), not the short pass's fights | `FullPhase` | The short pass's luck picked them. |
| The set phase's picks (each slot, a weapon change as one) are checked against what you wear on a seed block of their own (`B.SET_BLOCK`), the slots spread over `B.CHECK_BLOCKS` = 4 blocks (`Sim.Execute` `blocks`: each with its own copy of your gear's fights) so one lucky block does not make every slot firm: past 3 errors kept, 2-3 errors kept as a close call (runner-up: what you wear), else back to what you wear (`B.CheckVerdict`). The slot's figure is that check's (paired, not the figure that picked it) | `CheckSet` | A pick's own fights would reproduce the luck that picked it. |
| Improvement rounds compare every move on the set's fights (seed `tune.seed`); a winner needs 3 errors (`B.WIN_ERRORS`; 2 when a round has at most `B.FEW_MOVES` = 3 moves, `B.RoundBar`) | `Improve`, `Wins` | At 2 errors about one zero-gain move in 40 passes on noise alone. |
| A round's winner (and the pair / triple built on it) is checked on one seed block per round (seed + `B.VERIFY_BLOCK` x round), with the same verdict as the set check; a close call there is flag `c` | `Improve`, `Take` | As above. |
| The final set is measured on another seed block (`B.FINAL_BLOCK`), with your gear's rotation | `Improve` (`Final`) | The set's DPS is not optimistic. |
| A slot whose pick, or the item it replaces, has an effect the simulator does not count, or whose swap gains or loses an uncounted set bonus, says "effect not counted" (flag `x`); the total line and For you's card then carry the unknown mark (saved field `p`) | `Conclude` | As Loot.Gain says it for one item: never silent. |
| For you's card: "+x.x% ± y.y to go" (the ± part in t4; "+x.x% +? ± y.y to go" when partly unknown), green only past 2 errors above what you wear, else muted | `LootUI.lua` set card | A total inside its error is no measured upgrade. |
| Add my Best in Slot: a close call, or a pick within 2 errors of what you wear ("≈ same", it may still be an upgrade), is added with the note "Best in Slot (close call)"; a pick whose slot leaves out an effect: "Best in Slot (effect not counted)" (both: "Best in Slot (close call, effect not counted)") | `B.AddBisToWishlist`, `B.WishNote` | Never drop a possible upgrade, never add one unmarked. |
| Every pick shows its own check's figure, a pick an improvement round re-adds too; the set check runs one seed block per pick up to `B.CHECK_BLOCKS` (more picks share blocks); the For you card counts close and "≈ same" picks apart ("N + K unsure"); a slot's hover says whose effect it leaves out (the pick's reason, "your worn item's effect is not counted", or the set bonus's); an off hand a two-hand pick empties is checked too | `Take`, `CheckSet`, `SetCardData`, `Conclude` | - |
| Every pick is checked, however far ahead its main-run figure stands; no pick is kept on its main-run figure alone | `CheckSet`, `Improve` | A rare large loss on one fight is not hidden by a strong mean. |
| Forever's spell keys: `ITEM_MOD_SPELL_DAMAGE_DONE_SHORT` read as it is, `ITEM_MOD_SPELL_HEALING_DONE_SHORT` alone gives 1/3 as spell damage (marked), `ITEM_MOD_SPELL_POWER_SHORT` for damage and healing (Staff of Westfall: damage 16, healing 48, measured) | `GameStats` in `Sim.lua` | - |
