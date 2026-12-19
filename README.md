# TALOD

**That's A Lot Of Data** (say *tah-lod*). One addon for the whole game.
A quality-of-life suite for **WoW Forever** and **Classic Era**, built with Hardcore players in
mind. It started as world PvP awareness and grew into everything around it: your gear, your
professions, your gold, the Auction House, fishing and your guild.

| | What it does for you |
|---|---|
| ⚔️ **Awareness** | Which enemy players are near, how dangerous they are, how far away |
| 💀 **Hardcore safety** | Your PvP flag at a glance, and a warning before you flag yourself |
| 📖 **Memory** | A journal of who you've met, kill-on-sight lists, heat maps of where players travel |
| 🧑 **Character** | A gear ledger that shows what each upgrade really changed, enchants that fit, a profession leveling planner, and where your next gear drops |
| 💰 **Gold & Auction House** | Where every copper went, auction prices and trends, undercuts, deals, crafting profit, and an optional junk seller |
| 🎣 **Fishing** | Catch rates and gold per hour by spot, rare-fish goals, a HUD, one-click lure and weapon swap |
| 🛡️ **Guild** | Find unguilded players, invite with your message, roster, promotion rules, join/leave log |
| 👥 **Groups & Audit** | A record of every party and raid, and the game's statistics for you and your guild |

Use the parts you want; the rest stays out of your way. You decide what
happens: the addon never targets, casts, moves, buys or posts on its own. Every action is one
click by you. The one exception is **Sell junk**, which is off until you turn it on: when it is
on, opening a vendor sells your junk.

> ### 🛡️ Unknown is never shown as safe
> The game sometimes hides information from addons, especially in combat. TALOD never fills
> those gaps with a reassuring guess. A hidden PvP flag reads **`PvP: ?`**, never "off". A
> distance the game won't give reads **`? yd`**. A player whose level is hidden counts as an
> equal-level threat. Hidden values have their own colour, never the green of "safe".
> If you see a `?`, it means *nobody knows*, not *you're fine*.

---

## 🧭 Finding your way

TALOD's pages sit in one list on the left of every window:

- **World:** Enemies, Fishing, Groups
- **Character:** Gear, Professions, Loot
- **Trade:** Gold, Auction House
- **Guild:** Recruit, Members, Audit
- **TALOD:** Settings, About

**Home** shows one line per page with what needs you now (enemies nearby, your PvP flag, your fishing
session, your group, gold today, your auctions, the tracked craft, recruit replies). Its **On screen**
list switches every piece TALOD can put on your screen. **Go to:** type a few letters in the page list,
or `/talod find <text>`, to jump to any page, tab, setting or command, even by its old name.
**Settings** is one page with a section for each page, a search box, and a filter for what you changed.
Choose the **Classic look**, the text size, compact rows and an accent colour under Settings › General.

## ⚔️ Awareness

**Enemies nearby panel**
- Every enemy player in nameplate range, sorted by threat: level gap, your kill-on-sight list,
  and how close they are.
- Distance brackets (e.g. `10–15 yd`), health, power, and tags: targeting **you**, PvP flagged,
  casting, in combat.
- Their buffs and debuffs, with big cooldowns (Divine Shield, Evasion, Ice Block…) and crowd
  control highlighted.
- Players who just left view stay listed for a minute, so you know someone was there.
- Click a row to target them (out of combat).

**Enemy spotted alerts**
- A center-screen line and a chat message when an enemy shows up. They can come from
  nameplates, your target or your mouseover.
- **Loud alerts** (bigger text plus a sound) for your kill-on-sight list, skull-level (`??`)
  players, enemies well above your level, and any classes you choose.
- Optional: a warning when a nearby rogue or druid's nameplate suddenly disappears (probably
  stealth).
- **Mute them in one click** with the bell on the panel's title bar (or *Enable alerts* under
  Settings › Alerts and safety, or `/talod enemies alerts off`). The panel keeps listing every enemy,
  just silently.

