# TALOD trace map

Where to look when something in TALOD breaks: which file a page, a command, an event or a saved key
belongs to, how data gets from the game into a window, and where errors land. For developers and
future debugging. The suite-wide map (how TALOD's data reaches TALOA, the guild site and TALOE) is the
suite's root `TRACEMAP.md`; the data sources TALOD copies from the web are in `docs/DATA.md`.

Kept current by `tools/tracemap-check.ps1` at the suite root: the block at the end of this file says
which files the map must cover and name. Change the code, then change this map in the same commit.

## 1. Shape

- WoW addon, Lua 5.1, one namespace table `ns` shared by every file. Two clients from one TOC
  (`## Interface: 16001, 11509`): WoW Forever and Classic Era (`ns.IS_FOREVER` / `ns.IS_ERA`).
- Load order is `TALOD.toc` order. `Brand.lua` loads first (every name: `ns.NAME`, `ns.DB_NAME`,
  `ns.COMM_PREFIX`, `ns.VERSION_CHANNEL`); `Main.lua` loads last and routes everything.
- Modules plug in with `ns.RegisterModule(name, { defaults, init, tick, refresh, events,
  playerEvents, onEvent, slash })` (`Compat.lua`).
- Saved data: `TALODDB` (account-wide, `ns.DB()`), every store defined in `Store.DEFS` (`Store.lua`).
  Old data can move to the load-on-demand archive addon `TALOD_Archive` (`TALODArchiveDB`).
- Slash command `/talod` (words and aliases in `Commands.lua`; the `SLASH_TALOD<n>` globals are set
  in `Main.lua`). Key bindings: `Bindings.xml`.

## 2. Entry points and call paths

```
ADDON_LOADED      → Main: defaults merged → Store.Load() (legacy keys, migrations, checks, seal digests)
                  → every module's init, in TOC order
game event        → Main frame → routes[event]: Spotter.OnEvent first, then each module.onEvent (TOC order)
UNIT_* (player)   → Main's unit frame → module.playerEvents
OnUpdate 0.25 s   → BeginTickReads → Spotter.Tick → every module.tick → EndTickReads
Spotter emits     → "spotted"(entry, source, isNew, revealed) → Alerts, Journal, Fishing
                  → "rekeyed"(entry, oldKey, newKey, listed, f) → Alerts.OnRekeyed, Journal.Rekeyed
/talod <words>    → Cmd.Parse (Commands.lua) → Main.Run(id, rest, nav) → Nav.Go(page, tab) or module.slash(id, rest)
minimap button    → Minimap.lua → Nav.Go / Options.Open
page shown        → Nav.Go(page, tab, view, arg) (Navigation.lua, Nav.PAGES) → module ShowPage
data for a window → writers call Data.Changed(source) → Data.lua memo / job → the page's Data.Watch
PLAYER_LOGOUT     → every module → Store.SealAll() last
```

Everything a module runs goes through `ns.SafeCall` (`Compat.lua`); a failure is logged, not raised.

### Pages

| Page key | Built by | Settings section |
|---|---|---|
| `home` | `Navigation.lua` | general |
| `enemies` | `Journal.lua` (`ns.EnemiesUI`), census tab from `Census.lua` | enemies |
| `fishing` | `FishingUI.lua` (+ `FishingGoals.lua` Goals tab) | fishing |
| `groups` | `GroupsUI.lua` | groups |
| `gear` | `GearUI.lua` (+ `Enhance.lua` Enhance tab) | gear |
| `prof` | window in `GearUI.lua`, tabs in `ProfessionsUI.lua`, Skills tab from `Skills.lua` | professions |
| `gold` | `EconomyUI.lua` | gold |
| `ah` | `MarketUI.lua` with parts from `AuctionDeskUI.lua` | ah |
| `recruit`, `members`, `endofday` | `GuildUI.lua` (`endofday`: `ns.EndOfDayUI`, the export view from `ExportUI.lua`; officers only in the list, was the Members tab members/export, which `Nav.MOVED_TABS` still routes there) | guild |
| `audit` | `AuditUI.lua` | audit |
| `loot` | `LootUI.lua` | loot |
| `settings` | `Options.lua` | (itself) |
| `about` | `Changelog.lua` (What's new, Commands), `Credits.lua` | none |

`Nav.PAGES` in `Navigation.lua` is the source of truth; `tests/ui_map.lua` holds the same map as
data and `tests/scenarios_ui_map.lua` checks every route. Floating pieces (`Nav.FLOATING`, routes
`float/<key>`): `panel` (`Panel.lua`), `flag` (`Safety.lua`), `hud` (`FishingUI.lua`), `mini`
(`GuildUI.lua`), `tracker` and `queue` (the crafting queue's window; both `CraftTrackUI.lua`), `scan` (`AHHelper.lua`), `simbar` (the Best in Slot search's
progress bar, `LootBis.lua`, setting `lootSimBar`), all with `Style.FloatBar`; `mappins` (dungeon entrance pins
on the world map, `LootPins.lua`, setting `lootMapPins`) is an On screen switch with no bar.

## 3. Modules (TOC order)

| File | Role |
|---|---|
| `Brand.lua` | The addon's name and every name built from it; brand textures (`ns.MEDIA`, `ns.TEX`) |
| `Commands.lua` | Slash words, aliases, help lines, grammar (`ns.Cmd`, `Cmd.Parse`) |
| `Compat.lua` | Client detection, secret-value reads (`ns.Secret`), `ns.SafeCall` and the error log, `ns.RegisterModule` |
| `Core.lua` | Defaults, range brackets, enemy facts, threat score, money formatting, unknown values |
| `Store.lua` | `Store.DEFS`, `Store.Load`, migrations, quarantine, parked and kept copies, packing, character numbers (old-key claimants split a full name at the first hyphen: `econ2a_hyphenated_realm_claimant`; one character on two numbers is joined in every store that tags a number, `Store.RECHAR`, packed fields included: `cov1_join_tags_every_store`); your realm, never empty (`Store.Realm`: the game's, else the GUID's server on record, else the normalized name on record: `realmless_game_blind`, `realmless_normalized`, `realmless_waits`), tamper seals, `/talod data` |
| `Style.lua` | Shared look: windows, lists, tabs, floating bars, menus, notices. `Style.List`: a row with `cols` and no row button (a title row: `opts.columns` or a header item with `cols`; or a row `opts.rowButton` skips, e.g. a Plan step without Craft) keeps the button's room (`opts.rowButtonWidth`, default 80, + 6) empty, so each title and cell stays in its column; rows without `cols` keep their width. A tag cell is cut inside its column (`Style.Tag` `maxW`, `tag.cut`; `export_v66_state_tag_fits_column`). A row's text stops 6 before its columns and its button (cut with "..."; a cut line with no tooltip of its own shows whole in one) (`export_headers_over_cells`, `plan_cost_one_column`, `plan_cost_built_plan`, `list_row_button_room`, `list_text_stops_before_button`, `plan_make_text_before_craft`); dark text on the accent fill (primary buttons, accent tags) without the font's shadow, inline in the tag's Set and the button's Paint (`Style.DarkOnAccent`; no call or field per paint, for the Loot UI open/work budgets) |
| `Utils.lua` | Copy box (`ns.Utils.Copy`, raised over the window that opened it), shared helpers |
| `Tooltip.lua` | Tooltip builders, lines under the game's item tooltips |
| `Data.lua` | The one path from big logs to windows: sources, signatures, memos, background jobs |
| `Navigation.lua` | Pages, Home, Go to, main window size and place; `Nav.MOVED_TABS` (a tab that became a page) |
| `Outbox.lua` | The only sender of whispers and invites (pace, throttle hold, queue) |
| `Spotter.lua` | Nearby enemy list, the "spotted" / "vanished" / "rekeyed" events |
| `Alerts.lua` | Enemy-spotted alert rules and sounds; crowd summary (`alertCrowd`, `C.CROWD_WINDOW` / `C.CROWD_AT`: leading edge, loud and KoS one by one, counts from `Spotter.nearby`, `scenarios_alert_crowd.lua`) |
| `Journal.lua` | Sightings, kill-on-sight / avoid lists, notes; the Enemies page |
| `Plates.lua` | Nameplate badges, target readout (Blizzard, Plater, EllesmereUI plates) |
| `Overview.lua`, `OverviewUI.lua` | Overview data and its window |
| `Panel.lua` | Enemies-nearby panel, secure click-to-target. The target buttons sit on their own holder (`TALODPanelClicks`, on UIParent, hidden by the game in every fight), placed by each row's screen position out of combat and never anchored to the panel, so the panel grows, shrinks and moves in a fight; should the panel still be protected in a fight, its layout waits for the end (`Panel.pendingLayout`). Saved check `panelCombatCheck`: lockdown and protection at each fight's start, last 5 (`fix9_panel_in_combat_era`, `fix9_panel_in_combat_forever`, `fix9_layout_waits_when_protected`, `fix9_combat_check_saved`, `float_secure_untouched`, `overview_name_click_era`). The buttons leave with the panel on any hide (`OnHide`, queued in a fight) and follow a drag at once (`OnDragStop`) (`fix9_buttons_follow_panel_hide`, `fix9_buttons_follow_drag`). Footer: one line inside the panel; in a fight one string after the combat tag (the target line, else the hint), cut with "..." and whole in a tooltip (`fix9_footer_one_line_era`, `fix9_footer_one_line_forever`, `overview_traces_era`) |
| `Safety.lua` | PvP flag indicator and warnings |
| `Options.lua` | The Settings page, widgets, setting bindings (built on its first open a part per frame, nothing at login, its section cleared over each pause; a section or search builds the rest at once; an open refreshes each control once, the changed marks only on a change; `perf2_settings_first_open_frame`, `perf2_settings_spread_build_keeps_homes`). The settings tour (module `Intro`, `ns.Intro`, saved key `introSeen`): opens once a few seconds after a login while `introSeen` is false, never in combat (waits for PLAYER_REGEN_ENABLED); closing it any way sets `introSeen`; Settings › General › Take the tour and the `intro` command open it again; its switches are quick switches bound at `intro`, writing the same keys as their Settings rows (`intro_*`) |
| `Archive.lua` | Load, put and read entries in `TALOD_Archive` |
| `Cleanup.lua` | Cleanup rules, automatic cleanup, memory cap |
| `Census.lua` | Player census points and cells for heat maps |
| `Conditions.lua` | Talents, passives, form, enchant, buffs read for gear snapshots |
| `Gear.lua`, `GearUI.lua` | Gear snapshots, ledger, item sources (an item's source found in a packed record by its link field, `Store.FieldToken`: `cov1_gear_source_from_packed`); Gear and Professions windows |
| `Skills.lua` | Skill lines and the skill-up log |
| `EnhanceData.lua`, `Enhance.lua` | Generated enhancement data; enchants and kits that fit your gear |
| `Prices.lua` | AH prices seen, ladders, own listings, bids (item results the game calls not whole are saved as a part, `econ4_modern_bids_partial`), price history (Auctionator fallback); no realm-faction key without a realm, and data older versions saved under "-Faction" moved to its realm over a few frames (`Prices.FixRealmless`; whose data it is, `Prices.RealmlessOwner`: every character that saved without its realm must name the same one, through `noRealm`, its join or its GUID's server, one that names none lets it stand only when it is also the only realm on record; else the only realm on record when none can: `realmless_moves_home`, `realmless_ambiguous_waits`, `realmless_foreign_server_waits`, `realmless_two_servers_wait`, `realmless_only_realm_no_guid`, `realmless_noted_me_and_other_wait`, `realmless_unknown_server_first_waits`, `realmless_server_names_among_two`, `realmless_two_realms_no_guid_wait`, `realmless_unnamed_with_guided_waits`, `realmless_unnamed_with_guided_one_realm`) |
| `ProfessionData.lua`, `Professions.lua`, `ProfessionsUI.lua` | Generated recipe data; leveling planner, known recipes saved with their spell ID (`skills[char].recipes`, else `true`; contract TC01), crafting log, buying costs by the profit price rule (`Prof.BuyCost`: fresh ladder, at most, usual, Auctionator, never the Wowhead average); Professions tabs (Profit shows each price's basis and mark; In my bags is "Worth making?": Sure? / Vs selling / Make columns and the receipt, `Page.ReceiptRows`, with Track it, Craft N (one `Prof.Craft` with the count), Search and Prices; `Page.OpenProfitBags`; `econ3_*`) |
| `Market.lua` | Market statistics, sale value, deals, crafting profit and the profit price rule (`FreshLadder`, `UsualPrice`, `SellPrice`, `BagPrice`, `TotalMark`, `BasisText`); make it or sell the materials (`WorthMaking`: both sides after the cut, the Sure? word; `BatchProfit`'s split names the units past the listed supply that count at the vendor, `econ3_bags_list_ledger`) and the terms' plain words (`Market.TERMS`); your sales per item (`MySales`: a listing past its end is `overdue`, not `listed`; `econ2a_listed_now_not_past_end`); the LootChat and SellJunk modules |
| `PriceChart.lua` | Price graph with volume |
| `MarketUI.lua` | The Auction House page (Sell: "Why this price?" card, `UI.WhyRows`; `UI.OpenSell(id, from)` with the craft tracker's notice and Back to Profit; Sell junk's Sold / Always sell / Never sell rows prepared by the background warm-up, `UI.FormatJunkRows`) |
| `CraftTrack.lua`, `CraftTrackUI.lua` | Craft route planner and its tracker (product value's source `valueSrc` / `atVendor`: vendor money is not "after the cut"; `econ2a_tracker_vendor_words`); Max sets the count from the bags, `Track.MaxCount` / `Track.OnePerClick`, `crafttrack_max`); once made, Sell it opens AH › Sell with the product picked. Crafting queue (D-1980..1984): `db().craftQueue[char]` = { { id, n, made } }, `Track.QueueAdd` / `QueueMove` / `QueueSetCount` / `QueueRemove` / `QueueClear` only change the list; `Track.QueueStatus` = rows in order plus what the whole queue still buys (bags used in order, earlier products count); `Track.QueueStep` = one press, `Professions.Craft` for the first entry (refused in combat, while `Track.QueueBusy`, on an unknown recipe); `Professions` UNIT_SPELLCAST_SUCCEEDED → `Track.QueueCrafted` counts made crafts, a full entry leaves with one chat line; window `ns.CraftQueueUI` (Queue it in the tracker, `/talod queue [next]`, piece `queue`); `craft_queue_*` |
| `AHHelper.lua` | AH scan panel, full scan, one search per click |
| `AHQueue.lua` | Auction queue panel beside WoW Forever's Auction House (D-1990..1996, setting `ahQueuePanel`, session only): `Q.AddUndercut` (cancels for your live auctions `AuctionDesk.Standing` shows undercut at a fresh look) and `Q.AddReposts` (posts at `Market.PostPrice` for items in `Q.Back()`: this session's cancels and Auction mail's expired / cancelled letters) only build the list; `Q.Step` = one press, one `C_AuctionHouse.CancelAuction` / `PostCommodity` / `PostItem`, checked against the house and the bags first; AUCTION_CANCELED / AUCTION_HOUSE_AUCTION_CREATED take the step off; emptied at AUCTION_HOUSE_CLOSED and PLAYER_REGEN_DISABLED; `ah_queue_*` |
| `MailCollect.lua` | Auction mail panel beside the mailbox (D-1985..1989, setting `mailCollectPanel`): `Mail.List` = the Auction House's letters by `Economy.DescribeMail` (sold, outbid, won, expired, cancelled; never COD, a player's, pending or unknown), `Mail.Step` = one press, one `AutoLootMailItem` (else `TakeInboxMoney` / `TakeInboxItem`), waits for MAIL_INBOX_UPDATE; bags full stops item letters; expired / cancelled items → `AHQueue.CameBack`; one chat line at MAIL_CLOSED; `mail_collect_*` |
| `AuctionDesk.lua`, `AuctionDeskUI.lua` | Listings vs market, reset plans, deposits (`Desk.DepositFor`: the minimum per auction, a non-stacking item one auction a unit; the learned share leaves out minimum-only posts; `econ4_deposit_per_auction`); their AH page parts; My auctions Group identical (`ahMineGroup`: range applied before grouping, `UI.MineResult` the one sum, `my_auctions_group_identical`) |
| `Economy.lua`, `EconomyUI.lua` | Money and bag changes by context (each line's kind basis `kb`: open / closed window guess, trade, letter, action, none; `Economy.KindBasisText`; `econ4_kind_basis`), auctions posted → sold; the Gold page (Overview's "Where it came from": a source clicked shows the items behind it, `Economy.Behind` (an item's money only from lines it is alone on; several-item and no-item lines summed apart, so the rows add up) and `Economy.SoldSince` for auction sales, an item opens its Prices or `UI.ShowLines`, counts as "gave x9" and its hover's money as text (`FormatMoney`'s `text`), `econ6_gold_drill`; all-characters days before a character's first reading keep a `part` of `have` / `of` characters, drawn faint, never compared with a total, `econ2a_gold_chart_keeps_history`; Trades counts players by `Economy.PartnerKey`: the name from `Economy.Partner`, your realm added to a bare name, split at the first hyphen after `Guild.Normal` as `IsOwn` (a realm may hold one), `econ2a_trades_count_players`, `econ2a_trades_same_player_with_realm`, `econ2a_hyphenated_realm`, `econ2a_hyphenated_realm_own`, `econ2a_hyphenated_realm_forever`) |
| `Fishing.lua`, `FishingUI.lua`, `FishingData.lua`, `FishingSafety.lua`, `FishingGoals.lua`, `FishingGear.lua` | Fishing log, HUD, generated zone data, safety, goals, gear and lures. The HUD's secure buttons (apply lure, lure again, weapon row) are placed by the HUD's or the row's screen edges (`FishingGear.PlaceOverRow`), never anchored to the HUD, so the HUD can change in a fight (`fishing_gear_lure_button`, `fishing_safety_weapon_row`, `secure_no_restricted_calls_in_combat`); they leave with a hidden HUD and follow a drag of the HUD or of the docked Overview at once (`fix9_hud_buttons_follow`) |
| `Guild.lua` | Recruits, invites, roster diffs, event log, promotions, cold recruit records (a clear no after an earlier yes is never marked by itself, `Guild.YesForNo`: `guild_autono_earlier_yes_kept`); realms learned from names the server wrote (`Guild.SplitServer`: Forever's "First Surname-Realm" splits at the first hyphen, so a realm with a hyphen is learned whole, `econ2a_hyphenated_realm_forever`) |
| `GuildSync.lua` | Sharing between members over addon messages (consent, officer ranks, wire format at the top) |
| `GuildActivity.lua` | Guild chat activity per member (officers only) |
| `GuildChat.lua` | Guild chat kept for the session export (officers only, off by default; a receipt moves the cursor and keeps the lines, `liveL` marks what the live site confirmed, `GC.Confirmed`, `GC.TidyConfirmed`, and at the cap confirmed lines go first, D-2337 / Review R2) |
| `GuildBank.lua` | Guild bank gifts (module `GuildBank`, on by default, switched on once for older saves (`guildBankRecordOn`), Settings > Guild > Roster): deposits read from the guild bank window's money and item logs (`Bank.ReadLogs`, `Bank.Opened`), and gold and items taken from mail or given in trade by members on the guild's bank character (`Bank.Taking`, the trade hooks); slots and log counts only from the client's own constants (`guild_bank_client_constants`); `Bank.Totals` and `Bank.Gifts`; sent in the End of day export (TALOD-BANK v1, D-2100): window records keep `p` (to the hour or day), every record a number `q` (`b.seq`), `Bank.Unsent`, `Bank.UnsentCount`, `Bank.MarkSent` (receipt part B; `s` = sent, nothing deleted); Tidy up archives sent gifts (`arc`, `Bank.Archivable`, `Bank.Archive`, `Bank.EachArchived`), the cap drops archived gifts first |
| `GuildUI.lua` | Recruit and Members pages, guild mini window |
| `Audit.lua`, `AuditUI.lua` | Members' statistics, gold flags, reviews |
| `Groups.lua`, `GroupsUI.lua` | Party / raid records and the Groups page (archived records, `Groups.IsArchived` / `Archive` / `Restore`, are left out of History and counted in its footer; `Groups.Trim` drops archived records first) |
| `GuildTrack.lua` | Ten-minute roster reads (module `GuildTrack`, on by default, switched on once for older saves (`guildTrackRecordOn`), officers only, Settings > Guild > Roster, `guildTrackRecord`): every `ASK_GAP` (600 s) asks for the roster (`Guild.RequestRoster`) and keeps one read from Guild.lua's own member list once it is read after the ask (`Track.Check`, `Track.Snapshot`: online members, sorted `Name^Realm^CLASS^level^zone`, the reader in it); `Track.Keep` (reads under `MIN_GAP` 300 s apart not kept; `MAX_WAIT` 2016, oldest dropped and counted); sent in the End of day export (TALOD-TRACK v1, D-2401): `Track.Unsent`, `Track.UnsentCount`, `Track.MarkSent` (receipt part T drops the reads carried) |
| `Export.lua`, `ExportUI.lua` | The TALOD-SESSION v1 bundle for the guild site's bot or website, and the receipt check (Guild › End of day, its own page since 0.44.0, before that Members › End of day, was Export; 0.40.0 adds the TALOD-ROSTER v1 block, `Export.RosterBlock`, `UI.RosterLine`, receipt part R and `Groups.Store().rosterSent`, `export_roster_*`; "Gathered by" without your realm, `UI.GatheredName`; over 24 h shown in Length; one line per receipt answer, `rcResult:SetLines`; `export_v66_*`; an event party's `V^event^<flaggedUnix>` line after E, TC10 D-1503, `export_event_party_*`; ticked for you only for guild parties (`Groups.GuildMates`, `UI.Mates` by the record's own `me.g` first, `UI.GUILD_MATES`) and event parties, `UI.Wanted`, `state.on`/`state.off`, `export_ui_ticks_guild_and_event_only`; the TALOD-BANK v1 block after the roster, D-2100, `Export.BankBlock`, `UI.BankLine`, receipt part B (15 combinations), `export_bank_*`; the TALOD-TRACK v1 block after the bank, D-2401, `Export.TrackBlock`, `UI.TrackLine`, receipt part T (31 combinations), `export_track_*`; the bank line reads "confirmed sent" once the receipt marked the build's gifts, `BankSent`; the foot's last export waits for its groups' own receipt, `UI.LastState`; Tidy up, D-2335..2338: a receipt's live parts `e.live` (a test copy's `T-` receipt sets `e.test` and marks nothing, so the next export carries it all again, Review TIDY-1, `Export.IsTestCode`), `Export.TidyState` / `TidyPlan` / `Tidy`, `UI.TidyOffer`, the `TIDY_UP` popup, `arc` on group records and bank gifts, `Export.PurgeArchived` at login (30 days, one login of slack via `arcPrev`/`arcCheck`), the Archived chip, `UI.Restore`, `export_tidy_*`) |
| `LootData.lua`, `Loot.lua`, `LootUI.lua` | Generated drop data; loot records (module `Loot`); gains for you (module `LootGains` in `Loot.lua`: `Loot.Gain`, `Loot.GainKey`, the tooltip gain line, roll notes beside loot rolls, `lootTipGain`, `lootRollAdvice`, `lootRateBy`); the Loot page (a quest's giver / turn-in name and a row's fallback title read only the name field, `FirstField`, `Loot.QuestName`; `perf1_loot_open_reads_names_only`, `perf1_loot_quest_names_same`); For you › All upgrades keeps its row places when a gains update only reorders rows, the rows sharing one place record (`UI.LazyShared`, `UI.ReleaseDrawn`, `loot_bfix_upgrades_same_shape`) |
| `SimData.lua`, `Sim.lua`, `SimClassesWarrior.lua`, `SimClassesHybrids.lua`, `SimClassesCasters.lua`, `SimClassesPhysical.lua`, `SimSets.lua`, `SimBuffs.lua` | The Loot simulator (module `Sim`, Loot release B; read by `Loot.lua` gains, `LootUI.lua` For you and `LootBis.lua`): `Sim.CurrentSetup` reads your character, `Sim.WithItem` swaps an item in, `Sim.Run` fights in a background job (`Data.Background` "sim", pace `lootSimSpeed`), results saved in store `lootSim` (`Sim.Save`, packed per fingerprint); item stats and effects (`Sim.ItemStats`, `Sim.ItemEffects`, `Sim.ItemGuess`); class models in `SimClasses*.lua` (`Sim.RegisterModel`), set bonuses, enchant procs and racials in `SimSets.lua`, buff switches in `SimBuffs.lua`. `SimData.lua` is generated and built on first use (`ns.SIM_DATA_BUILD`, `Sim.ClientData`); events PLAYER_ENTERING_WORLD, ZONE_CHANGED_NEW_AREA, GET_ITEM_INFO_RECEIVED (`Sim.ItemDataArrived`); `sim_*` scenarios |
| `LootBis.lua` | Loot › Best in Slot (module `LootBis`, `ns.LootBis`): Sheet, Your gear and Planner on one paper doll, the Best in Slot search (simulator runs in a background job, never in combat), Set 1 / Set 2, the search's progress bar (`simbar`, `lootSimBar`), `/talod bis`, `/talod loot sim | export`, the Best in Slot key; results in `lootSim.bis`, sets in `loot.sets`; `loot_bis_*` scenarios |
| `LootGoals.lua` | Loot goals (module `LootGoals`, `ns.LootGoals`, Loot 0.48.0): what a gain is better for. The goal list per class (`G.GOALS`, `G.Offered`, `G.Measured`), the main goal (`G.Main`, Automatic from the talents' pick `G.TalentsPick` / `G.Auto`; saved `lootGoal`), the one shown beside it (`G.Second`, `lootGoal2`), Survival's formula (swings to die against a level-matched attacker; read by `Loot.lua` gains, memo `lootGain2` for the second goal), "Played as" (`G.PlayedAs`, `G.SetPlayedAs`, saved `lootPlayedAs`, `bisSpec` read as its fallback; `Loot.SimOpts`, `LootBis.SimOptions`), lighter armor (`G.ArmorKind`), the Goal menu (`G.MenuItems`, `G.PlayedItems`; Loot's title bar and Best in Slot's filter bar), the Home note when talents move the goal (`G.HOME_NOTE`, `lootGoalSeen`), reads kept per frame (`G.Gen`); `/talod loot goal | goal2 | playedas`; `loot_goals_*` scenarios |
| `LootPins.lua` | Dungeon and raid entrance pins on the world map (module `LootPins`, `ns.LootPins`): one data provider added out of combat, own buttons on the map canvas, tooltip, click opens Loot › Journal, right-click marks the entrance; never opens or switches the map in combat; setting `lootMapPins` (`mappins`); `loot_pins_*` scenarios |
| `Minimap.lua` | Minimap button (module `MinimapButton`) |
| `Credits.lua` | About › Credits |
| `ChangelogData.lua`, `Changelog.lua` | Generated changelog data; About page |
| `Release.lua`, `Signature.lua`, `Version.lua` | Signed release note, RSA check in Lua, version check on a hidden channel |
| `Probe.lua` | `/talod probe` API report |
| `Main.lua` | Event routing, the tick, slash routing, reset, startup |
| `TALOD_Archive/Holder.lua` | Holds `TALODArchiveDB` for the archive addon (`TALOD_Archive/TALOD_Archive.toc`) |

Generated files (`EnhanceData.lua`, `ProfessionData.lua`, `FishingData.lua`, `LootData.lua`, `SimData.lua`,
`ChangelogData.lua`, the junk-quest block in `Market.lua`): edit the generator in `tools/`, never the
file.

## 4. Data that leaves TALOD or comes in

| Direction | What | Where in the code |
|---|---|---|
| out → TALOA | `TALOD.lua` and `TALOD_Archive.lua` saved files (prices, ladders, economy, archive) | formats in `Store.lua`, `Prices.lua`, `Economy.lua`, `Archive.lua` |
| out → TALOA | `ProfessionData.lua` vendor prices and items | `tools/gen_professions.py` |
| out → guild site bot or website | TALOD-SESSION v1 bundle (ATT blocks from `Groups.lua`, ROSTER block read live from the game's guild roster, BANK block from `GuildBank.lua`, TRACK block from `GuildTrack.lua`, CHAT block from `GuildChat.lua`) in the copy box | `Export.lua`, `ExportUI.lua` |
| in ← guild site bot | receipt code (TIS-RCPT v2) the officer types back | `Export.lua` (Receipt) |
| out ↔ other players | guild sharing addon messages (prefix `ns.COMM_PREFIX`) | `GuildSync.lua` |
| out ↔ other players | version check on the hidden channel `ns.VERSION_CHANNEL` | `Version.lua`, `Signature.lua` |
| out → players | whispers and guild / party invites (one click each) | `Outbox.lua`, `Guild.lua` |
| in ← other addons | Auctionator prices (fallback; in profits only from today or yesterday), Plater / EllesmereUI plates, EllesmereUI sell setting (read only) | `Prices.lua`, `Plates.lua`, `Market.lua` |
| in ← tester | answers from TALOT, read by hand | none (the suite map lists them) |

## 5. Saved data (`TALODDB`)

`Store.DEFS` in `Store.lua` is the list of every store: scope, version, migrations, checks, seals.
The main keys: settings (flat, defaults in `Core.lua` and module `defaults`), `chars` (character
numbers; `chars.alias` maps a bare Forever key to its full "First Surname-Realm" key, `chars.surnameLog`
keeps the last 20 sessions' surname timing for `/talod probe`; both checked by `Store.CheckCharsExtras`,
and `Store.JoinSplit` joins one character's two numbers at load), `store` (versions, seals, quarantine, parked copies, legacy notes), `players`, `journal`,
`census`, `gear[char]`, `skills[char]`, `economy[char]`, `prices[Realm-Faction][itemID]`,
`ladders`, `ahBids`, `ahOwned[char]` (`realm` = your realm-faction; `house` = the key the prices seen there
are filed under, `Prices.HouseKey()`, Era's neutral house apart; since 0.36.11, absent in older saves), `fishing`, `craftTrack[char]`, `holdings[char]` (bags, bank, mailbox for TALOA; `Holdings.lua`, since 0.47.0), `fishSwap[char]`, `guild`,
`guildShare`, `guildActivity`, `audit`, `groups`, `lootSim[char]` (the simulator's runs, gains, weights, Best in Slot results; `Sim.Save`), `errorLog`, `ahScanLog`, `lastProbe`, `panelCombatCheck`
(the panel's fight-start check, last 5 short lines), `refusalLog` (the game's refusals naming TALOD across
sessions, newest first, last 20 short lines; written by `Probe.lua`, checked at load, a bad value set aside).
Packed strings (economy log, gear lists, guild events, cold recruits) are read only through their
module's accessors, never by index. `TALODArchiveDB` = `{ v = 1, stores = { [rule id] = { "t|c|key|value" } } }`.

## 6. Where errors surface

| Symptom | Where to look |
|---|---|
| Any Lua error inside TALOD | `TALODDB.errorLog` (30 newest, with stack and count) and `/talod errors` (`ns.SafeCall`, `Compat.lua`) |
| Data reset, missing or "set aside" | `/talod data` (`Store.Report`): `store.legacy` notes, `store.quarantine`, `store.parked` (newer or failed versions kept whole) |
| "edited" warning on a store | tamper seal (`Store.SealState`, `SealOf` in `Store.lua`) |
| The game refused a TALOD call (`ADDON_ACTION_FORBIDDEN` / `BLOCKED`) | `TALODDB.refusalLog` (one line per name a session: time, F/B, function, count, L = lockdown, first `File.lua:line`, `via` game function, open windows) and `/talod probe` (`Probe.lua`); this session's stacks in `TALODDB.refusals` |
| A row tooltip off screen or in the wrong place | `Tip.PlaceOnRow` (`Tooltip.lua`): rows marked `tipRow` are placed above, else below, clamped to the screen; its lines added wrapping, long lines capped by `Tip.WrapRow` (widths given back on hide / next open); no edges yet: screen middle; a wrapped one gets 4 more at the bottom; a label + value too wide for the cap becomes one wrapped "Label: value" line (`Builder:Pair`) |
| A game API behaves differently on a client | `/talod probe` (`Probe.lua`; last report in `TALODDB.lastProbe`) |
| The AH search list says "none listed" after a search | `Helper.CheckResult` (`AHHelper.lua`): reads the look under the open house (`Prices.HouseKey()`), read since the click when its newest sighting `l` (else its first, `t`) is at or after it; `Prices.Record` sets `l` |
| A deal missing or its usual price lower than the Prices tab's | `Market.Deals` / `Market.DealUsual` (`Market.lua`): counted from min(usual before the look, recent level = low median of the 4 newest day lows within 7 days, `Market.Lag`); the "falling X% in 14 d" tag is the Theil-Sen slope x 14 / usual, shown from `FALL_TAG` (10%); tests `deals_lag_*` |
| A look marked overpriced or "under" that is the market now; a desk relist or a sale valued above where the price is now | R10: `MarkColumns` / `Market.MarkOverpriced` (`Market.lua`) take the yardstick (`s.base`) from the looks of the last 14 days (`USUAL_DAYS`, from the newest look) when there are `OUTLIER_LOOKS` of them, else from every look. The desk's relist value (`Desk.BuildPlan`, `AuctionDesk.lua`: `plan.usual` = `Market.DealUsual`, `plan.usualAll` the two-week one, Usual row "recent · 14 d" in `AuctionDeskUI.ControlRows`) and the price that stands in for an odd last look (`Market.FairPrice`, so `Market.SaleValue`) use the recent level when lower (D-2270..2272); tests `lag_family_*` |
| Holdings (bags, bank, mailbox) missing or old in the save | `Holdings.lua`: bags at `PLAYER_LOGOUT` and when bank or mailbox closes, bank while open (only when the client names `BANK_CONTAINER`, `NUM_BAG_SLOTS`, `NUM_BANKBAGSLOTS`), mail from `CraftTrack.OnInbox`; each part's `t`; tests `holdings_*` |
| A deal's units or cost read ">=" | `Desk.BuildDeals` (`AuctionDesk.lua`): `atLeast` when the ladder was partial or the walk reached the kept tiers' end with `more` above |
| AH scan stopped or partial | `TALODDB.ahScanLog`, `/talod ah log` (`AHHelper.lua`) |
| Sell junk refused or stopped | the one chat line and probe line "sell junk:" (`Market.Junk`, refusal window) |
| A whisper or invite never went | `Outbox.lua` queue and throttle hold (`outboxBurst`) |
| A window shows stale numbers | the writer did not call `Data.Changed`; `Data.lua` signatures catch it after maxAge |
| A guild chat export stops moving forward | `GuildChat.lua` `Build`: a window whose sessions and their P rows alone fill the block is cut at the end of the last session within half the room (halved when none fits); a block is never cut just before its first chat line (halved instead); the cut `to` and the receipt cursor in `GC.ExportBlock`; P rows one per hour and lowercase name^realm, a second spelling counted in `dropped.p` (test `guildchat_p_case_dedupe`) |
| The session bundle is refused by the bot | the bot names a rule; the same rules are kept in `Export.lua`; `tests/session_check.py` |
| The End of day export carries no bank gifts | the tab's "Guild bank gifts" line: none waiting, or "not all added" when the bundle had no room (`bank_big`); gifts the format can't carry are counted under Left out (`bank_skipped`) and stay unsent; `Export.BankBlock` |
| The End of day export has no roster | the tab's "Guild roster not added" line names why (`Export.WHY.roster_*`): not in a guild, roster not listed yet, read incomplete or moved, over 1000, or too big for the bundle; `Export.RosterBlock` |

## 7. Tests, tools and release

| Path | What |
|---|---|
| `tests/run.py` | Runs every scenario in a fresh Lua state (needs `lupa`) plus file checks: brand, look, keys, outbox, container (sell), ignore, bindings, globals, release, bundle; `--only a,b`, `--no-cross`; a frame test may ask for more fresh loads (`FRESH_AGAIN`, `T.frameRuleFresh` in `scenarios.lua`: each frame at its cheapest over up to N new Lua states) |
| `tests/scenarios*.lua` | Scenarios by area (each `scenarios_<area>.lua` is found by `run.py`) |
| `tests/wowmock.lua` | The game API mock (units, bags, clock, events, secret values) |
| `tests/cross_version.py`, `tests/cross_version.lua` | Old version's saved data through the new code and back |
| `tests/ui_map.lua` | The page and settings map as data |
| `tests/raw_check.py`, `tests/keyguard_check.py`, `tests/session_check.py`, `tests/version_net.py` | Raw-call check, signing-key guard check, session bundle check, version-check network model |
| `tests/trace_loot.py`, `tests/trace.lua`, `tests/layout.lua` | Layout traces of the Loot page (`python tests/trace_loot.py OUT_DIR`): per screen and window size a readable frame tree and JSON |
| `tests/game_globals.txt`, `tests/fixture_groups.lua`, `tests/alloc_overview.lua`, `tests/work_overview.lua` | Fixtures and measurements |
| `tools/gen_professions.py`, `tools/gen_enhancements.py`, `tools/gen_fishing.py`, `tools/gen_loot.py`, `tools/gen_junk_keep.py`, `tools/forever_db2.py`, `tools/gen_sim.py` (SimData.lua), `tools/gen_sim_rules.py` (the simulator rules table in docs/DATA.md) | Data generators (sources in `docs/DATA.md`; cache in `tools/cache/`, never committed) |
| `tools/census_viewer.py`, `tools/fishing_viewer.py`, `tools/data_report.py` | Ship with the addon: players run them on their saved data |
| `tools/build_release.py`, `build.sh`, `tools/version.py`, `version.json` | Release zip, version bump and changelog data (`changelogs/<version>.md`) |
| `tools/release_sign.py`, `SIGN_RELEASE.cmd` | Release signing and the git guard hooks it installs |
| `.pkgmeta` | CurseForge / Wago packager: what ships |
| `media/textures/` | Textures that ship; `media/branding/` source art; `media/gallery/` screenshots |

```tracemap
cover: /*.lua
cover: /TALOD.toc
cover: /Bindings.xml
cover: /README.md
cover: /CHANGELOG.md
cover: /LICENSE
cover: /.pkgmeta
cover: /.gitignore
cover: /.gitattributes
cover: /build.sh
cover: /SIGN_RELEASE.cmd
cover: /version.json
cover: /TALOD_Archive/
cover: /changelogs/
cover: /docs/DATA.md
cover: /media/
cover: /tests/
cover: /tools/
name: /*.lua
name: /TALOD_Archive/*
name: /tools/*.py
name: /tests/*.py
mention: SavedVariables: (\S+) in /TALOD.toc,/TALOD_Archive/TALOD_Archive.toc
mention: \{ key = "([a-z]+)", label in /Navigation.lua
mention: RegisterModule\("([A-Za-z]+)" in /*.lua
```
