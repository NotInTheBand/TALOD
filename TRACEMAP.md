# TALOD trace map

Where to look when something in TALOD breaks: which file a page, a command, an event or a saved key
belongs to, how data gets from the game into a window, and where errors land. For developers and
future debugging. The suite-wide map (how TALOD's data reaches TALOA, the guild site and TALOE) is the
suite's root `TRACEMAP.md`; the data sources TALOD copies from the web are in `docs/DATA.md`.

Update this map when the main parts, the data flows or the error reporting change.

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

## 3. Modules

`TALOD.toc` lists every file in load order, and each file opens with a comment on what it does. Shared layers load first
(`Brand.lua`, `Compat.lua`, `Core.lua`, `Utils.lua`, `Store.lua`, `Data.lua`, `Style.lua`), then the feature modules and
their pages, then `Main.lua`, which routes everything. To find a page, start at its entry in `Nav.PAGES`
(`Navigation.lua`); to find a command, at its entry in `Commands.lua`; to find a saved key, at `Store.DEFS` (`Store.lua`).

Loot goals live in `LootGoals.lua`, including Leveling (mobs per hour), whose data block is written by
`tools/gen_leveling.py`; `Loot.lua` reads the goals for its gains.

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
| `tools/gen_professions.py`, `tools/gen_enhancements.py`, `tools/gen_fishing.py`, `tools/gen_loot.py`, `tools/gen_junk_keep.py`, `tools/forever_db2.py`, `tools/gen_sim.py` (SimData.lua), `tools/gen_leveling.py` (the Leveling data block in LootGoals.lua), `tools/gen_sim_rules.py` (the simulator rules table in docs/DATA.md) | Data generators (sources in `docs/DATA.md`; cache in `tools/cache/`, never committed) |
| `tools/census_viewer.py`, `tools/fishing_viewer.py`, `tools/data_report.py` | Ship with the addon: players run them on their saved data |
| `tools/build_release.py`, `build.sh`, `tools/version.py`, `version.json` | Release zip, version bump and changelog data (`changelogs/<version>.md`) |
| `tools/release_sign.py`, `SIGN_RELEASE.cmd` | Release signing and the git guard hooks it installs |
| `.pkgmeta` | CurseForge / Wago packager: what ships |
| `media/textures/` | Textures that ship; `media/branding/` source art; `media/gallery/` screenshots |