**Nameplates**
- A badge beside each enemy nameplate shows the level gap (`+3`, `??`) and KoS / avoid marks.
- Above your target's nameplate, a readout shows which of your key spells reach right now
  (Charge, Polymorph, Kick, Hammer of Justice…).

## 💀 Hardcore safety

- **Your PvP flag, always visible**, with the countdown until it drops.
- **"This would flag you" warnings** the moment you target something that would flag you if you
  attacked or helped it:
  - an enemy player
  - an enemy player's pet
  - an enemy-faction guard or NPC
  - a flagged friendly player you might heal or buff
- **A territory banner** when you enter contested or enemy land, with how many enemies you've
  seen there in the last 24 hours.

## 📖 Memory (Enemies page, `/talod enemies`)

- **Journal**: who you've met, where and when. Keep kill-on-sight and avoid lists, write notes
  on players, and look anyone up on their player card or with `/talod who Name`. Outcomes record
  only what you could see ("they died while targeted"), never a guess at who killed whom.
- **Census**: a log of the players you see, of both factions, for heat maps of where each class,
  level and faction travels, and at what time of day. Run the included
  `tools/census_viewer.py` (Python 3) to turn it into a web page.

## 🧑 Your character (`/talod gear`, `/talod prof`)

- **Gear page** (Gear, Enhance, Ledger, Progress):
  - **Ledger**: snapshots of your gear and stats, and what every upgrade actually changed on your
    character sheet. Talents, forms and buffs are recorded so that comparisons stay fair.
    **New items** shows where each item came from: loot, a quest, a vendor (with the price),
    crafting or the auction house.
  - **Enhance**: the enchants, armor kits, scopes, spikes and oils that fit each piece you wear,
    the skill they need, and the materials you already have.
  - **Progress**: your stats level by level.
- **Professions page** (Plan, Profit, Skills, Log):
  - **Plan**: the cheapest path from your skill to any target, for every crafting profession plus
    First Aid and Cooking. It shows what to craft at each point (using the real vanilla skill-up
    odds), when to train, a shopping list that subtracts what's in your bags and bank, and what the
    leftovers sell for. Each step has a **Craft** button: one click starts that craft, like the
    game's Create button. Clicking the row itself never crafts.
  - **Profit**: every recipe you can make, sorted by profit and margin, with the product's price
    graph.
  - **Skills**: every skill-up, training and new skill, with history. **Log**: everything you made.

## 💎 Loot (`/talod loot`)

- **For you**: your character at a glance, the dungeon that fits your level best, and gear for your
  level with source and slot filters. How much an item would improve your character shows `?` for
  now: TALOD never claims an upgrade it hasn't checked.
- **Journal**: every dungeon and raid, boss by boss with their drops, the trash and the quests that
  reward gear. Wings (Scarlet Monastery, Dire Maul, Blackrock Spire, Stratholme) are listed apart.
- **Open world**: zones for your level with their rares and their drops, mobs worth killing and
  gear quests. **Show on map** places one map marker per click.
- **Wishlist**: star any item to see where to go for everything you want. A wishlist item in your
  loot window or up for a roll gets an alert. Nothing is looted or rolled for you.
- **Search** items, bosses, rares, quests, dungeons and zones. An item's details show where it
  comes from, with the Classic drop chance (`?` when nobody published one) and how often *you* saw
  it drop.
- Item tooltips can show where an item drops and which quests reward it (each part has its own
  switch in Settings › Loot).

## 💰 Gold and the Auction House

- **Gold page** (`/talod gold`: Overview, Transactions, Trades): every gold change, labeled with what
  you were doing at the time: vendor, repairs, loot, quests, trades, mail, auctions, training or
  flights. It covers one character or all of them. Gold moved between your own characters doesn't
  count as income.
- **Prices after your loot in chat:** "You receive loot" lines get the vendor and Auction House
  value of the stack (turn it off or change it in Settings › Auction House).
- **Auction House page** (`/talod ah`):
  - **Today**: your listings, the best resets and deals at a glance.
  - **Buy**: deals listed well under the usual price, with how many units are listed at that price
    and what buying them all gains. **Bids** lists auctions whose next bid is under the item's price,
    ending soonest first (bidding stays the game's Bid button).
  - **Sell**: what in your bags to sell where (Auction House or vendor).
  - **My auctions**: each listing against the market (still the lowest, or undercut by how many
    units, and the price to repost at). Auctions are followed from posting to sold, expired or
    cancelled, with the profit, and **By item** shows whether each item sells.
  - **Prices** (`/talod ah prices [item]`): every price you've seen, with its usual price, trend
    and price graph with volume. Also: who holds the supply (when the Auction House names the
    sellers), the full price ladder, and what owning an item's market costs (buy every unit, or
    only the cheap end and relist under the next seller), counting the deposit, the 5% cut and
    your own sell rate.
  - Your AH price, and how fast an item sells, on every item tooltip.

  The Auction House page works from your own looks: a full scan or an exact search keeps every
  auction of an item. It never buys or posts anything.
- **Sell junk** (off until you turn it on in Settings › Auction House › Sell junk): opening a vendor
  sells items the vendor pays more for than the Auction House would after the cut and deposit, then
  shows one chat line with the total. Gray items only by default (gray and white is a choice). It
  sells only with a recent full Auction House scan, never in combat, and never quest items,
  consumables, reagents, set items, wishlist items or materials you plan to use. Hold Shift while
  opening a vendor to skip it. The **Sell junk** tab lists what sold, and your **Always sell** and
  **Never sell** items.
- **Craft tracker**: Track a recipe on Professions › Profit (or double-click it) and a small window
  follows it: the cheapest route (buy each part, or make it when you can and that is cheaper), what
  is in your bags and in the mailbox from the Auction House, what is left to buy, and the crafts in
  order. **Craft next** starts the next step whose materials you have (one click, one step, with the
  profession window open). The scan panel's search list starts with what the tracked craft still
  needs.
- **Crafting queue** (`/talod queue`): line up several recipes, each with a count (**Queue it** in the
  craft tracker). The window shows the steps in order, which ones your bags make now, and what the
  whole queue still has to buy. One press of **Craft next** starts one step, the first recipe with
  what is left of its count; the next press starts the next. Never in combat, and a press while a
  step is still being made does nothing.
- **Auction mail** (beside the mailbox): the Auction House's letters in order (sold, outbid, won,
  expired, cancelled) with their money and items. One press of **Take next** takes one letter; the
  next press takes the next. Letters from players or with cash on delivery are never taken there.
- **Auction queue** (beside the Auction House, WoW Forever): **Cancel undercut** and **Post again**
  build a list of steps (what, how many, at what price, the deposit); one press of **Next** sends one
  step, checked again first. It empties when the Auction House closes or a fight starts.
- **Scan panel** (opens beside the Auction House, or `/talod ah scan`): a full scan (every 15
  minutes, as the server allows) and a "search next" list. Each click runs exactly one search,
  so nothing is automated.

## 🎣 Fishing (`/talod fish`)

- Every cast is logged: where, your skill and lure, and what you caught.
- For each spot: catch rate and gold per hour **at your skill**, and how often NPCs or enemy
  players attacked you there.
- A heat map of where each fish bites.
- A small HUD while your pole is equipped: session, gold per hour, next skill point, lure time,
  bag space, enemies in view.
- Warnings when your lure runs out or your bags are nearly full.
- **Safety while you fish:** a loud warning when an enemy shows up while the pole is in your
  hands, a one-click button to swap back to your weapon (works in combat once shown), a warning when
  an enemy targets you, and the nearest enemy's range on the HUD.
- **Goals** tab: Nat Pagle's rare fish, the Stranglethorn Extravaganza fish and other notable
  catches; the zone's fishing level and your hook chance; day/night and seasonal fish on the server clock.
- Your best fishing gear and lures, and a one-click "Apply lure" button. Click the HUD's Lure line to
  put the same lure on again.
- "Got away" vs "missed" kept apart, so catch rates measure the water, not your clicking; a
  "Skill-ups per hour" sort for leveling.
- Optional **auto loot** and **loud splash** while fishing. Loud splash turns sound effects up
  and music off, and keeps sound on when the game is in the background. Your settings come back
  as soon as you unequip the pole.

## 🛡️ Guild (`/talod recruit`, `/talod members`)

Two pages: **Recruit** (Find, Invited, Results), shown to ranks allowed to invite, and **Members**
(Roster, Promotions, Log, Sharing), for everyone.

- **Find:** players of your faction without a guild show up in a list: from their nameplates,
  your target and mouseover, and from `/who` searches (one per click, at most one every 5 seconds). A search covers your whole
  level range; only when the game's answer is full (about 50 players) do the next clicks search smaller
  level ranges to reach the rest. Levels go up to the top level the game reports (read live, so they follow when Forever raises its cap).
  One click whispers your message and sends the guild invite (on WoW Forever: whispers only, see below). Right-click: never offer them again.
  Filter by name, level range, class and name alphabet (hide names written in alphabets you can't
  read). A **mini recruit window** with the same list can stay on
  your screen while you play (off by default: turn it on from the Recruit tab or `/talod recruit mini`).
- **On WoW Forever you invite, TALOD whispers.** The game accepts a guild invite only when you type it, so a
  click on a player sends your message and puts them in the Invited tab as *asked*. When they answer, the row
  turns *replied: invite?* and goes to the top; click its **/ginvite** button (or Copy /ginvite in the conversation) and TALOD shows
  `/ginvite First Surname` to copy: press Enter, paste, press Enter. TALOD counts the player as invited when the
  game says "You have invited...". The **Next whisper** button and the recruit key send the next message.
- **Delayed invite** (Classic Era, on by default): the first click sends your message, the second click, once the
  row turns red 10 seconds later, sends the invite, so they have read it first. Invites still owed wait
  in one queue, oldest first; the **Next invite** button sends the next one.
- **Recruit key:** right-click Next invite (Next whisper on Forever; or `/talod recruit key`) and press any key or mouse button.
  One press = one step: the next queued invite, else a /who, else the next whisper (Forever: the next whisper, else a /who).
- **Hands Free** (off by default): a click on the open world, or a press of your move and jump keys,
  counts as one click on the list, at most one step a second and never in combat. The keys still move
  you. On WoW Forever it whispers and searches only.
  `/talod recruit handsfree why` shows what it did with your last clicks.
- Write your own whisper messages, or use the default. `{name}`, `{guild}`, `{class}`, `{level}`,
  `{zone}` and `{me}` are filled in.
- **Invited:** who you invited and what happened: joined, declined, offline, already in a guild,
  replied to your whisper (on Forever: asked, replied, invited, joined). Nobody is offered twice
  within a week (you can change that). Pick a player to read your whispers with them beside the
  list, with a reply box. A small notice shows when one answers. Your opening whispers, the "You
  have invited..." lines and answers you haven't written back to stay out of your chat window, so
  mass recruiting doesn't flood it. Once you write back, that conversation shows in chat as usual (a
  setting turns the hiding off). Each conversation is tagged Joined, Declined, Invited or Blocked, a
  search box finds words said in them, and buttons send a party invite, a Battle.net friend request
  or open the game's report window for that player. Selecting a row never sends anything.
- **Results:** who invited whom, from the game's guild log: how many joined, are still here, left
  within a week, or joined more than once. Hover a name for the list. Players you only whispered
  are not counted as invited.
- **Roster** (Basics, Activity, Shared): members by rank with last online, and who has been offline long enough to count as inactive.
  Right-click a member to move them to another rank (one pick, one change; a rank that gives new rights
  says so in red).
- **Activity** (officers and guild master only): who talks in guild chat, who is online with you without
  a word.
- **Promotions:** set rules per rank (level, days in the guild, online recently, recruits kept) and see who qualifies.
  One click promotes one member.
- **Log:** joins, leaves, removals, promotions and demotions, with who did it when the game says so.
- **Sharing:** members choose, one Yes / No each, what their officers may see: who they recruited,
  their other characters in the guild, level and professions, and play time. Nothing is sent before
  a Yes, it goes only to the officer who asked, and a No later makes the officers' copies disappear.
  Officers see it in Roster › **Shared**. Officers' promotion rules come back the other way:
  members see in Promotions what the next rank needs and how close they are.
- **Ten-minute roster reads** (officers, on by default, Settings › Guild): every ten minutes TALOD
  notes who in the guild is online, their level and zone. The End of day export takes the reads to
  your guild's site, which shows where members play and how they level; the receipt drops them here.
- Who counts as an officer follows the game's rank permissions; the guild master can pick the ranks.
- Recruit shows only to ranks with permission to invite; promoting needs the game's permission.
- Nothing is sent on its own: every whisper, invite and promotion is one click by you.
  Mass whispers get reported as spam, so invite people you actually met.

---

## 🔎 Audit (`/talod audit`, WoW Forever)

- The game's statistics for you, players you inspect and guild members who share theirs: total gold
  acquired, most gold ever owned, gold from loot, quests, vendors and auctions, auction counts,
  quests, kills, dungeons, deaths and profession ranks. The last 20 looks of each are kept.
- **One list** (Guild, Flagged, Everyone) with the selected character's **Ledger** and **History**
  beside it. **Flags:** records whose
  counters don't add up the way played gold does: peak gold above all recorded income, much of the
  income from neither loot, quests, vendors nor auctions, sudden unexplained gold between two looks,
  a lot of gold for the level, gold with little play. A flag is a reason to look, never proof:
  auction players, bank alts and alts fed by a main can trip them too. Mark a record "Looked: fine"
  (a new flag brings it back), put it on watch, add a note.
- Read a player with the **Audit** button on the Inspect window (on by default, every Inspect you
  open sends one request; a setting turns it off), or target them and click **Target**: one request
  per click, out of combat, player nearby.
- Members can share their own statistics with officers (Members › Sharing: "Gold and activity
  statistics"). Inspected figures are the server's; shared ones come from the member's own addon.
- Unknown figures show `?`, never 0.

## 👥 Groups (`/talod groups`)

- **One record per party and per raid** (not per player): when, how long, where you went (time in each
  zone and instance), who led, and the group's chat (party, raid, raid warnings, instance chat).
- **Everyone who was in it**, with what the game showed while you were grouped: class, race, level when
  they joined and when they left, guild and guild rank, role, raid subgroup, leader / assist / master
  looter, highest health and power, time grouped with you, time offline and AFK, deaths seen.
- **Now:** your current group, live: health, dead / offline / AFK, role and subgroup, time together and
  deaths so far. Hover a member for everything known; click one with an Audit record to open it.
- **History:** every party and raid, newest first (All, Parties, Raids). Search a name to find every
  group you shared with that player. Open one for its **Members**, **Chat**, **Loot** (from the loot
  messages; the quality to keep is a setting) and **Timeline** (joins, leaves, deaths, zones).
- A stray invite (under a minute, nothing said) isn't kept. A `/reload` keeps the same record going.
  Unknown shows `?`: a member whose name the game hides isn't recorded, and a death counts only when
  they were seen alive first.

---

## 📰 Updates, changelog and credits (About page, `/talod about`)

- **Update notice:** TALOD tells you when a newer version is out, heard from other TALOD players on your
  realm. Notes are signed, so nobody can fake one. A window with step-by-step update instructions opens
  at login (never in combat); `/talod about version` opens it any time, and the setting is under
  Settings › General.
- **What's new:** what changed in every version, with "Copy text" for plain notes.
- **Commands:** every command by page, searchable, with Copy, and the macro lines for the buttons.
- **Credits** (`/talod about credits`): who made it, the Discord invite and how to send gold.

---

## 🚀 Getting started

1. Install with the CurseForge app, or copy the `TALOD` and `TALOD_Archive` folders into
   `World of Warcraft\<your game folder>\Interface\AddOns\` (side by side; the archive is
   optional and only read when you open it). Works on **WoW Forever** and **Classic Era**.
2. **Restart the game** completely. A `/reload` isn't enough the first time.
3. Type **`/talod`** (opens where you left off, Home the first time), or click the minimap button:
   - **Left-click**: where you left off (Home the first time); closes the open page
   - **Shift-click**: Gold
   - **Alt-click**: Auction House
   - **Ctrl-click**: show / hide the Enemies nearby panel
   - **Right-click**: Settings
   - **Shift + right-click**: the Guild page you used last (Recruit or Members)
4. Enemies are spotted by their nameplates. For the earliest warning, type
   **`/talod enemies distance max`** to raise the nameplate range to the maximum (41 yards).
5. Optional key bindings (game menu, Key Bindings, AddOns): open TALOD, the Loot page, and one
   recruit step.

Everything is on by default, except the stealth heuristic, fishing auto loot, session summaries,
Sell junk, loot prices for group members, Hands Free, the mini recruit window and the Classic look.
Every everyday option is on the Settings page (`/talod settings`, or `/talod <page> settings` for one
page's section); options that change what a page's next click does sit on that page.
Slash commands are a shortcut.

## ⌨️ Commands

`/talod` is the command: `/talod <page> [tab or action]`. Old commands from earlier versions still work.

| Command | What it does |
|---|---|
| `/talod` | Open TALOD where you left it (Home the first time) |
| `/talod help [page]` · `/talod find <text>` | List every command, or one page's · Go to a page, tab, setting or command |
| `/talod home` | Home: every page, what is on screen |
| `/talod settings [section]` · `/talod <page> settings` | Settings, or one page's section |
| `/talod enemies [lists]` | Enemies page: journal, kill-on-sight and avoid lists |
| `/talod enemies panel on\|off\|lock\|unlock\|reset` | Enemies nearby panel |
| `/talod enemies alerts on\|off\|test` | Enemy spotted alerts (`test` shows a sample) |
| `/talod enemies badges on\|off` · `/talod enemies flag on\|off\|reset` | Nameplate badges · PvP flag indicator |
| `/talod kos <name>` · `/talod avoid <name>` | Add a player to a list (`target` works as a name) |
| `/talod unlist <name>` · `/talod note <name> <text>` | Remove from lists · write a note |
| `/talod who <name>` | Everything the journal knows about a player |
| `/talod enemies distance [max]` | Show the nameplate distance, or set it to the maximum |
| `/talod enemies census [on\|off\|clear]` | Player census (`allies on\|off`, `friendly`) |
| `/talod enemies clear` | Empty the nearby list |
| `/talod gear [enhance\|ledger\|progress]` · `/talod gear snap [name]` | Gear page · take a named gear snapshot |
| `/talod prof [profession] [skill]` | Leveling plan, e.g. `/talod prof tailoring 150` or `60-150` |
| `/talod prof profit\|skills\|log` | Professions tabs |
| `/talod loot [foryou\|journal\|world\|wishlist]` | Loot page; `/talod loot dm` opens a dungeon |
| `/talod loot find <text>` · `item <item>` · `wish add\|remove <item>` | Search · where an item comes from · wishlist |
| `/talod gold [overview\|transactions\|trades]` | Gold page |
| `/talod ah [item]` · `/talod ah prices [item]` | Auction House page, optionally one item's market (its buyout cost in chat) · Prices |
| `/talod ah scan` · `/talod ah log` | Scan panel · history of full scans |
| `/talod ah junk` · `junk lists` · `junk always\|never add\|remove <item>` | Sell junk: status and what sold · its lists · add or remove an item |
| `/talod fish [now\|spots\|map\|log\|sessions\|goals\|stats]` | Fishing page, or this session in chat |
| `/talod fish hud` · `autoloot` · `splash` · `sound` · `end` | Fishing HUD, auto loot, loud splash, sound check, end the session |
| `/talod fish zone` · `gear` · `safety [on\|off]` | Zone fishing level, your gear and lures, fishing safety |
| `/talod groups [now\|history [parties\|raids]]` | Groups page |
| `/talod recruit [find\|invited\|results]` | Recruit page |
| `/talod recruit mini` · `who` · `invite [name]` | Mini recruit window · one /who search · whisper + invite one player (or your target); on Forever the whisper only |
| `/talod recruit next` · `key` · `handsfree [why]` · `check` | One recruit step (for macros) · set your recruit key · Hands Free · your invites of the last hour |
| `/talod members [roster\|activity\|shared\|promotions\|log\|sharing]` | Members page |
| `/talod audit [me\|target\|guild\|flagged\|everyone\|ledger\|history]` | Audit page · read yourself or your target |
| `/talod data [clear]` · `/talod data memory` | Your saved data by character · memory used and the largest stores |
| `/talod data clean [now\|auto on\|off]` · `/talod data archive [load\|move]` | Cleanup rules · the archive |
| `/talod settings reset` · `/talod settings minimap` | Reset settings and positions (logged data is kept) · show / hide the minimap button |
| `/talod about [version]` · `/talod about version` · `/talod about credits` | What's new · your version and updates · credits |
| `/talod debug errors` · `/talod debug probe` · `/talod debug perf` | Error list · client capability report · slowest work this session, for bug reports |

Macros and key binds: `/click TALODFishingSwapButton`, `/click TALODFishingLureButton`,
`/click TALODAHNextButton` (the scan panel's next search).

## ❓ What it can't do, and why

WoW Forever runs vanilla content on the modern engine, and the modern addon rules apply there:

- **No combat log.** Addons can't read it, so there's no Spy-style detection from combat events
  and no tracking of enemy cooldowns.
- **Hidden values.** The game hides a lot of unit information during combat. The panel is most
  useful *before* the fight, and shows `?` for anything hidden.
- **No enemy positions and nothing drawn in the world.** Distances come from your own spell and
  item ranges, and badges are attached to nameplates.
- **No automation.** Every action is one click by you: targeting, crafting, auction searches,
  lures and weapon swaps, guild whispers, invites and promotions, statistics requests, map markers.
  The one exception is Sell junk, off until you turn it on: when on, opening a vendor sells your
  junk (never in combat; hold Shift to skip).
- **Statistics only where the game keeps them.** The Audit page reads WoW Forever's statistics;
  Classic Era has none. Another player's gold on hand is never visible.

## 🔒 Your data

Everything stays on your computer, in your SavedVariables file. The one exception is guild
sharing: what you said Yes to on Members › Sharing goes to the officer of your guild
who asks for it, and nothing else ever leaves your computer. Recruit whispers are kept so you can
read the conversation again. The Audit page keeps other players' statistics (names, gold figures)
in the same file.
Drops you saw on the Loot page stay on your account and are never shared.

The game loads that whole file into memory at login, so a big log costs memory and loading time.
Settings, **Data** has cleanup rules that remove what is old and no longer used (opening whispers
nobody answered, old price history, items not seen on the Auction House for months) and a memory
cap (150 MB by default) that warns you when it's passed. Cleanup runs once a day on its own for a
new install; if you updated from an older version it stays off until you turn it on, so nothing
you had is deleted without your say. `/talod data clean` shows what each rule would remove.

Old entries can go to the **archive** instead of being deleted: the **TALOD_Archive** folder that
comes with TALOD is a second addon the game only reads when you open it (Settings, Data, Archive),
so what's in it costs no memory until then. Once opened it stays loaded until you /reload. Run
`python tools/data_report.py` to see what fills your saved data and what's in the archive
(`--export <folder>` writes the archive out as JSON).
The census and fishing logs contain other players' names, so think before you share those files
or the viewer pages made from them.

## 🐞 Found a bug?

Type `/talod debug errors` and copy the list into your report. If something was read wrong (a distance,
a flag, a level), also run `/talod debug probe` near an enemy player and include that. Reports go to
[GitHub issues](https://github.com/NotInTheBand/TALOD/issues) or the
[Discord](https://discord.gg/2FYCFyRczN).

## 🛠️ Source

The source is in the [GitHub repository](https://github.com/NotInTheBand/TALOD).
