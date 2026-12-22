# Changelog

## Unreleased

## 0.55.0 — 2026-12-20

### Added

- **Loot goals, Leveling.** Below level 60 the Automatic goal is now Leveling, for every class: how many mobs of your level you kill and rest from in an hour. The time to kill comes from your Damage figure (the simulator, or the estimate from your stat weights); the time to rest is what the mob deals through your armor, defense, dodge and parry, eaten back with the best vendor food for your level and your Spirit's health regen while sitting. A gain shows "mobs per hour 41.2 → 43.0 · kill 18 s, rest 9 s" in its tooltip. You can also pick Leveling in the Goal menu or with `/talod loot goal leveling`. At level 60 the Automatic goal follows your talents again.
- **Home:** says once when Leveling becomes your Automatic goal, and once when you reach level 60 and it moves on.
- **Loot settings, Goals:** what each goal counts, and everything Leveling assumes with where its figures come from. A gain's tooltip names the first assumption and how many more are listed there.
- **For you:** the note under the list names what the gain counts for your goal.

### Changed

- **Mana is not counted yet:** for a class that uses mana, an item whose Intellect, Spirit or mana per 5 seconds differs from what you wear shows its Leveling gain as partly unknown ("+?").

## 0.54.3 — 2026-12-20

### Changed

- **End of day, roster reads:** once the receipt comes back, the "Roster reads" line says "confirmed, dropped from this computer", as the guild bank line says "confirmed sent". The setting's help text now says the reads go to your guild's bot.
- **Craft tracker:** the Track it button on a recipe's preview is written in plain white like the tracker's other buttons, not green.

## 0.54.2 — 2026-12-19

### Fixed

- **Free-for-all zones on WoW Forever.** TALOD read a PvP subzone (for example a contested town inside a zone) as a free-for-all zone, so players of your own faction could be kept in the Enemies nearby list there. A zone now counts as free-for-all only where the game itself says "Free-For-All Territory".

## 0.54.1 — 2026-12-16

### Changed

- **Guild bank gifts and ten-minute roster reads are on by default.** "Keep guild bank gifts for the End of day export" and "Keep ten-minute roster reads for the End of day export" (Settings › Guild) now start on, and are switched on once for anyone who had them off from before. Turn either off there and it stays off. Roster reads still run only while you are an officer, and both stay on this computer until you send the End of day export.

## 0.54.0 — 2026-12-15

### Added

- **End of day, member journeys:** officers can turn on "Keep ten-minute roster reads for the End of day export" (Settings › Guild, off by default). Every ten minutes TALOD reads the guild roster: who is online, their level and zone. The End of day export carries the reads to your guild's website, which shows where members play and how they level; typing the receipt drops them from this computer. The "Roster reads" line says how many wait.

## 0.53.0 — 2026-12-15

### Added

- **End of day, Tidy up:** once your guild's bot has confirmed everything in your last export (its groups, chat, member list and guild bank gifts), step 3 offers Tidy up. It moves the exported group records and guild bank gifts to Archived, where they stay 30 days, and removes the exported guild chat. Until then a line says which receipt is still missing.
- **End of day, Archived:** a new chip lists archived groups with the day they go. Restore puts a group back under Exported; Include again sends it once more. The Groups page leaves archived groups out and counts them in its footer.

### Changed

- **End of day, receipts:** typing the chat receipt no longer removes the chat at once: it waits for Tidy up. When guild chat storage fills, chat your guild's bot already confirmed is removed first, so recording never stops for it.
- **End of day, test receipts:** a receipt starting with T- (from a test copy of your guild's site) marks nothing: what it took goes out again in your next export, and Tidy up is never offered after it.

## 0.52.0 — 2026-12-15

### Added

- **Auction queue:** a panel beside the Auction House (WoW Forever) to cancel your undercut auctions and post again what came back, one auction per press. Cancel undercut adds a cancel for each of your auctions that a look from the last hour shows undercut, with the price it would go back up at; Post again adds a post for each item that came back this session (a cancel, or an expired or cancelled auction taken at the Auction mail panel) and is in your bags, at the Sell page's price, never one a vendor beats, with its deposit. Nothing is sent until you press Next: one press sends the first step, and the next press waits for the Auction House to answer. Every step is checked again before it goes: an auction that sold or changed, an undercut no look from the last hour still shows, an item that moved in your bags, or a deposit the Auction House doesn't say or you can't pay stops the queue there. The queue empties when you close the Auction House or a fight starts. Settings › Auction House › Auction queue panel turns it off.

## 0.51.0 — 2026-12-15

### Added

- **Auction mail:** a panel beside the open mailbox lists the Auction House's letters before you take any: sold auctions first, then outbid money, auctions won, and expired and cancelled auctions coming back, each with its money and items. One press of Take next takes one letter, its money and its items; the next press takes the next once the mailbox has answered. Letters from players (even ones titled like the Auction House's) and letters with cash on delivery are never taken there, nor item letters while your bags are full, and nothing is taken in combat. When you close the mailbox, one chat line says what was taken. Settings › Auction House › Auction mail panel next to the mailbox turns it off.

## 0.50.0 — 2026-12-15

### Added

- **Crafting queue:** line up several recipes, each with a count, and make them in order. In the craft tracker, Queue it adds its recipe and count; the Craft queue window (also /talod queue, and Home › On screen) shows the steps in order, which ones your bags can make now, what each still lacks after the steps above it (what an earlier step makes counts for the later ones), and what the whole queue still has to buy and what that costs. One press of Craft next starts one step: the first recipe, with what is left of its count, like the game's Create button with a count. The next press starts the next step. Nothing is made in combat, a press while a step is still being made does nothing, and only crafts the game reports made are counted; a recipe leaves the queue once its count is made. Up, Down, + / − and Remove change the list; /talod queue next is one press from a macro.

## 0.49.2 — 2026-12-15

### Fixed

- **Orange buttons:** the dark words on orange buttons and tags (Build export, Goes in) no longer carry a shadow that doubled their letters.
- **End of day, copy box:** the box with the export now always opens on top of TALOD's window, never under it.
- **End of day, guild bank gifts:** once the receipt is typed, the "Guild bank gifts" line says the gifts were confirmed sent instead of still waiting for the receipt.
- **End of day, Export column:** steps 2 and 3 keep a little space between their lines when they wrap.
- **End of day, step 1:** when guild chat and guild bank gifts both wait, the note under Build export names both.
- **End of day, last export:** a receipt for the member list, chat or bank gifts alone no longer reads as the whole export confirmed: the foot says its groups wait for their own receipt (the one your guild's bot sends once you confirm them).

## 0.49.1 — 2026-12-15

### Changed

- **Prices follow a market that moved.** What an item counts at when you sell it (Fishing, Professions, Sell junk
  and the Market window), the Auction desk's relist value and which looks count as overpriced now go by the last
  two weeks of looks instead of every look you ever took. After a slide, a sale is no longer valued at the old,
  higher price; the desk's Usual row says "recent" and shows the two-week price beside it, with the slide when
  it is falling. After a lasting change, the new level is no longer read as an odd look.

## 0.49.0 — 2026-12-15

### Added

- **End of day, guild bank gifts:** the End of day export now carries the guild bank gifts kept since the last one, for your guild's website to count on members' profiles. Typing the receipt marks them sent (nothing is deleted); the "Guild bank gifts" line says how many wait.

## 0.48.1 — 2026-12-15

### Changed

- **End of day export:** groups are no longer all ticked for you. Only guild parties (you and at least one member of your guild) and event parties are ticked; a pick-up group, raid or battleground without your guild's members waits unticked until you tick it. Each row's state says why: "Guild party", "Event party", "Ticked" (by you), or "Not ticked" with "No other member of your guild was in it". Tick all and none still work.

## 0.48.0 — 2026-12-15

### Added

- **Loot goals.** Every gain now says what it is better for. A Goal button in Loot's title bar picks it: Damage (the simulator) or Survival (tank), or Automatic, which follows your talents (a Protection warrior or paladin, or a bear, gets Survival). Survival is worked out from your armor, defense, dodge, parry, block and health: how many swings of a level-matched attacker it takes to drop you. Healing, Threat, Leveling and PvP goals are listed and come later.
- **Also show:** one more goal's figure under the main one, in list rows and the item detail. A tank sees Damage beside Survival unless you pick another.
- **Played as:** pin the spec and rotation the Damage figure is played with (Auto picks the best rotation each run). Best in Slot shows the same Goal button in its filter bar.
- **Lighter armor:** with Survival, an item of a lighter armor kind than you wear there says so in its row, tooltip and roll note.
- **Home:** says once when a talent change moves your Automatic goal.

### Changed

- **Loot, search:** the gain column is headed with the goal when it is not Damage.

## 0.47.1 — 2026-12-15

### Changed

- **Loot, item tooltips:** the notes under an item's gain (what it assumes, what it leaves out, set and weapon notes) each start a line of their own instead of running together on one line.

## 0.47.0 — 2026-12-14

### Changed

- **Deals no longer list items that are only sliding down.** When an item's price has fallen over the last days, a
  deal is now measured against what it sold for lately instead of its two-week usual price, so something that just
  follows a falling market stops showing as a bargain. A price falling 10% or more over 14 days says so on the row
  ("falling 18% in 14 d"), and the tooltip shows both prices.

### Added

- **Holdings for TALOA.** TALOD now remembers what each character holds in its bags (at logout), bank (while it is
  open) and mailbox (when you read it), so TALOA's Portfolio can value everything you own, not only your listings.
  Nothing changes in game.

### Fixed

- **Guild chat export:** a member seen twice in the same hour under two spellings of their name is sent once and
  counted as left out, instead of as two members.

## 0.46.0 — 2026-12-14

### Added

- **Guild bank gifts (Settings › Guild › Roster):** "Keep guild bank gifts for the export" keeps the gold and items members put in the guild bank on this computer, for your guild's site to count. With the guild bank window open it reads the window's gold and item logs (deposits only). For guilds that keep their bank on a character, "This character is the guild's bank" (on that character) counts gold and items guild members mail it, when you take them from the letter, and trades where it gives nothing back. Only members on your roster count, never your own characters, a COD letter or a returned one. Off by default. Sends nothing; your guild's site reads it from the End of day export once it supports it.

### Changed

- **Loot, All upgrades:** while Run my gains updates the list, it keeps each row in place and redraws only the rows on screen, so the game stays smoother.

## 0.45.0 — 2026-12-13

### Added

- **Damage simulator.** TALOD plays out a fight against a target dummy with your own character (your stats, weapons,
  talents, the ranks you know, your set bonuses and racials) to work out your damage per second and what an item would
  change. It runs a little each frame, only when asked, and waits while you are in combat. Settings › Loot › Simulator
  sets its speed (smooth, fast, turbo).
- **Every class:** Arms and Fury warriors; Combat, Assassination and Subtlety rogues (with your poisons);
  Marksmanship, Beast Mastery and Survival hunters (with your pet, or a stand-in of your level when none is out);
  Fire, Frost and Arcane mages; Affliction, Destruction and Demonology warlocks (your Imp fights too); Shadow priests;
  Retribution paladins; Enhancement and Elemental shamans; Feral (Cat Form) and Balance druids. Tank and healer specs
  get a result of their damage, marked "damage only". Casters and paladins spend mana as you would, so Intellect and
  Spirit show what they are worth for you.
- **Gains for you everywhere.** Every gear item shows what it gains you: your simulated DPS change as a percentage,
  with its error. Until an item has its own simulation, the number is estimated from your stat weights and marked ≈.
  When nothing can tell (a stat the game hides, an item not loaded yet), it shows `?`, never 0. Rings, trinkets and
  one-hand weapons are compared against the weaker of your pair, and show `?` while one of the pair is unknown.
- **Set bonuses count.** A gain that breaks or completes a set bonus says so ("breaks your 3-piece bonus"); a bonus
  the simulator cannot play out says "effect not counted".
- **Buffs:** results use None (your own gear: your current buffs are taken off), Your current buffs, Raid ready (a
  typical set for your role and faction) or Custom, with switches for flasks, elixirs, food, weapon oils and stones,
  scrolls, potions, world buffs, party buffs and target debuffs, under the game's stacking rules. Every result names
  the buffs it used.
- **For you ranks by gain.** The banner names the place with the most gain to expect per run, Next upgrades shows the
  best item per slot with where it drops, All upgrades is sorted by expected gain, and dungeon cards count their
  upgrades. A status line shows what the simulator is doing, with **Run my gains**. Your gains run by themselves
  after the login warm-up, out of combat, and again after a gear change, when your gear has none yet (a setting).
- **Simulate this item** in every item menu: works out that one item's gain and opens Best in Slot › Your gear with it
  compared against what you wear. Nothing is equipped.
- **New tab: Loot › Best in Slot** (`/talod bis`): your best gear for your level on one paper doll.
  - **Sheet:** the set with each slot's gain and the total over what you wear; it says how items are rated.
  - **Your gear:** your DPS and its error, each ability's share, your stat priority, what the simulator read from the
    game, and the options every run uses (target level, fight length, front or behind, buffs). **Check against your
    own DPS**: type what a meter showed you, or compare with your last fight where the game's damage meter answers.
    When the last two checks miss by more than 10%, results are labelled **rough**.
  - **Planner:** pick any item for any slot, simulate the set and compare Set 1, Set 2, what you wear and Best in Slot
    side by side, each with its own planned talents.
  - **Run BiS search:** rates every item from the places the filter allows, simulates the best per slot, then the
    whole set. It pauses in combat; a small progress bar with Stop shows while the page is closed (a setting).
- **Gain line in item tooltips**, a Gain column on Auction House › Prices, and a read-only **note beside loot
  rolls**: whether the item is an upgrade for you and by how much, what it would replace, and a suggestion
  (Need, Greed, Greed or pass, or Your call; `?` when it cannot tell). It never rolls for you.
- **Upgrades only** on the Journal, Open world, the Wishlist and search results: drops whose gain is unknown are hidden
  and counted, never passed as upgrades. The Wishlist has **Add my BiS**.
- **Journal quests** show their status (in your log, ready to turn in, done, available, or locked and why) and their
  chain, with **Mark giver**, **Mark turn-in** and **Mark next step**. A boss's model shows beside its heading.
- **Search results** have a list per category (items, mobs, quests, instances, zones) with its own columns and
  filters; open-world mobs can be searched.
- **Gear:** right-click a slot in Gear › Gear for its upgrades; Gear › Ledger shows the gain predicted for an item next
  to what your sheet really gained.
- **Dungeon entrances on the world map:** each dungeon and raid entrance gets the game's entrance icon on its zone
  map. Hover it for the level, what is in it for you and your wishlist; click to open it in Loot › Journal (a shared
  entrance, like Scarlet Monastery, lists its wings); right-click to mark the entrance. After Mark entrance the pin
  pulses while the map shows that zone. In combat the map is left alone and only the Loot page opens. On by default:
  Settings › Loot › Map, or Home › On screen.
- **Settings › Loot › Rate items by** (simulator or stat weights), with a one-time note on Home.
- **Commands:** `/talod bis [sheet|gear|planner]`, `/talod loot sim [gear|bis|stop]`, `/talod loot export` (your
  character as the simulator sees it, to copy). New key binding **Best in Slot**.
- **`/talod probe`** reports what your game answers for the simulator, quests, the boss model and the damage meter.

### Fixed

- **Loot › Journal:** clicking items in a large dungeon (Uldaman, Scholomance) no longer stutters; only the rows that
  change are redrawn.
- **Loot › For you:** Run my gains and the Best in Slot search no longer stutter while they run.

## 0.44.0 — 2026-12-13

### Added

- **Settings tour:** a short window that opens once after you log in, walking through the switches most players look at first, the private ones first: keeping guild chat for the export (officers, off by default), the update channel, logging every player you pass, your groups' chat and group announcements; then what may appear on your screen and what is recorded about your own play. Each switch says what it does and changes only when you flip it; Skip leaves everything as it is. Settings › General › Take the tour, or /talod intro, opens it again.
- **Guild › End of day:** the officers' export has its own place in the page list, under Guild, instead of the last tab of Members. /talod eod opens it; /talod members export still works. Members in a rank that cannot export don't see it in the list.

## 0.43.2 — 2026-12-13

### Changed

- **Gold page:** the "Totals are being reworked" notice is gone. Each line now says how its kind was told, deposits
  count once per auction, and a source opens the items behind it.

## 0.43.1 — 2026-12-13

### Fixed

- **Professions › Profit › In my bags:** when you can make more than the Auction House listed, the "from your bags" line
  now says the Auction House price they count at and how many go to a vendor, so the batch sum can be checked. The header is
  shorter ("+3s 80c a craft") so it is no longer cut off.
- **Gold › Overview, the items behind a source:** counts read "gave x9" instead of "-9", and the hover shows money as
  "1s 32c" like the rest of the page.
- **Auction House › Sell:** the last tip under "Why this price?" is split in two lines so it is no longer cut off.

## 0.43.0 — 2026-12-13

### Added

- **Gold › Overview, where it came from:** click a source (Vendor, Auction, Loot...) to see the items behind it: what
  you got and gave of each, and the money of the lines it was the only item on, adding up to the source's total.
  Auction sales name their items from your auction letters. Click an item for its prices.

## 0.42.1 — 2026-12-13

### Fixed

- **Gold › Transactions:** each line's tooltip says how its kind was told: the trade window, the letter you took it
  from, your own action, or a guess from the window that was open. The game never says why money moved.
- **Bids:** bids from a search the game says is not complete no longer show a saving, since the cheapest buyout may
  be on a part not read yet.
- **Deposits in Auction House plans:** an item that does not stack pays at least the minimum deposit for every
  auction, not once for the lot. Posts that paid only the minimum no longer raise the learned deposit share.

### Changed

- **Where a price comes from, and how old it is:** the usual price shows the day of its newest look, and "old" once
  that is over 14 days (Prices tab, item tooltips). An Auctionator price shows its day. The loot chat line's Auction
  House price says "usual", "usual, old", "last look" or "Auctionator". Under an Auctionator price the item
  tooltip's auctions line says it comes from your own looks.
- **Gold › Overview:** "Gold by character" shows the day each other character's gold was read.
- **Craft tracker:** mailbox counts say when the mailbox was last read.

## 0.42.0 — 2026-12-13

### Added

- **Worth making?** Professions › Profit › In my bags now compares making each recipe and selling it with selling
  its materials as they are, both after the Auction House cut, with a "Sure?" tag that says how good the prices are.
  Pick a recipe for a receipt of the two sums, each price with where it came from. A missing price makes the result
  `?` and names the item to look up; nothing is guessed.
- **Craft N:** one press on that receipt starts one craft of everything your bags make, like the profession window's
  Create with a count. Open the profession window first.
- **Sell it:** once the craft tracker's recipe is made, Sell it opens Auction House › Sell with what you made picked,
  and a way back to Profit.
- **Why this price?** Auction House › Sell shows, for the item you pick, the lowest price now, the usual price, what
  you get after the cut and the deposit, each with where it came from. You still post with the game's own Create
  Auction.
- **Plain words:** hover Usual, After the cut, Deposit, Sell chance or Lowest now for a one-sentence explanation.

### Changed

- **Crafts that pay** on Auction House › Today opens Profit with In my bags on.
- **Auction House › Sell:** clicking an item shows why its price is what it is (and searches it while the Auction
  House is open); the Prices button opens its graph.

## 0.41.0 — 2026-12-13

### Added

- **Craft tracker, Max:** sets the number of crafts to as many as the materials in your bags make now. When you are already tracking the craft, the crafts you have made count in the total. It only sets the number: Craft next still starts one craft per click. It is greyed out, with the reason, when your bags hold none of the materials.
- **Auction House › My auctions › Auctions, Group identical:** a switch that shows auctions of the same item, stack, price, status and character as one row with how many (x12). A total shows >= (at least) for sales and <= (at most) for losses when some of the group's money is not known. The time range and the status chips still apply. Turn it off to see each auction.
- **Alerts, several enemies at once:** when 3 or more enemies appear within 5 seconds, one line with the count ("5 enemies nearby + 2 ? · 1 KoS · 2 higher level · nearest 20–30 yd") replaces a line each, with one chat line. The first two still alert one by one, and kill-on-sight and loud alerts always do, with their sound. Players the game hides are counted as ?. On by default; Settings › Alerts › How to alert turns it off.

## 0.40.1 — 2026-12-12

### Changed

- **Members › End of day:** a group marked as an event party now says so in the export, so your guild's bot shows which groups were events. Your guild's bot must be up to date to read it.

## 0.40.0 — 2026-12-12

### Added

- **Members › End of day (officers):** the Export tab is now End of day. Its export carries your guild's member list as well as your groups and guild chat: every member's name, class, level, rank, zone, public note, online now or when last online, and officer notes when your rank can read them. Your guild's bot or website keeps its member list in step from it. A member your guild's bot or website can't take is counted, never guessed, and the list goes in whole or not at all.
- **Receipt:** a receipt that confirms the member list says so, and the tab shows when a list was last confirmed.

## 0.39.0 — 2026-12-12

### Added

- **Event parties (Groups page):** an event host can mark the group they are in, or one in History, as an event party with the new **Event** button (or `/talod groups event`). **Copy names** (or `/talod groups names`) then gives every character who was in the group since it was marked, on one line, ready to paste into your guild's bot for the event's PAP. Over 40 names come in parts of 40, since your guild's bot takes 40 at a time: each press copies the next part (or `/talod groups names 2`). Event parties are tagged "event" on the Groups page.

## 0.38.10 — 2026-12-11

### Fixed

- **Auction prices:** a session where the game gave no realm name saved prices, full scans, bids and your listings under a house with no realm. They are now kept under your realm (TALOD finds it from your other characters there when the game gives none), and data saved that way moves to your realm's house the next time you play a character of that realm.

## 0.38.9 — 2026-12-10

### Changed

- **Settings page:** the first open in a session no longer stalls the game on characters with a lot of saved data; its sections fill in over a moment.

## 0.38.8 — 2026-12-10

### Changed

- **Loot page:** opens faster the first time in a session; its quest lists read only the names they show.

## 0.38.7 — 2026-12-10

### Fixed

- **Guild and Gold names on WoW Forever:** a realm whose name holds a hyphen is learned whole from the names the
  server writes, so players from there are known as from that realm and not given a half realm name.

## 0.38.6 — 2026-12-10

### Fixed

- **Gold › Trades and your own characters:** a realm whose name holds a hyphen is read whole, so a player there is
  counted once, and your own characters there are known as yours (transfers between them are not income or spending).

## 0.38.5 — 2026-12-09

### Fixed

- **Gold › Trades:** a player named once with your realm and once without it (a letter names only the player) is
  counted once in the number of players.

## 0.38.4 — 2026-12-09

### Fixed

- **Gold › Overview:** with all characters shown, the "Gold over time" chart no longer loses every earlier day when
  another of your characters is read for the first time. Days before that show the gold of the characters read by
  then, drawn faint, and pointing at one says how many characters it counts. The day another character first counts
  is not shown as a gain.
- **Gold › Trades:** the count of players counts each player once, not once for every letter subject.
- **Auction House:** "listed now" (My auctions › By item, and the item's "You" line) no longer counts an auction past
  its end whose letter has not come yet; it shows as "may have ended" instead.
- **Craft tracker:** a craft that only a vendor buys now reads "a vendor pays", not "after the cut"; when only some
  go to the Auction House, it says how many go to a vendor.

## 0.38.3 — 2026-12-09

### Changed

- **Members › Export:** a group gathered by another of your characters now reads "Gathered by" and that character's
  name, without your own realm (pointing at it still shows the full name). A state too long for its column is cut
  inside it instead of running over Marks.
- **Members › Export:** a group longer than 24 hours now shows it in its Length, marked like the other warnings, and
  no longer at the end of its name where it was cut off. Pointing at it still says what is left out.
- **Members › Export:** the receipt's answer lines (groups, then chat) sit on lines of their own, spaced so a wrapped
  line no longer crowds the next one.

## 0.38.2 — 2026-12-09

### Changed

- **Auction House › Sell junk:** the Sold, Always sell and Never sell lists are prepared in the background after a
  change, so opening one the first time no longer costs a long frame with a thousand items on it.

## 0.38.1 — 2026-12-09

### Changed

- **Known recipes** are saved with the recipe's number as well as its name, so tools that read your saved data can
  tell them apart. Nothing changes in game; older versions read the new data as before.

## 0.38.0 — 2026-12-09

### Changed

- **Crafting profit counts what you would really pay and get:** buying materials walks the listings you read in the
  last day, from the cheapest up; an older list is no longer today's price. Without a fresh list the usual price over
  the last 14 days stands in, marked "about". A crafted item counts at the lower of its usual price and the listing as
  deep as you sell (the 20th cheapest for 20), so one cheap listing no longer makes a recipe look better than it is.
- **Materials from your bags** count at what they would bring if you sold them instead, so "From your bags" shows
  what crafting adds.
- **Professions › Profit:** each price says where it comes from ("3rd cheapest listing, your search 20:14", "usual
  over 14 days", "vendor, built-in list", "Auctionator, yesterday"), and the cut is always shown. A profit built on
  usual prices or a part of the list reads "about", "at least" or "at most" (in the list: ~, >=, <=), and is green or
  red only when it is surely a gain or a loss. Its tooltip names the prices that made it so.
- **Prices that are never used for profit:** the built-in Wowhead average, a usual price whose newest look is over
  14 days old, and an Auctionator scan older than yesterday. Such a material shows "?" with the reason, and so does the
  profit. The leveling plan shows fewer prices until you look items up on the Auction House.

### Fixed

- **Professions › Profit, margins below zero** rounded a point too low (-87% showed as -88%).

## 0.37.0 — 2026-12-09

### Fixed

- **Auction House search list:** a search for an item you had already looked at in the last few minutes no longer ends
  in "none listed (or no answer)": the price it read now counts. At a neutral auction house the search list now reads
  that house's prices too.
- **Auction House › Buy › Deals:** when the last look did not show every auction of an item, the units and their cost
  now read ">=" (at least), and the tooltip says more may be listed at that price.
- **Tooltips on rows:** a label and its value that do not fit side by side are shown as one line, "Label: value",
  that wraps, so a value is never cut off.
- **Auction House › My auctions:** an expired or cancelled auction whose deposit is not known shows "?" instead of
  "-0".

### Changed

- **Gold page:** a notice at the top of each tab says the totals are being reworked. Each transaction is a real change
  in your gold; where it came from is {name}'s best guess.

## 0.36.12 — 2026-12-09

### Fixed

- **Guild chat for your guild's bot (officers):** after a long time with many short play sessions and few guild chat
  lines, or with many members online, an export could stop moving forward and never send the chat lines that came
  next. An export now always moves forward, so every line goes out once over the next exports.
- **Tooltips on rows:** a tooltip whose text wraps has a little more room at the bottom, so its last line never
  touches the border.

## 0.36.11 — 2026-12-09

### Added

- **Refused actions are remembered:** when the game refuses something TALOD tried, a short line is kept in your saved
  data (the last 20, across play sessions): what was refused, whether you were in combat, where it came from and
  which TALOD windows were open. `/talod probe` shows how many there are and the newest. Nothing is shown in chat.

### Changed

- **Tooltips on rows stay on screen:** pointing at a row (lists, the Overview, the fishing HUD) shows its tooltip
  above the row at its left edge, or below it when there is no room above, and never past the edge of the screen.
  Long lines in it wrap, so the box stays narrow enough to fit.
- **Professions › Plan:** the text of a Make line now runs into the empty cost room and stops just before its Craft
  button, so long names are cut off less.

### Fixed

- **Auction House at a neutral house (Classic Era):** your listings now also note which auction house they were seen
  at, so tools reading your saved data can match them with that house's prices.

## 0.36.10 — 2026-12-09

### Fixed

- **Overview in a fight:** the panel grows, shrinks and moves again during combat. Before, its name buttons (click a
  name to target) tied the panel down for the whole fight, so new enemies did not show and moving or resizing it did
  nothing. The name buttons are still hidden in a fight and come back when it ends.
- **Fishing HUD in a fight:** the same for the HUD: its Lure and Weapon line buttons and the apply-lure button no
  longer stop it from growing or moving in combat.
- **Overview footer in a fight:** one line inside the panel again. With a target it shows the target line in place of
  the hint (before, both were drawn over each other and the line ran out past the panel's left edge). A line too long
  for the panel ends in "..." and shows whole when you point at it.
- **Name buttons follow the Overview:** they now leave with it whenever it is hidden, and move with it right after a
  drag instead of a moment later. The same for the fishing HUD's Lure and Weapon line buttons.

## 0.36.9 — 2026-12-08

### Fixed

- **Professions › Plan:** costs in the steps line up in one column: a step without a Craft button keeps the
  button's room empty, so its cost sits under the other costs, not under the Craft buttons. **Recruit › Invited**
  lines up the same way for players with no button.
- **Lists with buttons** (Plan steps' Craft, Commands' Copy): a line no longer runs under its button; a long one is
  cut with "..." before the costs and the button, and its tooltip shows the whole line.

## 0.36.8 — 2026-12-08

### Changed

- **Auction House › Prices:** an item seen only once shows "new" beside Lowest and Supply instead of a question mark, as
  there is no earlier look to compare with, and its Usual line says "1 look".

### Fixed

- **Members › Export:** the State column shows its labels again (Not exported, Can't go in, ?), Marks reads none
  instead of an empty box, and each column title sits over its own column.

## 0.36.7 — 2026-12-08

### Fixed

- **Characters saved twice:** on Forever, a character whose surname loaded late could be saved as a second character
  with only its first name. Its data is joined again with the right character at the next login, nothing is lost, and
  it no longer happens. Your groups, gold history, journal and other records show under the one character again.

### Added

- **`/talod probe`** shows how long the game took to give your character's surname over the last 20 logins and reloads.

## 0.36.6 — 2026-12-08

### Fixed

- **Members › Export:** right after logging in, before the game gives your character's name, the tab no longer says
  your groups are not exported or that nothing is new: it waits for the name, then shows your groups without being
  reopened. Groups that can't go in say why, groups from your other characters are counted apart, and the note under
  Build export says what will go in. Marks with none set read "none".

## 0.36.5 — 2026-12-07

### Added

- **Overview, muted alerts:** while enemy alerts are muted, a grey "Muted" tag sits beside the enemy count, so the state
  shows without relying on colour. On a narrow bar the title gives way first; the count is never cut. The bell's tooltip
  now says that muting also silences kill-on-sight players and vanished stealthers, while the list and count keep
  showing every enemy.

### Changed

- **Sell junk:** the moment a vendor window opens is lighter, leaving room for the game's own window; selling starts
  just as quickly.

### Fixed

- **Professions › Profit:** prices, profits, margins and trends that aren't known yet show ? instead of a dash, on the
  Auction House's Prices tab too.

## 0.36.4 — 2026-12-07

### Fixed

- **Blizzard errors:** fixed TALOD causing game errors since 0.36.0: the game refused to remove a guild member, and
  errors could follow in other game windows.

## 0.36.3 — 2026-12-07

### Fixed

- **Members › Export:** opening a guild page soon after logging in could show every tab at once.

## 0.36.2 — 2026-12-01

### Changed

- **Clear exported chat:** the warning now says plainly that your guild's bot won't get the cleared lines.

## 0.36.1 — 2026-12-01

### Changed

- **Members › Export:** the screens now say the export goes to your guild's bot, which is where you paste it and
  where the receipt comes from.
- **Members page tag:** turns red from 90% full guild chat storage, like the tag on the Export tab, and still shows
  the percentage.

### Fixed

- **Export, guild chat shortened to fit:** when only part of the kept guild chat fits in one export, the screen now
  says from what time the rest waits for the next export.
- **Clear exported chat:** when no receipt has confirmed the export yet, the warning stands on its own line under
  the count, so it is hard to miss.
- **Clear exported chat:** the next export now shows the cleared stretch as missing instead of skipping over it.

## 0.36.0 — 2026-12-01

### Added

- **Members › Export (officers):** a new tab that gathers your guild's closed parties and raids, and the guild chat
  you kept, into one text to copy and paste on your guild's website, where it keeps attendance. Tick the groups that
  go in, build, copy, then enter the code the website gives back: the groups it took are marked Exported. Include
  again sends a group once more. Clear exported chat removes chat already exported from this computer, after you
  confirm.
- **Groups › History, officers:** each group shows whether it was exported, is in the next export or changed after
  it. Marks and notes per member (bench, late, early, a short note) and a bench list of players who were not in the
  group: pick them from your roster or type a name. Late and early are filled in from join and leave times; change
  them as you like.
- **Keep guild chat for the export:** Settings › Guild, off by default, officers and the guild master only. Guild chat
  lines you see, who was online each hour, and joins, leaves, kicks and rank changes are kept until you export them.
  Turning it off keeps nothing new and deletes nothing.
- **Space for kept guild chat:** a chat line and a tag on the Members page when it is getting full; once full, the
  oldest lines make room. Entering the website's code after an export frees the space.
- **/talod guild export:** opens the Export tab; followed by the website's code, checks it.

### Changed

- **Groups cleanup:** groups not yet exported are kept by the automatic cleanup. If that history ever gets very
  large, the oldest go and one chat line says how many.

## 0.35.2 — 2026-11-29

### Added

- **Overview, Forever:** hidden health and power now show as numbers and a coloured bar, the same as readable
  ones, in and out of combat, on friendly and enemy nameplates. In a battleground or arena they stay `? HP` / `?`.
  If the game refuses one piece (the number, the percent, the colour), only that piece falls back.
- **Overview:** the health text follows the column's width: `38%` and `1327 / 3500` side by side when it is wide,
  `1327 / 3500` at the default width, the current amount alone when narrow. Power shows the current amount, and
  current / max when the column is wide. Large numbers read `12.4K`.
- **Overview, Casting:** a hidden spell name is shown where the game allows it, otherwise `Casting ?`. A thin bar
  and the seconds left run under the cast when the game gives its time.
- **Tooltip:** the row's tooltip shows `Health 1327 / 3500 · 38%` and the power as `Mana 2140 / 3000`. On Forever,
  `Interruptible: ?` (the game does not say).
- **/talod probe:** lists where the game refused a TALOD call, if it ever does.

### Changed

- **Overview:** the health bar colours are the safety tones (green, yellow, red), and follow the colour-blind
  setting, readable or hidden.
- **Overview:** power bars use the power's own colour (mana blue, rage red); grey only when the type is unknown.
- **Overview, Forever:** the health header's tooltip says hidden health can't be sorted.
- **Overview:** the Name column keeps room for the name after the class icon; columns fold away whole before Name or
  Range get too narrow. Clicking a name targets only from the Name cell, never from Health.
- **Overview, Forever:** `Targeted by` starts folded and reads `?` (the game doesn't say), and `Most targeted` isn't
  shown. The suggested target uses raid markers and units targeting you; the setting says so on this realm.

### Fixed

- **Overview:** a hidden bar's grey is now the same grey as the rest of the window.
- **Overview and Enemies panel:** `Dead` is capitalised and muted.
- **Range in fights:** TALOD no longer makes range checks the game refuses in combat; the Range column shows a spell
  bracket or `? yd`.
- **Recruit, Forever:** recruit whispers no longer go to a name ending in `-` when the game hasn't given the realm yet;
  recruiting waits with one message and goes on by itself once it does. Saved names with it are repaired.
- **Recruit key:** one step per press; holding the key never steps again.
- **Overview tooltip:** the suggested target's tooltip no longer says `In combat: click the nameplate to target.` out
  of combat; in a fight it ends like every other row.

## 0.35.1 — 2026-11-29

### Added

- **Overview, resize:** while unlocked and out of combat, drag the right edge for the width, the bottom edge for the
  rows (3 to 30) or the corner for both; double-click an edge to reset it. Until you drag a width each tab keeps the
  width it has today. Drag the line between two column headers to trade width between them; the reset button in the
  title bar, or the header's right-click menu, sets the columns back. More units than rows: the mouse wheel scrolls.
- **Overview:** Forever shows players as first name and surname when the game gives the surname.

### Changed

- **Overview:** click a name to target (out of combat), not the whole row. The name lights up and is underlined.
- **Overview:** narrow column headers use short names (HP, Cast, By, Tgt); the full name is in the tooltip.

### Fixed

- **Overview:** on Forever a nameplate's hidden health and power now draw in the bar (grey, the text stays `? HP` or
  `?`); before, the bar stayed empty.

## 0.35.0 — 2026-11-28

Needs a game restart (new files). After a `/reload` without a restart the rest of TALOD works as before, but the
panel shows only the Enemies list, without tabs, until you restart the game.

### Added

- **Overview:** the Enemies panel grows tabs. Enemies is the panel you know; Combat, Group targets, Friendly and
  All show columns (range, name, health, power, casting, target, who in your group targets it, and tags). Right-click
  a tab to choose what it shows, add your own tabs (rename, move or delete them), or hide one. Right-click a column
  header to choose the columns and the sort. A narrow panel hides whole columns and says how many.
- **Overview:** the game's hidden values show as "?" and never sort or filter a unit away.
- **Overview, Suggest a target (off by default, Settings › Enemies):** marks at most one row: the hostile unit most
  of your group targets, then the highest raid marker. A unit is never suggested when the game hides whether it is
  hostile, its target, its raid marker or whether it is dead. It never targets for you.
- **Overview:** out of combat a row click targets that unit; in combat rows only show (click the nameplate to target).
- **Settings › Enemies:** Show NPCs on the Overview (off), Suggest a target (off), and how far "Losing health
  fastest" looks back (2, 3 or 5 seconds; 3).

## 0.34.10 — 2026-11-22

### Fixed

- **Guild:** no more short freeze at login or when the guild roster updates.
- **Sell junk:** conjured items (such as Conjured Water), food and drink are always kept, unless you put that
  very item on Always sell. A conjured item on Always sell is sold only after you confirm it with the command shown
  in chat.

## 0.34.9 — 2026-11-16

### Fixed

- **Announce to your group** on WoW Forever, where the game hides your own mana: "out of mana" is announced when you
  can no longer cast your cheapest spell (no percent in the line, the threshold does not apply there).
  When even that cannot be read nothing is said, and the "Out of mana" setting says why.

## 0.34.8 — 2026-11-15

### Fixed

- **Announce to your group** says "drinking" once per rest: several waters in a row no longer post a line each.
- A line the game refuses is not retried for a minute; after three refusals that announcement pauses until `/reload`
  with one note in your chat.
- In a battleground or instance raid nothing is said unless "Also in raids" is on.
- A `/reload` while your mana is already low no longer repeats the out-of-mana line.

## 0.34.7 — 2026-11-15

### Added

- **Announce to your group** (Settings › Groups, the Groups page title bar, `/talod groups announce`): tells your party
  in chat when you run out of mana ("OOM", below a threshold you set, 10 % by default) and when you sit down to drink or
  eat, with your mana or health and how long you need, so the group waits before the next pull. Off by default; once on,
  out of mana and drinking are on, eating is off, and it speaks only in dungeons, and in raids only with raid chat turned on (both switchable).

## 0.34.6 — 2026-11-13

No game restart needed: a `/reload` is enough.

### Fixed

- **Sell junk and item tooltips no longer say "gear you could use" for gear your class can never use**, such as a
  two-handed sword or a wand for a druid. Weapon and armor types follow each class's skills, including WoW Forever's
  druid polearms and rogue one-handed axes. What Sell junk sells does not change.

## 0.34.5 — 2026-11-12

No game restart needed: a `/reload` is enough.

### Changed

- **Smoother right after login:** the background work after login reads auction prices with much less memory churn
  and in smaller pieces, the guild lists warm up in smaller pieces, and the windows TALOD prepares in the background
  after login are built in smaller pieces.
- **Update check:** while a version note is being checked, it keeps its turn each frame instead of waiting behind
  other background work.
- **A copy that already knows about a new version now tells every player who asks**, instead of going quiet after the
  first answer, so players on quiet realms hear about updates sooner.
- **When update messages could not be checked, `/talod version` asks again later** instead of staying unknown for
  the rest of the session; it shows green again only after its own question was answered cleanly.
- **Update check is more careful after a missed message.**
- **Loot page:** after many new loot lines, re-reading your group history takes a smaller share of each frame.
- **Sell junk lists:** adding an item by name, and a new sale arriving while the Sold list is sorted, take less time
  on long lists.

### Fixed

- **Sell junk and Auction House values on WoW Forever now account for the 1 silver minimum deposit, so low-value
  items that would lose money at the Auction House count as junk.**
- **An update note written slightly differently is recognized as the same note.**
- **Recruit /who:** with the Who window already open, a /who you type while Recruit's search waits no longer gets its
  results read as recruits; Recruit asks you to search again.

## 0.34.4 — 2026-11-11

No game restart needed: a `/reload` is enough.

### Changed

- **Smoother right after login:** the work TALOD does in the background after you log in keeps a wider margin under
  the frame budget on large saved data.
- **Background work keeps going while an update note is checked:** pages, lists and other background work no longer
  wait behind the check.
- **Sell junk sells gray items only by default.** Gray and white is still a choice in Settings › Auction House ›
  Sell junk. If it was set to gray and white, it switches to gray once, with one chat line saying so; choose gray and
  white there to get it back.

### Fixed

- **Loot item detail opens smoothly with a long group history.** "Seen in your groups" fills in a moment after the
  item opens (it shows ? meanwhile) instead of holding up the frame, and it no longer stutters when someone in your
  group talks or loots. If your group history cannot be read, the line says ? instead of an old count.
- **The update check stays honest under spam:** update messages it had to skip, even from a player whose earlier
  message was fake, keep the status from showing green.
- **Hidden messages no longer keep the update status unknown all session:** once your copy's next question has had
  its answer time, the status shows normally again.
- **Sell junk keeps an item when the game gives no clear answer on whether it is a quest item**, even one on Always
  sell.
- **Sell junk lists, adding items (a correction to the 0.34.3 notes):** Shift-clicking an item puts it in the add
  box; press Enter or click Add to add it. Shift-clicking alone does not add it.
- **Recruit (Classic Era):** a "no thanks" from a player on your own realm who shares a name with your recruit from
  another realm no longer marks that recruit declined.
- **Recruit /who:** a /who you type just before or after Recruit's own search keeps its window open and adds nothing
  to your recruit list. Recruit asks you to search again.
- **Recruit /who:** an answer with some levels hidden by the game is still read: only those rows are skipped.
- **Recruit:** the "old opening whispers" cleanup no longer stops with an error when recruits change while it runs.

## 0.34.3 — 2026-11-11

No game restart needed: a `/reload` is enough.

### Added

- **Sell junk has its own tab on the Auction House page.** Auction House › Sell junk has three views:
  - **Sold:** every item Sell junk sold this session, with its icon, how many and the coins each brought. Hover an
    item for its tooltip. The vendor's Buyback tab holds the last 12 until you log out.
  - **Always sell:** items Sell junk may sell even when it would otherwise keep them.
  - **Never sell:** items Sell junk never sells.
- **Ways in:** the chat line's [what sold] now opens the Sold list, and Settings › Auction House › Sell junk has a
  button for each view.
- **Building your lists:** Shift-click an item into the box, drag one from your bags onto the list, or type its name
  or ID. Right-click an item on Sold or on Sell for Always sell, Never sell or Clear. One click takes an item off a
  list, and Undo puts it back. Each item shows the date it was added.
- **Commands:** `/talod ah junk lists` and `/talod ah junk always|never add|remove <item>` (a link, an ID or the whole
  name). `/talod ah junk` still prints what sold.

### Changed

- **Always sell says what it does:** "Sold whatever its kind or quality. Applies to every copy. Never from quiver,
  ammo, soul or profession bags."
- **Kept as tools:** Sell junk keeps Thieves' Tools, the shaman's totems and Soul Shards.
- **Sell junk no longer hitches when a vendor opens.** It sorts your bags over the next few frames and starts
  selling once everything is sorted, even with a big profession plan and many items.
- **The junk line in item tooltips no longer stutters after you loot.** Right after your profession plan changes it
  may show "Junk ?" for a moment, then fills in.
- **Smoother after login:** the work TALOD does in the background after login and while you play stays within a few
  milliseconds a frame. Open windows update a moment after their data is ready, one at a time.
- **Pages open faster:** Gold › Transactions and Trades open at once and show "Loading…" while the log is read;
  Settings opens faster, and each cleanup rule says "Counting…" until its preview is ready; Auction House › Prices and
  the Gear page's lists are built in the background, so their first open, sorting and search no longer stall.
- **The update check asks on each realm you play**, instead of skipping a realm because another character of yours
  asked elsewhere within the hour.

### Fixed

- **Items you just put on:** Sell junk no longer sells a gray copy of an item you put on while the vendor is open.
- **Sell junk's item menu:** hovering an entry no longer raises an error.
- **Sell junk keeps more things you use:** Light Feathers, leatherworking scales, Darkmoon Faire turn-ins, anything
  a recipe uses and items a quest asks for, even when filed as plain junk.
- **Gray lockboxes and junkboxes are kept**, like white ones.
- **Readable pages and items whose tooltip is not fully loaded are kept.**
- **Items in a bag the game does not identify are never sold**, and neither is an item whose quest status the game
  hides or does not say, even if it is on Always sell.
- **Sell junk lists, adding items:** add an item by dragging it from your bags onto the box or the list,
  Shift-clicking it, or typing its name or ID. A dragged item must come from your bags: one you are wearing, or one
  from somewhere the game does not say (bank, mail), is refused with the reason. Clicking a row while holding an
  item does nothing, and the item stays on your cursor.
- **Sell junk lists, Undo:** adding an item can be undone too, and Undo no longer moves an item that has since
  moved to the other list.
- **Pages no longer stay on "Loading…" or "Counting…"** when your data changes while they are being built
  (Gold › Transactions and Trades, the gear ledger, Settings' cleanup counts).
- **Daily automatic cleanup** no longer stalls the game: each rule counts and removes old entries in small steps.
- **Page list:** the status tags no longer cause a short hitch every 3 seconds while a page is open.
- **Searching big lists** (Transactions, the gear ledger and others) no longer stalls on the first letter. The results
  show a moment later.
- **Auction House › Prices** keeps its last sorted order on screen while a new sort is worked out.
- **Gear › Progress** no longer stays on "Reading your snapshots…" when your gear changes while it reads.
- **WoW Forever, two characters with the same first name:** while the game has not given a new character's surname,
  its gold, gear and skills are no longer recorded on an older character of that name when its class or race differs,
  and the alts list is written only once the surname is known.
- **No more hitch when an update note arrives:** the check that a note is real is spread over several frames, and
  waits until you leave combat.
- **A burst of update messages no longer stutters the game:** they are read a few per frame.
- **`/talod version` shows "no newer version" in green only once your copy has really asked on your realm** and
  waited for answers. Playing another realm or faction no longer counts.
- **The update check no longer joins its channel or asks during combat:** it waits for the fight to end.
- **The update check holds up better against spam:** real update notes are read and checked even when many players
  flood the channel.
- **The update check keeps its pacing across /reload**, so reloading does not make it send more.
- **The update check no longer repeats its hourly question:** with some timings it could ask again every few
  minutes. It now asks once an hour, and a /reload does not make it ask again within that hour.
- **A firm limit on how often the update check asks**, on each realm and for all your characters together, kept
  across /reload.
- **`/talod version` says only what it knows.** It no longer shows green while an update note is still being
  checked, or when one could not be checked or was lost (too many at once, or hidden by the game): it stays
  unknown until a real note is confirmed.
- **Clearer wording:** green now reads "No newer version heard from anyone online", and the Settings line says
  whether a newer version exists: yes, none heard, or unknown.
- **Changing your computer's clock, or restarting the computer or the game, no longer makes the update check ask
  more often or show green too early.**
- **Recruit, whisper delivery:** when two players with the same first name (or, on Classic Era, the same name on two
  realms) get the same message, the game's confirmation for one no longer marks the other "sent". When it cannot be
  told whose it is, both read "not confirmed".
- **Recruit (Classic Era):** a "no thanks" from a player of another realm with the same name no longer marks your
  recruit declined.
- **Recruit (Classic Era):** a "no thanks" line that gives only a name still finds the player you invited.
- **Recruit:** undoing "Said no" puts the player back exactly where they were, including an invite waiting for its
  click.
- **Recruit:** "im good" in answer to a question that is not about joining (for example "How are you?") is a reply,
  not a no.
- **Recruit:** it closes the Social window only for a /who answer that fits its own search, so most searches you
  type yourself keep their window open and stay out of your recruit list.
- **Recruit:** when a whisper arrives whose sender the game hides, the /ginvite step says the reply could not be read
  instead of "No reply yet".
- **Recruit, Invited tab:** a reply arriving while the tab is open no longer causes a short stutter on a long list.

## 0.34.2 — 2026-11-11

No game restart needed: a `/reload` is enough.

### Added

- **Sell junk quality setting:** Settings › Auction House › Sell junk › "Qualities it may sell": Gray and white (the
  default) or Gray only.

### Fixed

- **Sell junk sells gray and white items only** (or gray only, in Settings), and never consumables, ammo, reagents,
  trade goods, keys, fishing gear or usable gear. A white item is sold only when it is plain vendor trash: never a
  recipe, pet, toy, tool, lockbox or anything with a "Use:" effect. It also never sells anything in a quiver, ammo
  pouch, soul bag or other special bag, a copy of an item you are wearing, or an item whose quality the game has not
  said. An item you mark "Always sell at a vendor"
  yourself is still sold.
- **Sell junk's chat line** links to a list of every item it sold this session ([what sold]) and reminds you that the
  vendor's Buyback tab holds the last 12 until you log out.

## 0.34.1 — 2026-11-11

No game restart needed: a `/reload` is enough.

### Added

- **Whisper delivery on the Recruit page:** Invited rows and the conversation now show "sent" with a tick once the
  game shows your whisper as sent, or "not confirmed" when it never did; the row's tooltip gives the time. Whispers
  sent before this version show neither.

### Changed

- **The update check recovers on its own:** when it cannot reach other players' copies, or loses touch during play,
  it tries again later in the session instead of waiting for the next login. `/talod version status` says why and
  when it tries next.
- **Update news is faster on quiet realms:** when a player with a newer TALOD logs in, copies that are behind hear
  about it within about a minute instead of up to an hour.
- **Gear page opens faster:** about twice as fast and with half the memory on a large history.

### Fixed

- **Two characters with the same first name (WoW Forever):** while the game had not yet given the second character's
  surname, its gold, gear, skills and login balance could be recorded on the first character's records. Nothing is
  recorded for it now until the surname shows, and a chat line says so if that takes over a minute. A character
  TALOD has seen before, or your only character with that name, keeps recording as usual.
- **`/talod version` no longer shows "no newer version" in green before the check has run** (in the first seconds
  after login, with the check off, or when it could not connect): it says the check has not run yet and why.
- **The update window's button now reads "Remind me later":** the window opens again at the next login or /reload
  until you update.
- **The update check holds up better against spam** on its channel: one fast sender can no longer crowd out real
  update notes.
- **Sell junk's chat total** counts damaged items the vendor paid less for also when two sales are paid together,
  and never counts money that could be from something else sold at the same time.
- **Enemies journal:** a player first seen with name and identity hidden is written with their name once it shows,
  so the zone banner names them.
- **Enemies journal:** a player noted twice (once unnamed, once by name) keeps both notes and both journal rows.
- **Fishing:** an enemy whose side and name show up late is logged with their name.
- **Auction House:** the listing-length check never reads an older auction of the same item as the one you just
  posted.
- **Auction House:** old price histories saved out of time order are put in order, so the price-history cleanup
  counts and trims them on time.
- **Auction House:** after a full scan, gear not yet known to the game is no longer labelled a commodity.
- **Flag warning:** two guards with the same name each warn you.
- **Key bindings:** the Open and Loot key names show after a /reload that comes before the restart.
- **Loot:** the Drops you saw size cap keeps exactly the newest creatures, also when many were recorded in the same
  second.

## 0.34.0 — 2026-11-11

Needs a game restart (new files). After a `/reload` without a restart the rest of TALOD works as before, but the Loot
page, its settings, its tooltip lines and its two key bindings are missing until you restart the game.

### Added

- **New page: Loot** (Character › Loot, or `/talod loot`): For you, Journal, Open world and Wishlist, with a search
  box in its title bar.
- **For you:** your character at a glance (level, class and spec, zone, experience and rested), the dungeon that fits
  your level best, the next pieces of gear for your level and more dungeons for your level as picture cards.
  **All upgrades** lists gear for your level with source and slot filters and a **Usable by me** switch.
- **Gains show `?` for now.** How much an item would improve your character comes with the simulator in the next
  version: until then nothing claims an upgrade it has not checked.
- **Journal:** every dungeon and raid as a card with the game's own art. Open one for its bosses in order, each with
  its portrait, level and drops under it, then the trash, drops shared across the dungeon, and the quests that reward
  gear (with their status from your quest log). Scarlet Monastery, Dire Maul, Blackrock Spire and Stratholme are
  split into their wings. **Mark entrance** sets one map marker. It opens on the dungeon you are in (setting).
  **Usable by me** and **Both factions** switches; drops only one faction gets are tagged Alliance or Horde.
- **Open world:** zones for your level with their rares, each rare as a card with its drops; **Show on map** marks one
  camp per click and the next camp on the next click. Mobs worth killing and gear quests per zone.
- **Wishlist:** star any drop or use the item menu to add it (with a note, kept per character). The Wishlist tab
  shows where to go for the items you want, grouped by dungeon and boss, zone, quests, crafting, vendors and random
  world drops. **Clear** asks first. Sell junk never sells a wishlist item.
- **Search:** items, bosses, rares, quests, dungeons and zones by part of a name, with instant results and a full
  results view with filters. Go to offers "Search loot for …" when no page matches.
- **Item details:** where an item comes from (drops with their Classic chance and how often you saw it drop, quests,
  crafting, vendors, random world drops), the wishlist star, **Try on** (a preview in the pane, not in combat) and
  **Search AH** (one search per click while the Auction House is open). It also shows how often your groups saw it,
  its usual Auction House price and whether you can make it.
- **Item menu:** Link in chat (puts the link in your open chat line, sends nothing), Try on, Add to / Remove from
  wishlist, Where from? The Groups, Gear, Auction House and Professions pages offer **Where from?** on their items too.
- **Drops you saw:** when you open a corpse, TALOD counts the creature and its uncommon-or-better items, for your
  account only and never shared. Lists and tooltips show "you saw it 2 of 14 looted" beside the Classic drop chance.
  Pick Pocket and skinning are not counted. Drop chances nobody published show `?` and stay in every list.
- **Wishlist alert:** when a wishlist item is in your loot window or comes up for a roll, one line names it in the
  middle of the screen in its own colour and sound, plus a chat line; your alert settings apply and any enemy alert
  replaces it. Nothing is looted or rolled for you.
- **Item tooltips:** where an item drops (boss, trash, rare or mob, with the Classic chance or `?`), quests that reward
  it (with your status), crafting, vendors, random world drops and a wishlist mark. Each part has its own switch, with
  a live preview.
- **Map markers:** "Show on map" and "Mark entrance" place one map marker per click (never in combat); TALOD only
  ever clears its own marker. Where the game has no map markers (Classic Era), the place goes to chat as coordinates.
- **Settings › Loot:** item tooltip lines, the wishlist alert, recording drops you saw, opening the Journal on the
  dungeon you are in, and which tabs show on the page's bar. An optional cleanup rule for drops you saw in
  Settings › Data (off by default).
- **Custom accent colour:** Settings › General › Colors › Accent color: a preset or any colour from the game's colour
  picker. Colours too close to the danger or unknown colours are refused, and the safety colours (and the colorblind
  set) never change. Open windows change after a `/reload`.
- **First-visit hints:** a short note at the top of each Loot tab, with a switch in Settings › General to hide them
  or bring them back.
- **Key bindings:** "Open TALOD (where you left it)" and "Loot page", in the game's Key Bindings under AddOns.
- **Commands:** `/talod loot` (also `/talod drops`) with `foryou`, `journal`, `world`, `wishlist`, a dungeon's short
  or full name (`/talod loot dm`, `/talod loot dire maul`), `find <text>`, `item <link or name>`,
  `wish add|remove <item>` and `settings`.
- **Home:** a Loot line with your wishlist, wishlist drops seen and the best place for your level.
- **`/talod probe`** reports what your game answers for the Loot page.

### Changed

- **Auction House › Prices:** right-clicking a row opens the item menu (with Where from?) instead of starting a
  search; a left click still searches.

## 0.33.1 — 2026-11-11

No game restart needed: a `/reload` is enough.

### Added

- **The /ginvite step shows the conversation.** On WoW Forever, when you copy the /ginvite command (the /ginvite button
  on an Invited row, Copy /ginvite in the conversation, or `/talod guild invite <name>` for a player you already
  whispered), the copy box also lists your last whispers with that player, with times, and Recruit › Invited opens with
  them selected, so you can check they said yes before you paste. If they have not answered, it says "No reply from
  <name> yet". A reply that sounds like a yes is marked "sounds like a yes: a guess"; you still decide. In combat only
  the copy box shows.
- **Clear no's are marked declined.** When a player's first whisper back to your message is clearly a no and nothing
  more ("no thanks", "nah im good", "not interested", "I already have a guild"), they are marked "declined (auto)" and
  raise no notice. Anything that could be a yes or a question is never taken for a no, nor is a no that goes on ("I
  have a guild but..."). A bare "no" counts when your message asks whether they want to join ("Want an invite?");
  after any other question ("Are you in a guild?") it is left to you, and so are an answer to something you typed
  after your message and a player who sounded like a yes before or was already invited. If they write again with
  anything but a no, the mark comes off and the notice counts it. "Not a no" on their row (or in the conversation) puts
  them back as they were. Nothing is sent. Turn it off in Settings › Guild › "Mark clear no's as declined".
- **What the reply notice counts.** Settings › Guild › "The notice counts": Every reply but auto-replies and no's
  (default), Every reply but auto-replies, or Only invite requests. A reply the game hides counts in every setting.
- **New Invited filters:** Wants invite, Questions and Auto-replies.
- **Show loot prices:** under the loot line (new default) or on the same line, in Settings › Auction House › Loot in
  chat.

### Changed

- **The recruit-reply notice leaves out only auto-replies, no's and not-nows.** Every other reply counts, so a real
  yes is never missed. It names what came in ("2 want an invite · 1 question · 1 other reply") and a click opens the
  newest one. Auto-replies are only replies that are clearly canned: a `<tag>` or `[tag]` header, the game's own away or
  busy message, or the same long text from several players. A not-now reply ("maybe later", "too busy", "not on this
  character") raises no notice and marks nothing: you can ask them again. These are guesses from the words; every line
  stays in the conversation, marked "auto-reply", "sounds like a no" or "soft no".
- **The notice stays put while you recruit.** The recruit key and Hands Free only update its words. Opening Recruit ›
  Invited hides it; while it is open, a new reply from another player brings it back (the conversation you have open
  never does), and when you leave it comes back if another player's reply is still unread.
- **Reading a reply clears it**, wherever you read it: the conversation, the row's tooltip (which now shows their
  unread replies, and clears them only when it shows all of them), the /ginvite step, or by answering.
- **`/talod guild invite <name>`** for a player you already whispered opens the /ginvite step only once your message
  has gone out; before that it tells you so and sends nothing.
- **Loot prices go under the loot line.** The vendor and Auction House prices now show on their own line right under
  the item, in the same chat message, so nothing can land between the item and its prices.

### Fixed

- **Recruit's own /who keeps the Social window shut.** When Recruit's search (the /who button, `/talod guild who`, the
  recruit key, Hands Free) opens the Social window on its Who tab, it is closed again. A window you open yourself (a
  key, a click, a /who you type), a window you already had open, another tab, and the group finder are never closed.
  In combat nothing is closed.
- **Sell junk never runs while a spell is waiting for a target.** With Disenchant, an enchant, a sharpening stone or a
  poison waiting for you to pick an item, nothing is sold (and a sale in progress stops), so no bag item gets the spell.
- **Sell junk keeps a stack you added to at the vendor.** If items you buy there stack onto a junk stack, that whole
  stack stays, also after you split it; a stack whose count the game does not say stays too. The chat line counts them
  as kept.
- **Sell junk's chat line counts a damaged item** the vendor paid less for, at what it paid.
- **Sell junk's deposit estimate** leaves out your past auctions whose length is unknown, and reads a length saved as
  "3" on WoW Forever as 48 hours (it was taken as 3 hours).
- **Classic Era: prices seen at a neutral auction house** (Booty Bay, Gadgetzan, Everlook) are kept apart from your
  faction's, so your faction's prices and Sell junk never use them.
- **Auction House › Prices sorted by a column no longer stutters.** A refresh some minutes after the list was built
  formatted every item again in one go; now only the rows on screen are updated.
- **Audit: no green "No flags" from a member's own shared figures.** Until you have two inspects of your own, the
  sudden-gold check counts as not checked; a jump inside their shared figures is listed as their word.
- **An "@" in a mail subject or a gear snapshot name** is no longer changed when saved data is tidied.
- **Kept copies of older gold and gear history** (set aside after several trips to an older version) are merged back
  when they can be, and deleting set-aside entries (Settings › Data, or `/talod data clear`) no longer deletes them.

## 0.33.0 — 2026-11-11

No game restart needed: a `/reload` is enough.

### Added

- **Sell junk** (Settings › Auction House › Sell junk, off until you turn it on). Opening a vendor sells what the vendor
  pays more for than the Auction House would after the cut and the listing deposit the game charges (shared by the
  stack), cheapest first, then one chat line: "N junk items sold for <coins>", from the money you actually received.
  Grey items are weighed the same way (a grey that sells well on the Auction House is kept); greys never seen there
  count as junk unless you turn that off.
- **Only with fresh prices.** It sells only when a full Auction House scan of your realm and faction finished within
  the last 12 hours (slider 1–72 h; on Classic Era a scan at a neutral auction house does not count); otherwise it
  says once a session that it is waiting for a scan. An item whose last Auction House price is older than that scan
  is kept (its tooltip says "Junk: ?", price too old).
- **Never sold:** quest items, equipment set items, materials of your profession plan or tracked craft, wishlist
  items, items bound to you (except greys, even when marked "Always sell"), on Classic Era gear that may be bound to
  you (the game does not say), items with a random enchantment ("of the Monkey"), items a vendor would still refund,
  Rare or better unless you allow it, and anything else of unknown value unless you marked it "Always sell". It sells
  only what was in your bags when the vendor opened: something you buy there stays, and an item you buy back is kept
  until you reload. Never in combat; hold Shift while opening a vendor to skip it. It stops when the vendor window
  closes, when you hold an item on the cursor or open a trade, mail or bank window. If the game does not let it sell
  at a vendor, it says so once and stops trying until you reload. The chat line counts only items that left your
  bags.
- **Junk or keep on item tooltips:** "Junk: vendor … vs AH … net", "Keep: AH … net vs vendor …" or "Junk: ?", with the
  scan's age when the prices are old (can be turned off).
- **Never sell / Always sell** for one item: right-click it in Auction House › Sell.
- **What sold this session**: in the Sell junk settings and with `/talod ah junk` (a vendor's buyback keeps the last 12).
- **Auction length for the deposit:** choose the auction length the deposit is counted for (your client's lengths,
  shortest by default).

### Changed

- **Auction deposits follow the game's new minimum.** Deposits are taken from the game when it says, else from your
  own posts (for Sell junk leaving out posts that paid the lowest deposit, which may be the game's minimum), and are never assumed
  higher than the game's minimum deposit. Cheap items the Auction House pays a little more for are no longer counted
  as worth less there.
- **Less memory for your gold log and gear ledger.** Older entries of the Gold page's log and of the Gear page's
  snapshots, ledger and item sources are stored compactly a few seconds after login (spread over many moments, never
  in combat). Every page shows exactly what it showed before.
- **Going back to an older version hides your gold and gear history until you update again; nothing is lost.**
- **Fishing lure buttons** step aside while a vendor window is open (using a lure there would sell it).
- **Classic Era:** Settings › Audit says that statistics work only on WoW Forever, instead of showing settings that do
  nothing there.
- **Saved data:** when more old copies of one record are kept than the limit, the oldest now moves to the set-aside
  entries (listed in `/talod data`, and never removed by the set-aside cleanup rule) instead of being deleted, and
  copies kept after a failed update are never pushed out by trips to an older version.

### Fixed

- **WoW Forever characters with the same first name:** when the game shows a character's full name only a little
  after login, a second character with the same first name no longer uses the first one's saved record, and its name
  is never written onto the other character's record. Each keeps its own pages.
- **Auction House on WoW Forever:** another player who has the same first name as one of your characters no longer
  counts as you, so their auctions count as other sellers.
- **Auction House on WoW Forever:** gear from a full scan no longer shows the note meant for stackable goods.
- **Auction House › Prices:** the "seen" age of a row is up to date when the list is shown.
- **Price history:** looks recorded after your computer's clock went back stay in time order and are cleaned up on time.
- **Gold:** an older, longer auction of the same item no longer changes the auction length shown for your new post.
- **Archived prices** keep whether a price came from a quick browse, so it never counts as an exact price later.
- **Enemies whose name shows later:** one journal entry and one count for the sighting (also when the game hid their
  name at first), a note you wrote is found under their name, and the fishing pole warning comes once for them.
- **"May flag you" warning:** a target the game hides details of (whether you can attack it, its faction, whether a
  player controls it) now warns with `?`, and a second player whose name is hidden is warned about too.
- **Fishing:** an encounter becomes an enemy one when the game shows it later in the same fishing session.
- **Audit:** sudden-gold checks compare only looks you took yourself, and figures members share never push your own
  looks out of the list.
- **`/talod data`:** when the set-aside list is full, a new single entry no longer pushes out a whole record that was
  set aside earlier.

## 0.32.0 — 2026-11-10

### Added

- **Prices after your loot in chat.** "You receive loot: [Heavy Leather]x3." now ends with what it is worth:
  `Vendor` and `AH` (your usual Auction House price on this realm), for the whole stack, with the game's gold,
  silver and copper coins. Also for items you receive (quest rewards, mail) and items you create. `AH ?` means no
  price seen yet; bound and grey items show the vendor price only. Settings › Auction House › Loot in chat: turn it
  off, pick Vendor and AH / Vendor only / AH only, or show it for your group members' loot too.
- **Coin icons in tooltips.** Prices under item tooltips, in the Auction House and Gold pages' tooltips, on the price
  graph, the gold graph and in button tooltips now use the game's gold, silver and copper coins instead of "1g 20s".
  The windows' lists keep the short form.

### Changed

- **Auction House › Prices on WoW Forever:** for a commodity, a note says that only this character's own auctions are
  known as yours there; your other characters' auctions count as other sellers.
- **Settings reset** (`/talod reset`) now also keeps your tracked craft (with its mailbox and Auction House counts),
  the weapon the fishing swap button equips and your guild sharing answers, along with every log and list it already
  kept. The confirmation says so.
- **WoW Forever characters:** a new character gets its own saved record under its full name, so two characters with
  the same first name on one realm no longer share gear, gold, skills and auction records. Characters you already play
  keep everything exactly where it is. If two of your characters already shared one record, it is kept as it was
  (nothing merged or deleted), each character keeps its own from now on, and `/talod data` says which record it is.
  A character is placed only once the game shows its full name, so a login never mixes two of them up.
- **Saved data and versions:** after going back to an older version and forward again, what the older version
  recorded meanwhile is kept whole (listed in `/talod data`). Saved data that cannot be updated to a new version is
  kept whole too instead of being cleared, and one damaged guild entry no longer stops the rest of your guild data
  from updating. These kept copies no longer pile up: once a few are kept for one record, the oldest goes (noted in
  `/talod data`).
- **Guild sharing on WoW Forever:** your shared information now goes to the officer who asked under the name Forever
  finds ("First Surname"), as whispers already do.
- **Promotions:** a double-click on a "Ready for promotion" row promotes only one rank. Until the guild roster shows
  the new rank, more clicks on that member (and the right-click rank menu) do nothing and say why; the row reads
  "rank changed, waiting for the roster".
- **Audit:** figures a member shared from a different game version are marked "could not be checked" and never raise
  a flag; shared figures taken at about the same moment as an inspect give way to the inspect.
- **Classic Era:** the Inspect window no longer shows an Audit button (the game has no statistics there).
- **`/talod probe` cast counts** start at your first probe of the session (run it once, then again after a fight).

### Fixed

- **Sharing with officers stops at once when you say No.** Anything of that category still waiting to be sent is no
  longer sent.
- **Shared text shows as plain text.** Names and details members share appear in officers' lists and tooltips exactly
  as text, also what was received before this version.
- **Shared statistics are checked more carefully.** Figures a member shares that cannot be checked are marked as such
  and no longer drive the Audit flags; they stay visible as the member's word.
- **Long answers to several officers arrive complete.**
- **Update notices are more reliable**, and guild sharing handles junk messages better.
- **Enemies first seen in combat are announced:** an enemy listed as `?` while the game hid their side now raises the
  enemy alert (KoS included) and gets a journal entry as soon as the game shows they are an enemy. While fishing, that
  encounter becomes an enemy one and the fishing alert sound plays.
- **"May flag you" warning:** targeting a player the game hides details of (their side, whether you can attack them,
  or whether they are a player at all) now warns that attacking may flag you for PvP, and helping a player whose side
  or flag is hidden may too, instead of saying nothing.
- **Players no longer drop out of view when their name is hidden or shown:** an enemy whose name the game hides or
  reveals while their nameplate is up stays one row, in view, with KoS and alerts by name once it is readable. They
  are announced once: one alert and one journal entry, not a second one under their name.
- **Distances stay current in big fights:** with many enemy nameplates every enemy still gets a fresh distance; one
  not checked recently shows `? yd` instead of an old number.
- **A brief hidden read no longer hides an enemy** whose nameplate is up.
- **Hidden PvP flag shows `PvP: ?`**, never the last "not flagged".
- **Groups:** a member the game shows as "Unknown" for a moment (loading, battleground start) no longer appears to leave
  and come back in the group's timeline.
- **Enemies nearby click-to-target:** a row's target button no longer targets someone else for a moment after that
  enemy's nameplate disappears.
- **Unknown distance sorts as close** in the Enemies nearby list, never below an enemy known to be far.
- **Zone banner:** the latest enemy seen in a zone shows `?` when their name was hidden, instead of "nil".
- **Auction House prices:** an item's units and auction count from a full read are kept when you browse a search
  before or after it.
- **`/talod ah <item>`** on an item whose last look showed only bid-only auctions now says so instead of causing an
  error.
- **Craft tracker:** a buyout is no longer counted twice when the "You won an auction" message comes after the money
  leaves.
- **Your other characters' auctions** on the same realm now count as yours where the Auction House names the seller,
  so the desk no longer says you were undercut by your own alt or suggests undercutting it.
- **Price graph:** in Days view, an old day with one absurd listing no longer squashes every other price to the bottom.
- **Prices detail and the Sell tooltip** say "Sell to a vendor" when a vendor pays more than posting 1c under the
  cheapest auction would bring.
- **Gold:** turning "Track my money and trades" off and on again no longer books everything in between as one Vendor
  transaction, and a window still open when you turn it back on keeps its transactions.
- **Gold:** turning tracking on after logging in records right away instead of waiting for the next loading screen.
- **Gold:** repairing and selling at a vendor at the same moment shows the repair under Repairs and the sale under
  Vendor.
- **Gold:** auction deposits charged in a separate batch during a multi-listing post all reach that post's listings.
- **Gold:** auction purchases are labelled correctly: a bid on an auction without buyout is a bid, and WoW Forever
  buyouts show the item's name.
- **Gold:** auctions posted on WoW Forever show their duration as 12, 24 or 48 hours, checked against Auction House ›
  My auctions; an unknown duration shows `?` and is never counted as ended early.
- **Gold:** the Transactions and Trades lists build faster with many characters and long logs, and the Transactions
  title says when a character's log only holds its newest entries (the Overview keeps the full totals).
- **Guild sharing:** an error while saving at logout no longer marks your shared data as "edited outside the game"
  for officers.
- **`/talod data`:** a login with many unreadable entries no longer pushes the record of a cleared store out of the
  set-aside list; an old entry that cannot be moved to the archive is kept instead of being lost.
- **Fishing:** the Stranglethorn Fishing Extravaganza chat reminder comes once per event, also when your own
  midnight falls between "starts in" and "is on".
- **Settings no longer stalls** on its first open, on later refreshes or during the daily automatic cleanup.
- **Auction House › Prices stays smooth** while you browse.
- **Smoother first seconds after login**, with far less garbage.
- **The Auction House page does less work on gold changes:** a vendor sale, loot or a quest reward no longer
  recalculates every Auction desk plan; only your posts and auction letters do.
- **Lighter guild roster reads** in big guilds, and **lighter in battlegrounds and raids**.

## 0.31.0 — 2026-11-10

### Added

- **Needs a game restart** (new texture files). Until then a /reload works and the new look draws without its icons
  and hatching.
- **A new look.** Flat, square windows in the game's own fonts, clearer buttons, tabs and lists. Buttons that send
  something (a whisper, an invite, a search, a scan, a craft, a request) carry an arrow and an orange edge; buttons that
  only change what you see never do. **Classic look** (Settings › General › Colors) brings back the previous look.
  **Text size** (11 / 12 / 13) and **Compact rows** are new settings in the same group.
- **Pages in sections.** The page list groups the pages under World (Enemies, Fishing, Groups), Character (Gear,
  Professions), Trade (Gold, Auction House) and Guild (Recruit, Members, Audit), with Settings and About at the bottom.
  `/talod` and a minimap click reopen the page you were on.
- **Home** replaces the Main menu: one line per page with what needs you now (enemies nearby and your PvP flag, your
  fishing session, your group, gold today, your auctions, the tracked craft, recruit replies); a click opens the right
  tab. **On screen** has one switch for every piece that can sit on your screen. A one-time note lists what moved.
- **Go to:** type a few letters in the page list to find any page, tab, setting or command, including the old page
  names ("Market", "Replies"). `/talod find <text>` does the same.
- **World › Enemies:** your journal, kill-on-sight and avoid lists and the census on a page of their own (Journal,
  Lists, Census), with a **player card**: level, class, guild, where and how often you met them, your note (Enter
  saves) and the list buttons. Type any name to look them up.
- **Professions › Profit:** every recipe you can make by profit and margin with the product's price graph; filters
  Recipes I know, All I can make, Profitable only, In my bags; Track or double-click to follow a recipe.
- **About:** What's new, **Commands** (every command by page, searchable, with Copy, and the macro lines for the
  fishing, scan and recruit buttons) and Credits. Check for updates sits in its title bar.
- **Commands by page:** `/talod <page> [tab or action]`, for example `/talod enemies panel lock`,
  `/talod recruit who`, `/talod debug errors clear`, `/talod groups history raids`. `/talod help <page>` lists one
  page's commands and `/talod <page> settings` opens its settings. **Every old command still works.**
- **Chat lines link to the place they name** (Settings › Data after a cleanup) where the game supports it.

### Changed

- **Hidden values have their own colour.** Everything the game hides (`? yd`, `PvP: ?`, `? HP`, hidden hostility,
  hidden buffs) shows in violet, white in colorblind mode, never in the yellow that means "careful". A count of
  enemies never reads 0 while the game hides who is hostile.
- **Settings are one page:** thirteen sections in the order of the pages, a list that jumps to each, a status line and
  Open page per section, **search** (by name, help text or saved key) and the filters **Alerts and chat** and
  **Changed** (with a reset arrow per setting). Rarely touched settings sit last in their group. Options that change
  what one page's next click does (recruiting switches, the planner's options, Enhance's filter) now live on that page
  only. **Delete data** (Settings › Data) holds every bulk delete, each asking first. **Advanced** holds the error log,
  timings, whisper pace, version check status and Reset all settings.
- **Auction House:** Market and Auction desk are one page: Today, Buy (Deals, Bids), Sell, My auctions (Auctions,
  By item) and Prices, with Full scan, the scan panel switch and the scan log in its title bar. My auctions shows your
  live listings with their standing and every auction you posted, filtered by status; an item with a full look shows
  its ladder and reset plans under its prices.
- **Gold:** Economy is now Gold (Overview, Transactions, Trades).
- **Gear and Professions:** the Character window is two pages. Gear (Gear, Enhance, Ledger with Changes and New items,
  Progress) and Professions (Plan, Profit, Skills, Log). Plan steps have a **Craft** button: one click starts that
  craft; clicking the row no longer crafts.
- **Guild is two pages: Recruit and Members.** Recruit (Find, Invited, Results) shows to ranks that may invite;
  Members (Roster with Basics / Activity / Shared views, Promotions, Log, Sharing) is for everyone.
  **Invited and Replies are one tab:** pick a player to read the conversation beside the list. **Selecting a row never
  sends anything**; the whisper, invite or `/ginvite` copy is the button on the row. A right-click on a row button does
  what a right-click on the row does (skip, forget). On Find every player row shows its button; a name box and a
  Target button reach one player in one click; click the Hands Free line to see your last presses.
- **Audit is one page:** one character list (Guild, Flagged, Everyone) with sortable columns and the selected
  character's Ledger or History beside it.
- **Fishing:** Sessions is the second view of the Log tab; the title bar holds your skill, Auto loot, Splash, HUD and
  End session. **Groups:** Now shows your group in full; History lists parties and raids together.
- **One title bar on every floating piece** (Enemies nearby panel, fishing HUD, mini recruit window, craft tracker,
  scan panel): the TALOD button (click: its page; right-click: any page), its own switch, lock, settings and hide.
  Hiding the panel or the HUD in combat waits until combat ends.
- **Enemies nearby panel:** kill-on-sight rows have a red edge, hidden hostility a violet one, hidden health a hatched
  bar marked with a question mark, and a player who left view fades and says "out of view". The fishing HUD shows a red band while the pole
  is in your hands with an enemy in view.
- **Quieter alerts:** center text and sound are for danger only; lure ran out, bags almost full and fishing skill at
  its cap are chat lines. A less urgent center line never replaces a more urgent one still on screen.
- **Resetting all settings always asks first**, says that window positions reset too and that your logged data is
  kept, and never runs in combat.

### Fixed

- **A click acts on the row you pressed:** when a list changes under the mouse between press and release (players walking
  in and out of range), the click does nothing and says so, instead of whispering, inviting or crafting for the next row.
- **Floating pieces over the Enemies nearby panel** (mini recruit window, fishing HUD, craft tracker, scan panel) take
  their own clicks where they overlap it, instead of targeting the enemy under them.
- **Max nameplate distance** is not changed in combat (the game blocks it); a chat line says so.
- **Hiding the Enemies nearby panel** also hides its click-to-target areas, which could stay clickable over an empty
  spot.

## 0.30.1 — 2026-11-09

### Fixed

- **Full scan on WoW Forever:** the server sends the answer in parts. The scan now waits until every part has
  arrived and reads them all, instead of failing ("Last: failed") or saving only the first part as the whole Auction
  House.

## 0.30.0 — 2026-11-08

### Changed

- **Economy formulas checked:** usual price (robust middle of recent days, odd looks left out either way), trend,
  smoothed sell rate from your own auctions, expected sale value (sell rate, cut, deposit, vendor fallback),
  posting price per stack under the cheapest other seller, deals, Auction desk plans (value capped at the usual
  price, sell rate, deposits, demand per listing) and crafting costs along the real listings.
- **Unknown is never 0:** unknown supply, prices, deposits, training costs and sell rates show as unknown or
  "at least" everywhere in the economy pages.

### Fixed

- **Auction desk Listings / Overview** no longer break on a tied listing or an item with no vendor price.
- **Supply and prices:** partial searches, re-read pages, browse rows and old price lists no longer count as the
  whole or current market; full scans no longer re-stamp old prices.
- **Bids, Sell-through, Sell tab, price graph** agree with the usual price and the sell rate.
- **Gold ledger:** refunds, returned and partly sold auctions, Open All, transfers between your own characters
  (WoW Forever names too), loot at midnight and the Auctions tab range are booked correctly.
- **Profession planner and craft tracker:** unpriced materials and unknown training no longer look cheap; products
  are valued by what the market can take.
- Price history days are re-keyed to your local calendar once after the update.

## 0.29.2 — 2026-11-08

### Fixed

- **Leveling plan at the rank cap:** at 75/75 (150/150, ...) the plan starts with training the next rank and counts
  its cost, instead of recipes you cannot level on yet.
- **Shopping list:** says "AH" when the plan priced an item at your Auction House look, not "vendor".
- **Known recipes:** recipes you know count as known before the profession window is opened (no learning fee).
- **Crafting profit:** a material nobody has a price for no longer counts as 20s: there is no profit figure, the
  materials show as "at least" with "plus materials nobody has a price for".
- **Full scan (Classic Era):** the game's repeated list updates no longer re-read the whole scan at once (a freeze,
  and a "0 new, 0 changed" result).
- **Full scan, window closed or list changed during the read:** the scan fails and says so, instead of saving part of
  the Auction House as all of it and dropping the bids it did not reach.
- **Searches:** a page holding one item of a broad search no longer gives that item the whole search's count or
  price ladder; an exact search over several pages builds one ladder from all of them.

## 0.29.1 — 2026-11-08

### Changed

- **Profession data updated for WoW Forever's launch (2026-11-08):** recipe names, reagents, skill-up colors, how
  many items a craft makes, sell prices and which profession a recipe belongs to now follow Forever's own game
  data instead of Classic Era's. The healing potion recipes are found again under Forever's recipe numbers.
- **Enhance tab:** enchants and their reagents use Forever's names (for example Enchant Bracer - Inferior Stamina,
  made with Mote of Magic).
- **Mining plan:** smelting recipes no longer start at skill 0.
- **Audit:** statistics checked against the current Forever build.

## 0.29.0 — 2026-11-04

### Changed

- **Recruiting on WoW Forever is whisper first:** the game no longer accepts guild invites from addons, only ones you
  type. A click on a player, **Next whisper**, your recruit key or Hands Free sends your message and marks them
  **asked**. When they answer, the row reads **replied: invite?** at the top of the Invited tab. Click it for the
  `/ginvite` command in a copy box, or type it yourself.
- **Invited means the game said so:** only "You have invited ..." counts as an invite, also for players who were
  never on the list. Recruiters counts real invites, and the guild check shows asked and invited apart.
- **Replies and answers stay in chat on WoW Forever:** whispers from recruits and the game's answers to your typed
  invite are no longer hidden. Only the echo of your opener and its "No player named" lines are.
- **New default message on WoW Forever:** it asks whether they want an invite instead of saying one was sent. A saved
  copy of the old default is replaced; messages you wrote are not, so check yours does not promise an invite.
- **Delayed invite** and the invite queue are gone from the WoW Forever windows.

### Fixed

- **Players wrongly marked as invited** in the last 7 days now read **asked**, and no second message goes out.
- **The Next invite button on the Recruit tab** had no label; it does now.

## 0.28.4 — 2026-11-04

### Fixed

- **Guild invites on WoW Forever now go out:** the game had stopped taking invites from TALOD, while players were
  still marked as invited. A click on a player's row, the Next invite button, Invite again or your recruit key now
  sends the game's own `/ginvite` for that one player.
- **Invited means the game said so:** a player only counts as invited once the game says "You have invited ...". With
  no answer after a few seconds they turn red on the list again and chat tells you. With Delayed invite off, your
  message goes out after that line, so nobody is told an invite came when none did.
- **Invites that never went:** players from the last 7 days who were marked as invited without the game confirming it
  are back as red rows. A click sends the invite only, since they already had your message.
- **Typing `/ginvite` yourself** for a player on the list now counts as their invite.

### Changed

- **Hands Free on WoW Forever** whispers and searches only; invites wait for your click or recruit key.
- **`/talod guild invite <name>`** on WoW Forever puts the player in red on the list, since the game does not take an
  invite from an addon command. Click their row or type `/ginvite`.

## 0.28.3 — 2026-11-04

### Changed

- **Guild check in a copy box:** the guild check now opens in a window you can copy from, and lists every invite the game never confirmed instead of the first ten.

## 0.28.2 — 2026-10-21

### Changed

- **Faster login and logout with a long recruiting history:** the check of what officers receive is now prepared
  in the background after login and built much faster at logout, so neither waits on the whole history.
- **Auction desk and Market after a full scan:** they keep far less per item and rebuild in about a quarter of the
  time, with no stutter while the desk is open. The Listings tab no longer recomputes on every refresh.
- **Guild windows with a big history:** Recruiters, memberships, Replies and the first chat line about a recruit
  after login are much quicker, and the work happens in the background after login instead of on first use.
- **Less work every second:** reading nearby players creates far less garbage, so fewer collector pauses while
  recruiting in a busy city.

## 0.28.1 — 2026-10-20

### Changed

- **Faster logout with a long recruiting history:** what officers receive is checked against the last 35 days of
  invites (they only ever see the last 30), so the check at logout no longer grows with the whole history. The
  first login after the update reports the check as not done yet; it is made at the next logout.

## 0.28.0 — 2026-10-20

### Changed

- **Much less memory for a long recruiting history:** a settled invite (declined, joined, not found, or answered and
  then quiet for three days) is now kept as one compact entry instead of a full record, and the texts that repeat are
  stored once. On a history of 18,000 invites the guild data takes under half the memory it did, and it grows slowly
  from there. The first login after the update takes a moment longer while the history is converted; everything
  reads the same afterwards: Invited, Replies, Recruiters, the re-invite days and what officers receive.
- **Invited tab with thousands of entries:** it lists your recent and waiting invites plus the newest 3,000 older
  ones; a line at the bottom says how many more there are, and the search box finds anyone by name among all of
  them. Clicking an older row still works (invite again, send the message, forget).
- **Smoother windows:** lists only touch the parts of a row that changed, so a window that refreshes every second
  (the Recruit tab, the Market after a scan) costs far less per refresh.
- **Chat during a run of declines:** the game's lines about recruits are matched to their records through a name
  index instead of a walk over every record, so a wall of declines no longer costs more with a longer history.

## 0.27.1 — 2026-10-20

### Fixed

- **A player could get the same guild invite up to three times** with Hands Free on: when the game refused
  something else during the click, or refused the invite after sending it, the invite was counted as not sent and
  went again from your next click or key. Now only a refusal of the invite itself counts, an invite that seems
  refused waits a few seconds for the game's "You have invited ..." line (when it comes, the invite counts as sent),
  and no player is asked for more than two invites in a minute that the game did not confirm.
- **Dropped whispers are matched better on a lagging client:** when the game drops a whisper for sending too
  fast, the one it dropped is looked for among the whispers the game has not shown as sent, over a longer window.
  The pace report lists whispers of the last 5 minutes the game never showed as sent.

## 0.27.0 — 2026-10-10

### Added

- **Joins and "already in a guild" stand out in chat:** the game's "<name> has joined the guild." line shows in
  green and "<name> is already in a guild." in orange, so they are easy to spot among the declines. Two settings on
  the Guild settings page turn each off; a colored line stays in chat even with "Keep recruiting chatter out of
  chat" on.

## 0.26.3 — 2026-10-09

### Changed

- **Credits page tidied:** one centered column under the crest, so on a wide window each copy button sits next to
  what it copies; the cards fit their text.

## 0.26.2 — 2026-10-09

### Changed

- The Main menu, the Credits page and the game's Options > AddOns > TALOD page show the full TALOD crest in their
  header in place of the small shield icon.

## 0.26.1 — 2026-10-09

### Changed

- **Cleaner TALOD header** on the Main menu and the Credits page: the shield icon on a lighter band with the name
  and "That's A Lot Of Data" in sharp text, in place of the banner and crest pictures whose small lettering could
  not be read. The game's Options > AddOns > TALOD page shows the icon beside its title.

## 0.26.0 — 2026-10-09

### Changed

- **TALOD crest and icon:** minimap button, addon list, window title bars, home banner, Credits and Options.
  The minimap button and the addon list (and the addon compartment menu) show the TALOD shield icon, every TALOD
  window has it in its title bar, the Main menu opens under the TALOD banner, the Credits page under the crest, and
  the game's Options > AddOns > TALOD page shows the crest beside its title. TALOD's chat messages start with the
  icon. Needs a game restart (new files).

## 0.25.0 — 2026-10-09

### Added

- **Changelog page.** `/talod changelog` (also `changes` or `news`, or Main menu → Changelog) lists every version,
  newest first, with what changed in it. "Copy text" shows a version's notes as plain text, ready to copy into a post
  or a message. `/talod changelog 0.24.0` opens one version. Needs a game restart (new files).

### Changed

- **The update notice now hears about new versions from every TALOD player on your realm**, not only your guild
  and group. TALOD joins a hidden channel for this (it never shows in your chat windows) and copies pass on a
  signed note when a new version is out, so nobody can fake an update notice. The window now opens as soon as a
  newer version is known and at every login after that until you update (never in combat). `/talod version status`
  shows what the check sees. Turning the setting off leaves the channel. Needs a game restart (new files).

## 0.24.0 — 2026-10-09

### Added

- **Update notice.** TALOD now tells you when a newer version exists. Your copy and the copies of your guild and
  group swap version numbers quietly (addon messages, never chat). When someone runs a newer one, a window opens at
  your next login (out of combat) with step-by-step update instructions for the CurseForge app and for a manual
  download. "Not for this version" keeps it closed until a still newer one appears. `/talod version` opens it any
  time; the setting is under General. Needs a game restart (new file).

## 0.23.5 — 2026-10-08

### Changed

- **Less memory and less work with a lot of saved data.** Measured on a 16 MB save with a large guild and
  3,600 auction items:
  - About 40 MB less memory after the first minute in game. The Auction desk and Market no longer keep every
    item's whole price history and price ladder unpacked in memory; they keep the numbers their lists show and
    read the full detail of the one item you select.
  - About a third less background work in the first minute after login.
  - Settings, Data, Cleanup opens about five times faster.
  - Market's Deals tab opens at once (it is prepared after login, like the Prices tab).
  - The Guild window's Invited tab no longer rebuilds its whole list every 15 seconds while it is open.

## 0.23.4 — 2026-10-08

### Fixed

- **Guild full:** TALOD now remembers how many members your guild had when the game said it was full. While
  the roster is that size, clicking a name on the recruit list sends no whisper and no invite (after a
  reload too), and the player stays on the list. It works again as soon as a member leaves.

## 0.23.3 — 2026-10-08

### Fixed

- **Guild full:** when the game refuses an invite because your guild is full, the player no longer moves to the
  Invited list. They stay on the recruit list with their invite waiting (the row's tooltip says why), and
  TALOD sends no more messages or invites until a member leaves (or 10 minutes pass), so nobody gets an
  "I just sent you an invite" whisper that cannot come true.

## 0.23.2 — 2026-10-08

### Changed

- **Much faster with a lot of saved data.** Measured on a 16 MB save with a large guild (16,000 recruits,
  11,000 guild events) and 3,500 auction items:
  - Login work is about a tenth of what it was: checking the tamper seal on what officers receive now runs over
    the first frames instead of all at once.
  - The Guild window's Recruiters, Invited, Replies and Roster tabs, the Professions plan and the Auction desk's
    Control tab no longer stall on first open: their data is prepared in the background after login, and
    reading the packed guild history is several times faster.
  - An open Auction desk or Market window no longer rebuilds every plan each minute (it produced memory churn
    the whole time it was open).
  - Lists create the parts of a row (icon, bar, columns) only when a row shows them: far fewer frames.

## 0.23.1 — 2026-10-08

### Fixed

- **Guild recruiting: the class filter has a Shaman (and Paladin) button on both factions.** WoW Forever has Alliance
  shamans and Horde paladins; they had no button, so they could not be hidden and showed even with "only this class".

## 0.23.0 — 2026-10-08

### Changed

- **Saved data from other versions is brought up to date or cleared at login.** Settings that were removed are
  dropped, renamed ones are carried over, a setting that changed form goes back to its default, and data an update
  could not convert is set aside and starts fresh instead of breaking a window. Going back to an older version keeps
  what a newer one saved, untouched, until you update again. `/talod data` lists what was changed.

## 0.22.3 — 2026-10-08

### Fixed

- **Less stutter opening the guild window.** Opening it reads the game's guild event log; with a long saved
  history (thousands of invites and joins) each read re-sorted all of it and could take 30 ms or more, several
  times per open. New entries are now slotted into place instead.

### Changed

- **`/talod perf` names more of the cleanup work:** the memory read (it walks every loaded addon) and each
  cleanup rule's count show on their own lines, so a slow moment there can be told apart.

## 0.22.2 — 2026-10-08

### Fixed

- **Guild Recruit tab:** the Next invite, Mini window and Friendly nameplates buttons no longer cover the
  "Players without a guild" help line; they have their own row under the /who toggles. The Next invite button's
  label is readable again when no invite is ready (dimmed like the other toggles).

## 0.22.1 — 2026-10-07

### Changed

- **Hands Free takes one step a second.** World clicks and move keys sooner than 1 second after Hands Free's
  last step do nothing (`/talod guild handsfree why` shows them as "too soon"), so fast clicking or walking
  no longer fires a burst of whispers and invites. Your recruit key, the Next invite button and clicks on the
  list are not slowed.

## 0.22.0 — 2026-10-07

### Added

- **Set your recruit key from TALOD.** Right-click the **Next invite** button (or use "Set recruit key" in Guild
  settings, or `/talod guild key`), then press the key or mouse button you want (side buttons and the wheel
  work; Escape cancels). One press = the next queued invite, else a /who, else a whisper. This works even where
  the game's Key Bindings window does not list TALOD's binding. Out of combat; it replaces your previous recruit
  key, and chat says what else that key did before.

## 0.21.0 — 2026-10-07

### Added

- **Invite queue.** Every invite still owed waits in one queue, oldest first: delayed invites, invites the
  game did not take, and invites it blocked from Hands Free. Each accepted click or key press sends one: a red
  row, the new **Next invite** button (Recruit tab and mini window, with the count), Hands Free, or the new
  key binding.
- **Key binding "Next recruit step"** (Key Bindings > AddOns > TALOD): one press = the next queued invite,
  else a /who, else a whisper to the next player. Always on, Hands Free or not; a key press is something
  the game always takes, so it can invite and search. Also `/talod guild next` for macros.
  **Needs a full game restart** (not just /reload) the first time, so the game finds the binding.
- **Tooltips that say why.** Hover a red row to see why its invite waits (delayed invite, the game did not
  take it, blocked from Hands Free, left from before a reload) and its place in the queue; hover Next invite
  for what is ready, what comes soon and what waits for its message; hover Hands Free for what it is doing,
  what the game does not take from world clicks or keys, and your binding.

### Changed

- **Delayed invite off:** the invite still goes in the same click as the message; when the game does not take
  it, it waits in the queue and is ready as soon as your message is out (it used to leave the player
  uninvited). A double click on the same player counts as one invite.

## 0.20.4 — 2026-10-07

### Fixed

- **The /who button no longer looks stuck with Hands Free on.** The game drops a /who sent from a world
  click without a word, but the button still started its 5-second wait each time. Now a Hands Free /who
  that gets no answer gives the button's wait back after 4 seconds, and after two in a row world clicks
  stop sending the /who (until you reload); the /who button always searches. The game also blocks guild
  invites from world clicks: world clicks are best for the whispers, and invites go from your click on
  the red row.

## 0.20.3 — 2026-10-07

### Fixed

- **Red rows no longer get stuck with Hands Free.** When the game blocked Hands Free's invite to a red row,
  Hands Free kept trying that same player and the row stayed red until something else moved them on. Now
  Hands Free tries a player only once: their red row waits for your click (its tooltip says so, and chat
  says it once), your click sends the invite right away, and Hands Free goes on with the others.

## 0.20.2 — 2026-10-07

### Fixed

- **No red "invite" rows with Delayed invite off.** When an invite did not go (the game held it back as a
  repeat, or blocked a Hands Free invite), the player could come back as a red delayed-invite row, often
  after a reload. With Delayed invite off they now stay a normal row marked not invited; your message
  already went, so the next click sends the invite alone. Players who were mid delayed invite when you
  turned it off also come back as normal rows after a reload.

## 0.20.1 — 2026-10-07

### Fixed

- **Hands Free no longer turns itself off.** One action the game blocked (even one that was not Hands
  Free's) switched it off for good. Now only a refusal during Hands Free's own step counts; it shows in
  `/talod guild handsfree why`, a blocked invite puts the player back as a red row, and only after the game
  blocks the same action from the same input three times in a row does Hands Free leave that one alone
  (e.g. /who from world clicks) until you reload, with one line in chat. Hands Free itself stays on.
- Hands Free's /who no longer waits on the game saying your rank can invite.

## 0.20.0 — 2026-10-07

### Added

- **Hands Free: your move and jump keys count too.** With Hands Free on, a press of a key bound to moving,
  turning, strafing or jumping (WASD and Space, or whatever you bound) is a click as well; the key still
  moves you. One press = one action. Setting: Guild settings, "my move and jump keys count too" (on).

### Changed

- **Hands Free has no pace of its own.** The /who runs on the first click after the /who button's own
  5-second wait (no extra 15 s), and quick clicks go straight to the next players: the message queue
  paces the whispers, as it does for clicks on the list.

## 0.19.2 — 2026-10-07

### Fixed

- **Hands Free now runs the /who.** It only searched when the recruit list was empty, so with players around
  from nameplates your clicks only ever whispered. Now a click runs a /who whenever one is due (every 15 s),
  and whispers in between.

### Added

- `/talod guild handsfree why` lists what Hands Free did with your last clicks, or why it did nothing (on a
  window, on a unit, in combat, nobody to message). The Recruit tab shows the last click's result too.

## 0.19.1 — 2026-10-07

### Fixed

- **Rank changes the game refuses no longer look like they worked.** When the game keeps a rank change to its
  own guild window, the menu (and the Promotions tab) now says so in chat instead of doing nothing, and those
  ranks are greyed out with the reason from then on (until the next game patch, when it tries again).

## 0.19.0 — 2026-10-07

### Added

- **Hands Free recruiting** (Guild window, Recruit tab; the mini recruit window; Guild settings;
  `/talod guild handsfree`). While it is on, a left- or right-click on the open world (not on a window,
  a player or an NPC) counts as your click on the recruit list: it invites the next red row, else
  whispers the next player, else runs a /who (at most one every 30 s). One action per click, nothing
  ever goes on its own, and it pauses in combat. If the game refuses the click, Hands Free turns
  itself off and says so.

## 0.18.3 — 2026-10-07

### Changed

- **Recruit tab, Name alphabets:** Latin is now a button like the other alphabets (the separate "Latin only"
  button is gone). Each of the ten alphabets can be hidden or shown with one click.

## 0.18.2 — 2026-10-07

### Changed

- Main menu: every page has a clearer description of what it is for, and hovering a tile or a page in the
  list on the left shows what each of its tabs holds.

## 0.18.1 — 2026-10-07

### Changed

- Right-click menus now share one look across the addon: a title with a line under it, the current choice
  marked, warnings in red, and greyed-out entries that say why when you hover them.

## 0.18.0 — 2026-10-07

### Added

- **Change a member's rank with a right-click** in the Guild window (Roster, Activity, Recruiters, Members and
  Promotions). A small menu opens just above the pointer with every rank in order, theirs marked; pick one to
  move that member there (one click, one change). A rank that would give them new rights (officer chat,
  invite, promote, remove members, officer notes...) says so in red; where the game does not tell a rank's
  rights, it shows **rights ?** instead of staying quiet. Ranks you cannot give are greyed out, with the
  reason when you hover them. Move the mouse away from the name and the menu and it closes.

## 0.17.1 — 2026-10-07

### Changed

- **Name alphabets moved to the Recruit tab**, in a card under the whisper message (they were in Settings →
  Guild). Click an alphabet to hide or show it; **Latin only** hides them all (again: shows them all). The
  card says how many players it is hiding.

## 0.17.0 — 2026-10-07

### Added

- **Groups window** (`/talod groups`, also in the main menu): a record of every party and raid you are in,
  one per group. Who was there (class, level, guild and rank, role, subgroup, time grouped with you,
  deaths seen, time offline and AFK), where you went and for how long, the group's chat and the loot.
- **Now** tab: your current group, live (health, dead / offline / AFK), to size up players mid-raid.
- **Parties** and **Raids** tabs: search a name to find every group you shared with that player; open one
  for its members, chat, loot and timeline.
- Settings → Groups: turn recording, chat or loot off, and choose the loot quality to keep. Settings →
  Data has a cleanup rule for groups older than a year.
- Two new files: **restart the game** (a /reload is not enough) after updating.

## 0.16.0 — 2026-10-07

### Added

- **Replies: each conversation is tagged Joined, Declined, Invited or Blocked**, with a filter button for each
  above the list. Blocked means they have you on ignore; Declined covers a declined invite and "Said no".
- **Replies: search the messages.** A second search box finds conversations by words said in them (the list's
  own box still searches names); the line found is shown under the name and marked in the open conversation.
- **Opening a conversation updates the player's level** (and class, race, zone): from the guild roster if they
  joined, from a nameplate, target or group member showing them, else with one /who for that name. The level
  now shows next to each name in the list.

## 0.15.0 — 2026-10-07

### Added

- **Recruit by name alphabet.** Settings → Guild → Name alphabets hides players whose names are written in
  Cyrillic, Greek, Chinese characters, Japanese kana, Korean, Thai, Arabic, Hebrew or other scripts.
  "Latin names only" hides them all in one click; names with accents (é, ö, ß, ñ) still count as Latin.
  Everything is shown until you change it.

## 0.14.1 — 2026-10-07

### Fixed

- **Replies no longer stick on "sending...".** The game sends a whisper back with swear words starred out
  ("@#$%"), so a reply with such a word stayed marked as sending for a minute after it was delivered.

### Added

- **Replies shows when a player has you on ignore.** A reply to them is marked "not delivered: they have you on
  ignore" instead of "sending...", and the conversation's status line says "has you on ignore since ..." until
  they whisper you again. A reply to a player who went offline is marked "not delivered: they are offline".

## 0.14.0 — 2026-10-07

### Changed

- **About half the memory for the same data.** Records that are kept but rarely change are now stored in a
  compact form: recruits whose invite is settled (no reply, nothing unread, untouched for 3 days), each item's
  earlier Auction House prices, and the guild event log. Nothing is lost: everything reads back the same, and a
  recruit record opens up again as soon as something about them changes. Measured on a big recruiting account:
  guild data 22 MB to 12 MB, prices 8.6 MB to 4 MB. Your existing data is converted at the first login.

### Added

- **The archive: old data off to the side, not deleted.** TALOD now comes with a second addon,
  **TALOD_Archive**, which the game only reads when it's opened. With *Move old entries to the archive instead
  of deleting them* (Settings, Data, Archive; on by default), the cleanup rules for recruit messages, price
  history, unseen items and the guild event log move what they remove into it. The archive is loaded by a click
  (Load archive, Move now) or by the daily cleanup once 2000 entries are waiting, and then stays in memory until
  you /reload. While it's loaded, price history and graphs include the archived prices. Without the archive
  addon installed, the rules delete as before.
- **Cleanup rule for the guild event log** (older than 360 days by default). Recruiter stats then start at the
  cutoff.
- `/talod archive` (state and what waits), `/talod archive load`, `/talod archive move`.
- `tools/data_report.py`: run it with Python 3 to see what fills your saved data (largest first, about what it
  costs in game memory) and what is in the archive; `--export <folder>` writes the archive out as JSON. It
  only reads the files.
- **Install both folders**: TALOD and TALOD_Archive go side by side in Interface/AddOns. Restart the game after
  updating (new files).

## 0.13.0 — 2026-10-07

### Added

- **Settings, Data: cleanup and memory.** The game loads all saved data into memory at login, so big
  logs cost memory and loading time. Cleanup rules remove what is old and no longer read, each with its
  own age and an on / off switch: opening whispers to recruits who never answered (who invited them,
  when and how it ended are kept), price history older than 60 days (the latest price and the price
  graph's daily summary are kept), items not seen on the Auction House for 180 days, and unreadable
  entries set aside at login. Each rule shows how much it would remove now; **Clean up now** runs them
  once.
- **Automatic cleanup**, once a day, 30 seconds after login, never in combat. It is on for a new
  install. **If you updated, it stays off** until you turn it on, so nothing you had is deleted
  without your say.
- **Memory cap** (150 MB by default): one warning per session when the addon's memory passes it, and
  a cleanup run if automatic cleanup is on. The Memory page shows the figure and which kinds of data
  take the most room.
- `/talod clean` (what each rule would remove), `/talod clean now`, `/talod clean auto on|off`,
  `/talod memory`.
- New file: restart the game (not just /reload) after updating.

## 0.12.0 — 2026-10-07

### Fixed

- **Less frame lag while recruiting with a long history.** With thousands of recruits on record, every click,
  every reply from the game ("You have invited...", "declines...") and the Recruit tab's redraw each second counted
  your unread replies by reading every recruit you ever invited. That count is now kept until a conversation
  actually changes. The Invited and Replies tabs no longer sort the whole list again on every change (one moved
  player is put in place), and the Replies list formats only the conversations you see.
- **Character window, Professions: no lag on every redraw.** The leveling plan was worked out again each time the
  window redrew; it is now kept until a price, your skills, your recipes, your bags (when counted) or a planner
  setting changes, and a rebuild runs a little each frame.
- Price lookups are faster everywhere (Market, Auction desk, crafting costs).

### Added

- `/talod perf`: a copyable list of the slowest work TALOD did this session (window redraws, list builds,
  events). If something still lags, reproduce it, then send this list with your report. `/talod perf reset`
  starts over.

## 0.11.2 — 2026-10-07

### Changed

- The game's AddOn list now shows NotInTheBand as the author.
- `/talod audit` is the only word for the Audit page; the old short alias is gone.

## 0.11.1 — 2026-10-07

### Changed

- The addon folder is now `TALOD` (`TALOD.toc`), and its saved data is `TALOD.lua`. New file names: restart the
  game (a /reload is not enough).
- `/talod` is the only slash command; the older short aliases are gone.
- Credits page: the "Built on" card is now "Data sources": where the game data comes from.
- Audit: the money-text reader, the statistics request and the activity assessment are rewritten. Activity now
  reads six areas (questing, fighting, dungeons, crafting, fishing, trading) with new thresholds.

## 0.11.0 — 2026-10-07

### Changed

- **The addon is called TALOD** ("That's A Lot Of Data", say "tah-lod"). The slash command is `/talod`.
  The AH helper macro is `/click TALODAHNextButton`. Guild sharing works between members on this version or later.

## 0.10.0 — 2026-10-07

### Added

- **Market: Bids tab.** Auctions you saw on the Auction House whose next bid is under the item's price, the ones
  ending soonest first. Each row shows the latest time it can end ("by 14:30", from the game's time-left band when
  you looked), the next bid, the item's price (the lowest buyout, or the usual price when that is overpriced) and
  what you save. Your own auctions are left out; "you are the high bidder" and "has bids" are marked. Items with
  no price yet are listed apart, never as a saving. Filled from your searches and full scans; nothing is searched
  for you, and bidding stays the game's Bid button. Others can outbid you until it ends: check before you bid.
  On WoW Forever, stackable goods (commodities) cannot be bid on, so only single items show here.

## 0.9.5 — 2026-10-07

### Fixed

- **Auction desk Listings: "deposits at stake 0c"**: the Auction House's own list of your auctions has no deposits,
  so they all counted as nothing. Each listing now takes the deposit you paid from your posting log; a listing the
  log doesn't have gets an estimate from your usual deposit rate, shown apart as "about ... (estimated)".
- **Posting several of an item that doesn't stack (WoW Forever)**: 20 pants posted at once were logged as one
  auction of 20 at the price of one, with only the first deposit charge. They are now 20 auctions, each at its price,
  with the deposits shared out evenly; the late deposit charges are no longer filed as bids. Posts made before this
  update keep their old entries.

## 0.9.4 — 2026-10-07

### Fixed

- **Auction desk Overview: "worth ... after the cut" still too low after 0.9.3**: the game gives every stack you
  list at its price per unit, and stacks were still divided by their size. Now read as the game gives them. Your
  saved listings from before are cleared once; until you open the Auction House's Auctions tab again, the desk
  uses your posting log, which had the right prices.

## 0.9.3 — 2026-10-07

### Fixed

- **Auction desk Overview: "worth ... after the cut" far too low**: on WoW Forever, listings of stackable goods
  (fish, cloth, herbs) were read as their per-unit price divided by the stack size again, so a stack of 40 fish
  counted as nearly nothing. The same wrong price showed in the Listings tab and its undercut checks. Open the
  Auction House's Auctions tab once to read your listings again.

## 0.9.2 — 2026-10-07

### Fixed

- **Craft tracker said "you cannot make ... yet" for a recipe you know**: a pattern learned while
  the profession window was closed (e.g. bought on the Auction House) counted as not learned until
  the window was opened again. Recipes are now recorded the moment you learn them, the game's own
  spell list is asked when the saved list misses one, and Craft next leaves the decision to the
  profession window.

## 0.9.1 — 2026-10-07

### Removed

- **Sort buttons that the column titles replace**: Market Prices and Crafting, Auction desk Margins and Control.
  Click a column title instead. Lists open in their usual order: Prices newest look first, Crafting, Margins and
  Control most profit first. Two orders had no column and are gone: Prices by supply, and Control by newest look.
  Crafting's "can make now" order is covered by Show: In my bags.
- **Audit, Characters**: the Order list keeps only Flags, Other sources and Level; the other orders are columns.

## 0.9.0 — 2026-10-07

### Added

- **Market window → Auction House**: while the Auction House is open, clicking an item in the Market window
  (Prices, Sell, Crafting, Deals, What sells) also searches it in the Auction House window, switching it to
  the browse view so its auctions show there. One search per click; nothing happens when the AH is closed.
  Setting: Market settings, "Click an item in the Market window: search it on the open Auction House" (on).

## 0.8.2 — 2026-10-07

### Fixed

- Materials in the **reagent bag** (Forever) are now counted: the craft tracker, the Market's "make N" and Sell
  list, and the economy log read it, so counts match bag addons such as EllesmereUI Bags that show every stack
  of an item merged into one. Classic Era is unchanged (its bag 5 is a bank bag and is never counted).

## 0.8.1 — 2026-10-07

### Changed

- Market Crafting tab: a click selects a recipe (its detail on the right); a **double-click** opens its craft
  tracker window.

## 0.8.0 — 2026-10-07

### Changed

- **Column titles over every list that has columns.** The "(materials, profit, margin)" notes after a
  section name and the "Columns: ..." lines under lists are gone: each column now has its title right
  above it (Market, Auction desk, Audit, Fishing spots and sessions, Guild activity / recruiters / shared,
  profession shopping list and craft log, Skills). The name stays first.
- **Click a column title to sort** the rows under it: once (numbers high first, names A-Z), again the other
  way, a third time back to the usual order. Each section sorts on its own; unknown values ("-", "?") stay
  at the bottom either way. The sort is kept while the window refreshes.

## 0.7.0 — 2026-10-07

### Added

- **Craft tracker** (needs a game restart: new files). Click a recipe on the Market's Crafting tab and a
  floating window opens for it:
  - What it takes and the **cheapest route**: each part is bought at its best known price, or made when your
    character can make it and that is cheaper. Parts you can't make are bought, with the reason shown (skill
    too low, not learned).
  - Per material: how many are in your bags, how many are **in the mailbox from the Auction House** (a buyout
    counts as soon as the money leaves), in other letters, and what you still have to buy and its cost.
  - The crafts in order, and **Craft next**: one click starts the next step whose materials are in your bags,
    with its count (open the profession window first). The next click starts the next step; nothing is
    crafted on its own.
  - Set how many to make with - / + (Shift: five), **Track it** to follow it, **Stop tracking** when done.
    Crafts you make count as done.
  - The Auction House helper's "Search next" list starts with what the tracked craft still needs to buy.

## 0.6.0 — 2026-10-07

### Added

- Market **Crafting** tab, expanded: a recipe list beside a detail panel.
  - Choose **Show**: all recipes, profitable only, or only those your bags hold the materials for. **Sort** by most
    profit, best margin, crafts your bags cover, or name.
  - Each row shows materials cost, profit and margin, "make N" when your bags cover it, slow / doesn't-sell
    tags, and "once a day" for cooldown recipes (transmutes, Mooncloth), which are now listed too.
  - Recipes whose product you have not seen on the Auction House are listed under their own header (search them
    there) instead of only being counted.
  - The detail: the product's price graph; per craft materials, what it sells for after the cut and your sell
    rate, profit, margin and vendor price; its market (lowest, usual, supply, how fast it sells); each material
    with its price and where it comes from, how many you have, and "make it" when crafting it yourself is
    cheaper; how many crafts your bags cover (and their profit) or what one craft still needs bought; the
    recipe's skill-up colors. Click the product or a material to open its prices.

## 0.5.0 — 2026-10-07

### Added

- Market Prices tab: the **crafting price** of items you can make. The detail shows a "Craft" line (the
  cheapest recipe's materials per item, at the best known prices) with how it compares to the lowest buyout
  now; list rows show "craft ..." (green when crafting is cheaper, "~" when a material is priced only by
  Wowhead's average). An item with a material nobody has a price for shows no craft price. "Made by" now
  also shows the cost per item for recipes that make more than one.

## 0.4.2 — 2026-10-07

### Changed

- Guild Replies: a reply you send now shows in the conversation right away, marked "sending...", until the
  game delivers it (behind queued openers that can take a while). A whisper still waiting for the game's
  message pace shows as waiting, and one the game dropped is marked "not delivered" so you can send it again.

## 0.4.1 — 2026-10-06

### Changed

- **Market prices are no longer pulled up by overpriced looks.** When the cheap auctions of an item have
  sold and only an overpriced one is left, that look used to push the "usual" price far above what the
  item really sells for. The usual price is now the middle (median) of your looks. Any look more than twice
  that is marked **overpriced**: red in the price graph, flagged in the look list and the Prices tab.
  It stays in your history but is left out of the usual price, the trend, deals, the sell value, the
  suggested posting price and crafting profit. When your latest look is overpriced, selling counts the
  usual price.
- Auction desk: a relist never aims at an overpriced listing. Ladder tiers over twice the usual price
  are marked, "own it all" relists under them, and a reset that relists at that price is never offered
  as the best one.
- Prices from the Auction House's browse list are marked as rough. While you have exact looks (an item's
  own listings, a scan), rough looks never set the usual price.

## 0.4.0 — 2026-10-06

### Added

- **Saved data check.** At every login the addon checks its saved file. An entry it cannot read (from a
  hand edit or a damaged file) is set aside instead of breaking a window, and you are told once.
  `/talod data` (or Settings → Advanced → Saved data) lists what is kept, for the whole account and for
  each character, and shows anything set aside (`/talod data clear` deletes those).
- **Every log now records which of your characters gathered it**: sightings, census points, auction
  prices and ladders, fishing casts and attacks, the guild roster log, recruit conversations, guild chat
  activity and Audit looks. Fishing casts from before this are matched to their fishing session; other
  older entries stay "unknown" rather than being guessed.
- **Tamper seal on what you share with officers** (recruiting, play time, profession ranks). It is
  sealed when you log out. If the saved file is changed outside the game, officers see "edited" next to
  what you share. A file copied from another account shows up the same way. Your data stays readable;
  nothing is encrypted.
- Officers: what members share is checked before it is shown. Impossible values (a level the game does
  not have, more play time than hours in the week, profession ranks the level cannot train) are dropped
  and listed. Claims the guild's own records contradict are marked: a level different from the roster,
  a recruit missing from the guild event log, an "alt" who is not in the guild. The Members tab uses the
  roster's level, and its tooltip says the figures come from the member's addon.
- Audit: a new **"Shared figures the server contradicts"** flag, raised when a member's shared
  statistics disagree with the server's figures from an inspect (counters that only go up).

New file: restart the game (a /reload is not enough).

## 0.3.0 — 2026-10-06

### Added

- Guild window: a new **Activity** tab for the guild master and officers (the game's own rank
  permissions decide; other members don't see the tab). It shows who talks in guild chat and who
  doesn't: lines and last line per member, and the days each one was online while you were.
  Members are *active* (said something in the window), *quiet* (online with you but silent) or
  *not seen* (neither, so unknown, never counted as quiet). Window of 3 / 7 / 14 / 30 days,
  filters, Shift-click Clear. Only chat seen while you are online counts; nothing is sent anywhere.
  `/talod guild activity` opens it. New file: restart the game (a /reload is not enough).

## 0.2.2 — 2026-10-06

### Fixed

- Less frame lag in crowded places. The census and the guild recruit scan read every player in sight
  in a single frame once a second, a stutter in cities and battlegrounds; they now spread that over
  the second. Enemy nameplates are no longer read in full four times a second (name, class, race and
  guild are read again every 5 seconds; level, PvP flag, death and hostility still every update), and
  the parts of the addon that look at the same player or target now share one read.
- The addon no longer listens to every unit's health changes or every unit's spell casts (hundreds a
  second in a battleground) where it only needed your target or yourself, and its error guard no
  longer creates garbage on every call.

## 0.2.1 — 2026-10-06

### Fixed

- Guild window: clicking a player on the Recruit tab (or in the mini recruit window) no longer
  stutters for a frame. The redraw after each click read your guild over a hundred times when many
  players were listed; it now reads it a few times.

## 0.2.0 — 2026-10-06

New files: restart World of Warcraft (not just `/reload`) after updating.

### Fixed

- Fishing: the weapon swap button now equips both weapons when you dual wield two copies of the same weapon
  (two identical daggers). It used to equip only the main hand: the game's `/equipslot` cannot tell two copies
  apart. The second copy now comes from its own bag slot (helper `/click TALODFishingOffHandButton` inside
  the swap macro; still one click, one swap).

### Added

- Guild, Replies tab: a **Report** button opens the game's report window on the player's last whisper. You pick
  the reason and send it there. It works when they ignore you, and while "Keep recruiting chatter out of chat" keeps their lines
  out of the chat window. For whispers from before your last login or reload, it reports the player instead.
- Guild, Replies tab: a **Said no** button for players who turn you down in a whisper. Their delayed invite no
  longer comes back for your second click, and they are never offered as a recruit again. They show as "said no"
  in the Invited tab. "Undo no" takes it back.

### Changed

- Main windows (Character, Economy, Market, Auction desk, Fishing, Guild, Audit, Settings, Credits and the
  Main menu) now share one size, so switching pages no longer changes the window's size. Drag the three
  lines in the bottom-right corner to make it bigger or smaller; the page fills the new size (the fishing
  heat map grows with it). Double-click the corner to get the default size back. A settings reset does too.
- Item tooltips: TALOD's lines now sit under one TALOD header as "Auction" and "Sells" rows, with
  the details lined up on the right, instead of "TALOD AH" and "TALOD sells" each on their own.
- Every TALOD tooltip (panel, minimap button, settings, windows, charts) now uses the same line styles and
  colors. Warnings in the enemy tooltip ("Targeting YOU", "PvP flagged", "PvP: ?") follow the colorblind
  setting.

### Under the hood: one tooltip file

- `Tooltip.lua` builds every tooltip and owns the item-tooltip hook; modules add their lines to it. New file:
  restart the game.

### Under the hood: the addon's name in one place

- The name (shown text, window and button names, popups, slash commands, saved data, guild-sharing prefix)
  now comes from one file, `Brand.lua`, ready for a future rename. Nothing changes for you: same commands, same
  macros, same saved data.
- Every slash command, its aliases and its help line are now one list (`Commands.lua`). `/talod help` is built
  from it, so it now lists every command (fishing, guild, audit ...) in one order. A mistyped command shows help.

### Credits page

- A new Credits page (Main menu, the page list, or `/talod credits`): who made TALOD, the Discord invite
  (https://discord.gg/2FYCFyRczN) and, if you want to support it, the character to mail gold to: Send Coin
  (Alliance, PvP realm). Copy buttons put the link or name in a box ready for Ctrl+C.
- Every copy button (Credits, the guild Replies tab's Copy username) now uses the same copy box.

### Recruiting: invite answers fixed, and a way to check delivery

- Declines, "offline" and "already in a guild" now update the recruit even when the game writes the name
  differently from how it was saved (for example without the realm). Before, those lines were hidden from chat
  but the status stayed "invited".
- A player who is offline when your message goes out is marked offline and does not come back to invite.
- A decline now counts up to 15 minutes after the invite (was 2).
- The game's "You have invited X to join your guild" now confirms each invite. If it never comes within a
  minute, the Invited tab shows the player as **unconfirmed** (gold, counted in the title): the invite may not
  have reached them, and a click invites them again. Replies shows "confirmed" next to the status.
- `/talod guild check`: your invites of the last hour (sent, confirmed, answered, joined, unconfirmed by name),
  and any game line right after a send that TALOD did not recognize, to report.

### Recruiting: your message first, then click again to invite

- **Delayed invite** (on by default; button next to /who on the Recruit tab and in the mini window, and in
  settings). The first click on a player whispers your message and takes them off the list. 10 seconds after
  the message went out, they come back below the players you have not messaged yet, with a **red** bar: click them again to send the guild
  invite. Players you have not clicked yet have a **gray** bar. With it off, one click sends the message and
  the invite together. Without a message (setting off, or Invite again in Replies) the invite goes at once.
- Fixed: the invite that was meant to follow 10 seconds later on its own never went out. The game only allows
  a guild invite from your own click, so it was blocked (BugGrabber showed "TALOD tried to call the
  protected function"), and the player was still marked invited.
- Inviting a run of players no longer drops your message: whispers past the game's pace (about one a second)
  wait in a queue and go out in the order you clicked. The Invited tab shows "message queued", "invite in N s"
  and then "click to invite"; click a queued row to send its message right away. While the game is limiting
  your messages, they wait for the pause to end.
- A waiting message is not sent if you forget or skip that player meanwhile. If the game refuses the invite,
  or you `/reload` before the message went, the row shows "not invited": one click invites (without whispering
  again). `/talod pace` shows how many messages are waiting.
### Auction gold from the mailbox is always named

- Taking gold from several letters quickly (Open All, or clicking one letter after another) no longer
  leaves an unnamed "Mail" entry. Each letter's gold is now matched to that letter, so every sale shows
  as "Auction sold: item", with the right amount, and closes the right listing.
- A sale letter with no buyer name no longer reads "to " at the end.

### Market, Auction desk and Economy open without a lag

- The first click on these windows no longer stalls the game for a moment. Their numbers (and the
  Auction desk's plan for every item after a full scan) are now worked out quietly a few seconds after
  login, a little each frame and never in combat.
- With a window open, a new price or a sale no longer freezes it while the big lists are redone: it
  shows the previous numbers for a moment and updates when they are ready.
- Clicking a recruit (invite or never offer again) no longer freezes the game for a frame: only the
  guild windows are redrawn, once, instead of every TALOD window twice. The same goes for /who,
  forgetting a recruit and the game's reply to an invite.

### One outbox for whispers and invites

New file (Outbox): restart the game, not just `/reload`.

- Every whisper and invite the addon sends now goes through one queue, so new features that whisper share the
  game's message limit with guild recruiting instead of tripping it separately. When the game says it is limiting
  your messages, all whispers pause together.
- A double click while the game lags no longer sends the same guild or party invite twice.
- `/talod pace [reset]` shows (or forgets) the learned whisper limit; `/talod guild pace` still works. The limit you
  already learned is kept.

### Audit: members' gold and activity

New files (Audit, AuditUI): restart the game, not just `/reload`.

- A new **Audit** page (main menu, page list, `/talod audit`): the game's own statistics for you, players
  you inspect and guild members who share theirs: total gold acquired, most gold ever owned, gold
  from loot / quests / vendors / auctions, auction counts, quests, kills, dungeons, deaths, profession
  ranks. The last 20 looks of each character are kept, with what changed between them.
- Tabs: **Members** (your roster with what is known of each, flagged first), **Flags**, **Characters**
  (everyone on record, sortable), **Ledger** (one character) and **History**.
- **Flags** for records worth a look for bought gold: most gold owned above all recorded income,
  a large share of income from neither loot, quests, vendors nor auctions, sudden unexplained gold
  between two looks, peak gold high for the level, gold without much play. Thresholds in the
  settings (Audit). A flag is a reason to look, not proof; a missing counter never counts as fine.
  Officers can mark a record "Looked: fine" (a new flag brings it back), put it on watch, and add a note.
- Reading another player: the Audit button on the Inspect window, the Target button, or on every
  Inspect (setting, on by default). One request per click, 5 s apart, never retried on its own.
- Guild sharing has a new Yes / No line, "Gold and activity statistics": nothing is sent before a
  Yes, it goes only to the officer who asks, and a No later removes the officers' copies. The gold
  you carry is never shared.
- WoW Forever only (Classic Era has no statistics). When another addon also asks for statistics, the two
  take turns with the game's single request.

### Big logs stay fast

New file (Data): restart the game, not just `/reload`.

- The Economy window no longer lags with a long history: lists format only the rows you see, totals
  and lists are worked out again only when something new is recorded, and looting many things in a
  row redraws the window once a second at most. "Gold over time" is worked out much faster.
- The Market window no longer lags after a full scan or while you browse the Auction House: the price
  list is kept until a price changes, and result pages redraw it once a second at most.
- The same now holds for every window over a long history: Auction desk, Guild (Invited, Roster, Log),
  Character (Ledger, Sources, Skills log, Crafting) and Fishing (Spots, Log, Sessions, Goals). The
  Goals tab no longer reads your whole cast log on every redraw.

### Navigation

New file (Navigation): restart the game, not just `/reload`.

- Main menu: a page for every TALOD window (character, economy, market, auction desk, fishing,
  guild, settings) and an Enemies nearby panel switch. Left-click on the minimap button, the addon
  compartment entry, or `/talod menu`.
- Every main window has the same page list on its left: one click switches to another window.
- Only one main window is open at a time; the next one opens where the last one stood (drag it by
  its title bar or the page list). Side windows (Auction House helper, report, mini recruit window,
  HUD) stay open beside it. `/talod reset` puts the windows back in the middle.
- Minimap left-click now opens the main menu instead of the character window; the Shift / Alt /
  Ctrl / right-click shortcuts are unchanged.

### Auction House

- Full scan no longer gets stuck or ends without a word. Before, the check for the server's answer
  (and the 90-second timeout) only ran while the scan panel was shown, so closing it (Escape) with
  the Auction House still open left the scan waiting for good. An error while reading the answer
  left it on "Reading..." for good too. Now the check runs in the background, a read that errors or
  stops for 30 seconds ends as "Full scan failed" with the reason, and every scan shows in
  `/talod ah log`.

### Guild

New files (Guild, GuildUI): restart the game, not just `/reload`.

- When the game says "The number of messages that can be sent is limited", whispers pause (15 s, longer
  if it happens again soon) and invites go without the message meanwhile. Players whose message was
  dropped or held show "no message" in the Invited tab: click the row to send it (one whisper). Your
  whisper limit is lowered to stay under the game's from then on (`/talod guild pace`, `reset` to undo).
- Replies tab: Invite to party, Add Battle.net (the game's friend request; for guild members and the
  player you target) and Copy username buttons under Delete / Invite again.
- Fixed the opening whisper showing twice in a conversation. The game sends about one whisper a
  second, so in a long run of invites the opener arrived minutes late (sometimes after the player
  had already joined) and was kept again. Old conversations are cleaned up once. When whispers are
  more than about 10 seconds behind, the invite now goes without the message and chat says so.
- The guild window no longer lags in a big guild: only the Recruit tab redraws every second; the
  other tabs redraw when the roster or the guild log actually changes, and the recruiter history is
  worked out once instead of several times per redraw.
- Recruit: players of your faction without a guild near you (nameplates, target, mouseover) and from
  `/who` (one search per click) are listed. One click sends your whisper and the guild invite;
  right-click hides a player for good. Write your own messages in the window.
  Filter the list by name (search box), level (Lv buttons, shared with /who) and class (one chip per
  class; right-click a chip for only that class).
- Invited: everyone you invited and how it went (joined, declined, offline, already in a guild,
  replied).
- Roster with last online and inactive members; Promotions with rules per rank and one-click
  promote; Log of joins, leaves, removals and rank changes.
- `/who` searches your whole level range in one click (up to the top level the game reports, read live: it follows
  when Forever raises its cap) and only splits it into smaller ranges when the answer is full; at most one search
  every 5 seconds (the button counts down).
- Mini recruit window: the Recruit list (same filters and clicks, plus /who) in a small movable window
  that stays on screen. Off by default; Recruit tab button, settings, `/talod guild mini`.
- Replies fixes: the same short reply sent twice ("ok", "yes") shows twice (only the game's echo of your
  opening whisper is skipped); whispers whose name comes without the realm (or in another form) still
  reach the conversation; a long conversation redraws on every new line at once; a line the game hides
  shows as a note instead of being dropped.
- No double whispers: the same text to the same player within 10 seconds is sent once (a second Enter or
  click while the game lags). When the game refuses an invite, a quick second click sends only the invite,
  not your whisper again.
- Replies: whispers with players you invited, with unread counts, a reply box and a small notice; they
  and the game's invite / decline lines stay out of the chat window (setting).
- Recruiters: who invited whom from the game's guild log, kept past what the game keeps: joined, still
  here, left within 7 days, joined more than once, average days. Promotion rules can ask for recruits kept.
- Names with a first and a last name (WoW Forever) work everywhere: lists, whispers, invites, messages
  (`{first}` is the first name). Fixed: a player seen on a nameplate and in /who was listed twice and
  could get two invites; plate invites went to "First-Surname" (most likely not found by the game) and never got the
  game's answer. Old double records are merged on first login.
- Replies: your opening whisper is kept when it is sent (it went missing for players first seen on a
  nameplate), and missing ones are put back from the saved text. The tab lists only players who wrote back.
- Chat: only the recruiting spam is hidden (your opening whispers, invite / decline lines, answers you have
  not written back to). Your own replies, and the conversation after them, show in chat again.
- Sharing (new file GuildSync: restart the game): members choose what officers may see (recruiting,
  other characters, level and professions, play time); nothing is sent before a Yes, only to the asking
  officer, and a No removes it from the officers' addons. Members tab for officers, Sharing tab for
  everyone. Officers' promotion rules reach members, who see their own progress.
- `/talod guild`, Guild settings page, minimap Shift + right-click.

### Fishing: swap back from the HUD

- Click the HUD's Weapon line to equip your weapon (and off hand) again, with or without an enemy
  in view. Out of combat; in combat the swap button under the HUD still works. Setting: Fishing >
  Safety > "Click the HUD's Weapon line to equip my weapon".
- The swap button under the HUD was hidden behind the apply-lure button when both showed; it now
  sits below it.

### Fishing sound

- Sound stuck after the loud splash? `/talod fish sound` checks each setting it changes (effects, music,
  ambience, background sound) and says what it goes back to; `/talod fish sound reset` puts back your
  usual sound (or the game's default when TALOD never saw your usual); `/talod fish sound default`
  sets the game's defaults. Also buttons on the Fishing settings page. The master sound switch is
  only reported, never changed (Ctrl+S).

### Auction desk

New files (AuctionDesk, AuctionDeskUI, PriceChart): restart the game, not just `/reload`.

- Price graphs with volume: the lowest price over time (per look, or per day with the day's
  highest as a band), the usual price, units listed as bars and the units you sold in green.
  Hover a point for its date, price, units listed and how many fewer than the time before (sold,
  cancelled or expired: the Auction House does not say which). In the Market window's Prices
  detail, the desk's Control tab, and under item tooltips at the Auction House (Skills > Auction
  prices: also everywhere, or off).
- Prices keep a daily summary (lowest, highest, most units listed) for 60 days, so the graph goes
  back past the last 30 looks. Data logged before this starts with those 30 looks.
- Does it sell? Every item tooltip says **moves fast / moves / slow / doesn't sell**, from your own
  data: your auctions of it once 2 have ended (sell rate, none ever sold, time to sell, last sold),
  else how fast it leaves the Auction House between your looks (units a day against units listed,
  how many days the supply lasts, "nothing left the AH in 3 days"). Not shown on soulbound or grey
  items, nor on items you have never seen or posted. Setting: Skills > Auction prices.
- The same verdict in the desk (Control detail, Listings, Deals, Margins) and the Market window
  (Prices detail, Sell list). Resets on items that don't sell are no longer suggested. New Overview
  section "Not worth posting": what you posted that doesn't sell, with the deposits it cost.
- Auction letters now tell when an auction really sold or ended (from the letter's arrival, not
  when you opened the mailbox): time to sell, and sell rates and graphs dated right. Auctions closed
  before this keep the mailbox time.

- `/talod ah` now opens the **Auction desk** instead of the scan panel. The scan panel still opens by
  itself beside the Auction House, and with `/talod ah scan`.
- Overview: your listings, the best resets, deals and crafts at a glance, with the full-scan timer.
- Listings: each of your auctions against the market: lowest, or undercut (units under yours, the
  lowest price, the price to repost at). Read from the Auction House's own list when it shows it,
  else from what you posted.
- Deals: how many units are listed at the deal price, what they cost and what reselling them all
  gains after the cut and the deposit.
- Margins: crafting profit and margin (profit / materials), sorted either way.
- Control: what owning an item's market costs, and "resets" (buy up to a price, relist 1c under the
  next seller) with units, cost, deposit, revenue after the cut and your sell rate, and profit.
  Shows who holds the supply when the auction house names the sellers, and the whole price ladder.
- `/talod ah <item>` prints an item's buyout cost and best reset, and opens it in the Control tab.
- Prices now keeps each item's whole price ladder when a look shows every auction of it (full
  scan, an exact search on one page, commodity / item results). A partial look gives "at least"
  costs; an old look says to search again.
- The deposit is learned from your own posts (15% of the vendor price until you post something).
- Settings (Skills > Auction prices): open the desk, and the profit from which a reset is shown.

- Enemies nearby: a button in the panel's title bar mutes enemy alerts (center text, sound,
  chat, the vanished-stealther alert and the fishing enemy sound) and turns them back on; the
  panel keeps listing enemies. The same switch is on the settings page (General > Panel) and
  `/talod alerts on|off`.

### Fishing (2026-10-04)

New files (FishingData, FishingSafety, FishingGoals, FishingGear): restart the game, not just `/reload`.

- Safety: a loud warning (with your alert sound) when an enemy player comes into view while your
  fishing pole is in your hands; the HUD's Weapon row turns red.
- Swap button under the fishing HUD: one click puts back the weapon (and off hand) you held last.
  Usable in combat once shown; bind it with `/click TALODFishingSwapButton`.
- Warning when an enemy player targets you while you fish. A target the game hides never alerts.
- The HUD shows the nearest player's range ("1 in view · 20–25 yd"); a hidden range is "? yd".
- "Got away" now means only the game's "Your fish got away!". Clicks with nothing hooked and early
  stops count as "missed" and no longer lower a spot's catch rate (casts logged before this still
  count early stops as got away).
- The cast timer and HUD bar use the channel's real length (30 s when the game does not say).
- Each cast records the server time and the lure used: spots and the fishing viewer show catch rate
  and gold per hour by lure; the viewer shows catches by server hour.
- New Spots sort "Skill-ups per hour" (most catches per hour at your skill).
- New Goals tab (`/talod fish goals`): Nat Pagle's four fish, the Stranglethorn Fishing Extravaganza
  fish and other notable catches: how many, where, at which skill, where to look, which quest.
- Zone fishing level: "Zone: needs ~X (you Y)" on the HUD, in spot details and `/talod fish zone`,
  with your hook chance when you are below it.
- Day/night and seasonal fish (Nightfin Snapper, Sunscale Salmon, Winter Squid, Summer Bass) show on
  the server clock whether they bite now.
- Stranglethorn Fishing Extravaganza clock (Sundays 14:00–16:00 server time in vanilla; Forever may
  not run it), optional chat reminder.
- Best fishing pole, hat and boots you own, with a HUD warning when something better is in your bags.
- Lures in your bags on the HUD, and an "Apply lure" button: one click puts one lure on your pole
  (`/click TALODFishingLureButton`). Hidden in combat.
- Click the HUD's Lure line to put the same lure on your pole again (the one you used last, from
  the button or your bags; one click, one lure). Out of combat only. Setting: Fishing > Gear.
  It reads the lure's bonus from your skill bonus (less your gear), so with Bright Baubles on it no
  longer picks Nightcrawlers.
- Fix: lure enchant 265 is Bright Baubles (+75), not a +50 lure (measured in game); lure labels in
  the Spots view and the fishing viewer were wrong for it.
- Fish your profession plan needs are tagged in catch lists ("needed: 8 for your Cooking plan").
- Pool casts are guessed from the pool's tooltip (English clients); spots show the pool catch rate.
- Settings: Fishing > Safety, Goals, Gear. `/talod fish safety`, `goals`, `zone`, `gear`.
- Data: zone fishing levels and goal fish from the CMaNGOS Classic DB and wago.tools, fishing gear
  and lures from Wowhead Classic, all read 2026-10-04.

### Review fixes (2026-10-04)

- Hardcore safety: the "this would flag you" warning now also covers an enemy player's **pet**
  and enemy-faction **NPCs** (guards, flight masters), which flag you when attacked.
- Economy: gold traded with one of your own characters is a transfer again (it was counted as
  spending). Several stacks posted at once are now one auction each, with its own deposit and
  sale letter, so per-unit sale prices and sell rates are right. Item quality is read from
  newer-engine links too.
- Market: a deal is measured against the usual price of your *earlier* looks (today's low price
  no longer drags the average down), and the Deals tab shows that price. Sell-through: items
  with too few ended auctions are listed as "too few to tell", never as "sells". A crafting loss
  shows a minus sign, not only red.
- Gear: comparing with, or measuring "since first" from, a snapshot taken while your stats were
  hidden no longer shows invented gains or losses; it shows `?` or uses the first readable one.
- `/talod reset` keeps every kind of logged data, including stores added later, and moves the
  fishing HUD back too. Typed names are matched like the game writes them (`/talod kos SHADOWFANG`).
- Data refreshed from the cache (no new download), checked 2026-10-04:
  - transmutes and Wizard / Mana Oils make 1 (they made 0, which hid them from the planner and
    the crafting profits); explosives count their average yield;
  - only items a vendor really sells have a vendor price (herbs, leathers, raid materials,
    potions no longer show "vendor 40c"); patterns are priced only when a vendor sells them;
  - Smelt Copper, Enchant Bracer - Minor Health / Minor Deflect, Charred Wolf Meat, Roasted Boar
    Meat, Basic Campfire and Crafted Light Shot start at skill 1;
  - raw fish are "Fishing", pearls "Clams", Runecloth and Felcloth "Cloth"; Flint and Tinder and
    the Blacksmith Hammer have names; Transmute: Elemental Fire has no cooldown.
- More enemy auras highlighted: Vanish (its buff), Deterrence.
- The census and fishing viewers now ship in `tools/`. They read damaged or unusual saved files
  (holes, inf / nan, cut-off files), find the file in other game folders (or `WOW_DIR`), and
  escape every name in the page.

- Fishing (`/talod fish`, settings: Fishing). New files `Fishing.lua`, `FishingUI.lua`.
  - Every cast is logged: where, your skill (with lure and gear), lure on or off, and the
    result: caught (with what), got away, no bite clicked, or interrupted by combat.
  - Spots (by subzone): catch rate, value per catch and gold per hour of fishing **at your
    skill** (your 25-point skill band; else data from a lower skill, which is a safe estimate),
    catch rate by skill band, the fish you caught there and their share.
  - Danger per spot: NPC attacks, player attacks and enemy players seen per minute fished
    ("one every 14 min"), deaths while fishing, the chance of 30 minutes without an attack, the
    quietest time of day, and the Census count of enemy players around that spot. With too little
    data it says "?", never "safe". The attacker is whoever targets you (turn enemy nameplates
    on); if nothing readable targets you it is "?", never a guess.
  - Map tab: a heat map of each map you fished, by casts, catches, value, attacks, enemies
    seen, or **one fish** (where it bites). It draws the zone's map art when the game provides it.
    `tools/fishing_viewer.py` builds the same as an HTML page.
  - Now tab, and a HUD that pops up while a fishing pole is equipped (and goes away when you swap it out): session time, catches and catch rate, value and gold per
    hour, skill with the catches to your next point (from your own skill-ups), lure time left,
    free bag slots, enemies in view, danger here.
  - Warnings: your lure ran out, bags almost full, skill at its maximum. Optional sound for
    every enemy player spotted while you fish (never for hidden hostility).
  - Auto loot while fishing (button on the window, settings, `/talod fish autoloot`): turns the
    game's Auto Loot option on at your first cast if it is off, and back off the moment you unequip
    your fishing pole, and at logout. The old value is saved, so a `/reload` or logout mid-fishing still
    puts it back. If you change the option yourself meanwhile, your choice stays.
  - Log tab (casts and encounters) and Sessions tab (a session ends after 5 minutes without a cast).
  - Loud splash while fishing (on by default; window button, settings, `/talod fish splash`): addons get
    no event when a fish bites, so the splash is made hard to miss instead. Sound effects go to full,
    music and ambience off, and sound keeps playing while the game is in the background. A muted game
    stays muted. Put back the moment you unequip your fishing pole, and at logout (so the game never
    saves the fishing settings as yours). The HUD shows how many seconds the current cast has run.
- Auction House helper on the newer engine (WoW Forever):
  - "Search next" types the item into the Auction House window's own search bar and runs it, so the results
    show in the window (and are logged). Before, it sent a background search the window never showed.
  - Says when the Auction House is busy, when it dropped a search, and when the game blocked a call (with
    its name) instead of doing nothing.
  - Full scan: the wait shows seconds, clicking it again cancels (the next scan can go at once), and the
    data is read even if the scan's event never arrives.
  - `/talod probe` prints an "auction house:" line with what this client offers.
  - Every full scan reports its outcome in chat: done (in N s: auctions, items, how many prices were new and
    how many changed: numbers only a real answer gives) or failed and why (no answer, blocked, refused, window
    closed, cancelled). `/talod ah log` lists the last scans; the panel shows the last result; item tooltips say
    "in the full scan 5 min ago" for prices a scan brought.
  - Fixed: the panel kept showing "Reading..." / "Waiting..." after a scan had ended.
- Fixed: `/talod reset` erased your logged Auction House prices; they are kept now (data, not settings).
- Lists everywhere: a scrollbar on every list that does not fit (drag the thumb or click the track; the
  wheel still works). The long lists also get a search box (any text in a row, colors ignored) and a time
  range (All time / Last hour / Today / Last 7 days / Last 30 days, with a dropdown), with "N of M shown":
  fishing casts, encounters, sessions and spots; Market prices (time), sell, crafting, deals and
  sell-through; Economy transactions, auctions and trades (search: they have their own range); gear
  snapshots, ledger (an entry and its lines filter together) and sources; skills and their history; the
  crafting log. Section headers stay only above rows that match.
- Fixed: prices from Auctionator showed "1 min ago" all day. Auctionator only keeps the day of its scan, which
  was read as "right now"; it also made Auctionator's price win over your own, fresher look from earlier that
  day. Auctionator prices now read "Auctionator, today" / "yesterday" / "3 days ago", and your own look wins
  unless Auctionator's scan is from a later day.
- The fishing HUD looks like the Enemies nearby panel: title bar (cast seconds, zone) with buttons for the
  fishing window and settings and a lock, a thin bar that fills as your cast runs, one row each for session,
  value, skill, lure, bags and enemies (gold accent when something needs you), and the danger here in the
  footer. It uses the panel's Size setting. Drop it next to the Enemies nearby panel (below, above or beside),
  or drop the panel next to it, and they snap together; docked, it moves with the panel. Drag it away to undock.
- Every "click to cycle" button (the ones ending in `>`: map, show, sort, skill, character, scope,
  profession, range, and the cycle settings) has a small arrow on its right that opens all choices as
  a dropdown list (current one marked, scrolls when long). Clicking the rest of the button still cycles.
- Fishing settings after a crash: logout puts sound and auto loot back, but a crash skips logout. Your
  usual settings are now kept from your last clean session; if you log in with the fishing settings
  still on and nothing to put back, TALOD asks whether to restore your usual ones (it never
  changes them without asking, in case you chose those values yourself).
- What sells and what doesn't (one rule for the Market window, the profession planner and fishing):
  - Your own auctions (every character, closed by the auction letters) give each item a sell rate:
    sold out of ended. Recent auctions count more: each counts half as much every 14 days.
  - Value = Auction House price after the cut × your sell rate (once 2 have ended), against the
    vendor price. An item that keeps expiring drops to the vendor price by itself. Soulbound and grey
    items count at the vendor price only. Fishing flags catches never seen on the AH (their value is the
    vendor's, likely too low).
  - Item tooltips: "% likely to sell" with sells well / sometimes / hard to sell, how many sold, the
    last 30 days, and when it last sold and last went unsold ("may be out of date" when nothing ended in
    30 days).
  - Market window: new **Sell-through** tab (every item you posted, worst sellers first, unsold count and
    deposits lost); the Sell tab marks "hard to sell" and totals use the sell rate; item detail shows
    your sell rate.
- Auction House helper: a panel next to the Auction House window (or `/talod ah`).
  1. Full scan: one click asks for every auction at once and logs the lowest price, the auctions
     and the units of every item (the server allows one every 15 minutes; the button counts down).
  2. Search list: the items you need prices for (your profession plan's materials, what you make
     on the way and the products; your bags; your crafting products and materials; prices over a
     day old: pick with the chips). Each click searches the next one and shows the result; items
     seen in the last 30 minutes are skipped. Bind it to a key with a macro:
     `/click TALODAHNextButton`, then press that key at the Auction House.
- Auction House prices first everywhere:
  - The planner uses your AH price for a material a vendor sells when the AH is cheaper.
  - Item tooltips: your AH price, how old, the auctions and units listed and the usual price.
  - Enhance tab: the price of every reagent, the total material cost of each option, and what
    buying the item (armor kits, spikes, ...) would cost.
  - Market: a posting price (1c under the lowest at your last look), also in the Sell tooltips.
  - Economy: loot entries show what the items are worth on the AH.
  Settings: Character > Skills > Auction prices.
- Profession plan with Auction House data:
  - "Resale: on" (default): what a recipe's product sells for (AH after the cut, or a vendor,
    whichever is more) lowers its cost when the plan picks recipes, so recipes whose products
    sell win. "You end up with" lists the leftover products and their value; the summary shows
    the cost after selling them.
  - Shopping list: how many were listed at your last look ("212 listed", red when fewer than you
    need), and materials never seen on the AH in their own group ("look them up").
  - Steps: what each product sells for; "Make" lines say what buying it instead would cost.
- Market window (`/talod price`, or Alt + click the minimap button):
  - Prices: every item you have seen on the Auction House, searchable and sortable (newest look,
    name, price, most under its usual price, supply). Per item: the lowest price now and how old
    it is, the auctions and units listed, its usual price (the average of your looks) with the
    lowest and highest, the trend of price and supply, what it nets after the 5% cut against a
    vendor, your own sales of it, Auctionator's and Wowhead's prices, the recipes that make it
    (with profit) or use it, and every look you took.
  - Sell: everything in your bags, sorted into Auction House (worth more there after the cut),
    vendor, and "check the AH" (not seen yet), with totals.
  - Crafting: the recipes of your professions you can make now, materials against what the
    product sells for, best profit first (all you can make, or only recipes you know).
  - Deals: items listed at 80% or less of their usual price (3+ looks), with the gain per unit if
    resold at the usual price.
  `/talod price linen` opens it searching for Linen and lists the matches in chat.
- Auction prices: everything the Auction House shows you (searches, browsing, an item's
  listings) is logged with the lowest buyout per unit and when you saw it, per realm and faction.
  The profession planner, its shopping list and the crafting log use these instead of estimates:
  vendor price first, then the Auction House as you last saw it (green: today, gold: this week),
  then Auctionator's price if it is installed and you have not seen the item, and only then
  Wowhead's average (grey). Hover a material for the price, its source and its age.
  Each look also records the auctions and units listed. Setting: Character > Skills
  > Auction prices.
- Minimap button (the TALOD icon on the minimap's edge): left-click the character window,
  Shift + left-click the economy window, Ctrl + left-click shows / hides the Enemies nearby panel,
  right-click the settings; drag it around the minimap. Works with round and square minimaps, and
  minimap button bars (EllesmereUI) pick it up. Settings: General > Panel > Minimap button, or
  `/talod minimap`.

- Economy window (`/talod economy`, or the coin button on the Enemies nearby panel): money for your
  whole account, or one character (button top right), over today / 7 / 30 days / all.
  - Overview: gold now (all characters; hover for each), today, the range, this session with gold
    per hour, best income and biggest cost; gold over time (hover a day); by source and per day.
  - Transactions: every change of your gold with what you were doing (vendor sales and purchases,
    repairs, loot merged per zone, quest rewards, trades, mail, auction house, training, flights,
    transfers), filterable by kind.
  - Auctions: every listing from posting ("Listed Copper Bar x20 · buyout 1g 20s · bid 1g · 24 h ·
    deposit 58c") to its end: sold (what you received and the profit after the deposit), expired or
    cancelled, from the auction letters. Bids and buyouts are named.
  - Trades: with whom and what went each way.
  - Mail and trades between your own characters are transfers: not income or spending for the
    account, but they count when you look at one character.
  - Fixed: posting an auction right after using the mailbox was recorded as "mail" (the mailbox was
    still seen as open). Only one NPC window counts at a time now, the newest wins, and the newer
    engine's interaction events are used too. Settings: Character > Economy.
- Character > Professions (`/talod plan`, or `/talod plan tailoring 225`): a leveling plan for any
  crafting profession, First Aid or Cooking, from your skill to the target you pick. Steps in order:
  which recipe to make from skill A to B and about how many (the game's skill-up chances: yellow
  and green recipes need more crafts), what to make first (bolts, bars), and when and where to
  train the next rank (with the level it needs). Next to it the shopping list: every material with
  how many you need, have (bags and bank) and must buy, with an estimated cost (vendor price or
  Wowhead's auction average), plus the tools. Recipes that need a pattern are marked (vendor price
  or "drop"); switch to "trainer recipes only", or right-click a step to never use that recipe.
  Recipes you know are read when you open your profession window.
  Data: Wowhead Classic, generated by `tools/gen_professions.py` (re-run it to pull updates).
  The plan starts at your current rank (green "from 60"; red when the game has not told us your
  rank yet). If it is out of date, set the start with - / + (click it to go back to your rank), or
  `/talod plan tailoring 60-150`. Your trained maximum decides where the training steps go.
  Each step is a to-do list in order: "Get 7 x Light Hide" (what to buy or gather, with the cost),
  a check mark for what you already have (in your bags, or made by an earlier step), "Make 27 x
  Light Leather" for anything you have to make first (with its own materials above it), then the
  craft itself.
  Click a step (or a Make line) to craft it: with your profession window open, it starts
  that many, as the window's Create button would (fewer if you lack materials). Enchants that go on
  an item are one per click.
- Character > Crafting (`/talod crafts`): a log of everything you craft, from any window: "39 x Light
  Armor Kit · Leatherworking 12 -> 45 +33", with when, where, your level, the materials used and
  their estimated value (hover). Repeats of one recipe are one entry. Left: totals per profession
  and recipe (crafts, skill gained) for all time, the last 7 days or today; click a recipe to see
  only its entries. Settings: Character > Skills > Crafting log.
- Fixed: the profession plan did not count materials in the reagent bag (e.g. Salt), so it told
  you to buy them again. It uses the game's own count again (bags, reagent bag and bank).
- Fixed: the Skills tab was empty on WoW Forever ("This client does not give addons the skill
  lines"). It now reads the newer skill list (`C_SkillInfo`): weapon skills, defense, professions
  and secondary skills, as on Classic Era. If a client has no skill list at all, it falls back to
  your professions plus defense and the skill of the weapons you hold (from the character stats).
  Opening a profession window also updates that profession's rank.
- Character > Enhance (`/talod enhance`, or click a slot on the Gear tab): what you can put on each
  piece of gear: enchants, armor kits, shield spikes, counterweights, spurs and scopes (temporary
  stones and oils on request). For each: the effect, the profession and skill it takes (green: you
  can; yellow: your skill is too low), where the recipe is learned and its cost, the tool, every
  reagent with how many you have (bags and bank), and how each reagent is made or found (hover for
  the full tree, e.g. Iron Shield Spike <- Iron Bar <- Mining). Only options that fit the item
  (shield, two-hander, bow / gun, item level, your level) are shown unless you ask for everything.
  Data: 166 enhancements from Wowhead Classic, generated by `tools/gen_enhancements.py`.
  Profession filters above the options (with counts for the slot): click to show / hide a
  profession, right-click for only that one, "Mine" for the professions you have. Remembered.

- Gear snapshots now also keep what is behind the numbers: level, talents, passive spells (talent
  effects, racials and other bonuses), shapeshift form or stance, temporary weapon enchants and the
  buffs that were active. Comparing two snapshots shows these side by side and warns when they
  differ ("Different conditions: Talents 3/0/0 vs 2/0/0, Buffs differ"). Talent changes and new
  passive spells get their own ledger entries with what changed and the measured stat difference;
  gear changes say when talents, form, weapon enchants, buffs or level changed at the same time.
  `/talod probe` reports which talent APIs this client has and lists anything it calls "legacy".
- Fixed: a level-up from a kill (or any gear or talent change in combat) saved a snapshot with almost
  no stats, because WoW Forever hides your own stats from addons in combat, and the "before" state
  was overwritten with those hidden values. Changes made in combat are now queued and measured as
  soon as combat ends; "before" is only refreshed out of combat. A snapshot that was saved with
  hidden stats is marked "stats hidden" and filled in automatically the next time your stats can be
  read at the same level in the same gear; its ledger entry is recomputed.
- Character > Progress opens on an overview of every stat: one tile each with the value now, the
  change since your first snapshot, the share from gear and a trend line, grouped like the character
  sheet. Click a tile for its chart. Lists in the character window no longer show a single row when
  the window is opened before the game has sized it.
- Character > Progress chart: pick a stat from a list (with its current value and change since your
  first snapshot) instead of cycling a button; a line chart of every snapshot (or one point per
  level), with a second line for the part that comes from gear; markers under each point (G gear,
  L level, T talents, M manual); hover anywhere for a crosshair on the nearest snapshot and what
  changed there. The character and settings windows are fully opaque.
- The probe and error-log window (`/talod probe`, `/talod errors`) uses the same style.
- Settings have their own window in the same style (`/talod`, the panel's settings button, or
  Options > AddOns > TALOD, which now opens it): sections on the left, sub-tabs on top, flat
  checkboxes, sliders and buttons. It also opens in combat. All settings are unchanged.
- One look across the addon: the Enemies nearby panel, the PvP flag indicator and the character
  window share flat panels, buttons, tabs and list rows. The panel gets striped rows, framed class
  icons, a colored edge for kill-on-sight / avoid / vanished / hidden-hostility rows, a footer line,
  and title-bar buttons for settings, the character window and the lock (unlocked = orange border).
- Character window (`/talod char`): the gear window grew into one window for your character, with a
  Skills tab next to Gear, Ledger, Progress and Sources. Settings: one "Character" tab with Gear and
  Skills pages.
- Skills tracking (`/talod skills`): professions, secondary skills, weapon skills and defense. Each
  skill-up is logged with date, zone and your level (merged while you keep raising one skill in one
  zone), plus training, new skills and dropped ones. Shows rank bars, points gained in the last 7
  days and each skill's history. Collapsed categories in your Skills tab are not read (expand them to
  track those skills).

- Gear ledger (`/talod gear`, new Gear tab): snapshots of everything you wear and your character stats,
  taken when your gear changes, on level-up and when you ask (with a name like "PvP set"). The ledger
  shows each change with what it did: your stats measured right before and after, and the items'
  tooltip stats; a buff that changed during the swap is flagged. Level-ups get their own entries,
  so gear and leveling stay apart. New gear is noted with where it came from (loot, quest reward,
  vendor with the price, mail, trade, crafting, auction house). The window has four views:
  Snapshots (what you wore, compared with any other snapshot), Ledger, Progress (one stat by level,
  with how much came from gear) and Sources. Per character; alts are kept.

- Census: logs every player you see, enemies and allies, for heat maps of where players of each
  class, level and faction travel. A point is where *you* stood when you saw them (within nameplate
  range) plus their distance bracket, class, race, level, guild and the time; party members are
  logged at their own position. Recent points are capped (30 000 by default, about 2–3 MB) and a
  compact all-time summary is kept forever. Allies in capital cities are only counted. Settings:
  the new Census tab (includes a button for friendly nameplates, needed to see allies); `/talod census`.
- `tools/census_viewer.py` turns your saved data into an HTML page of heat maps with filters for
  faction, enemies or allies, class, level, time of day and date. Data is saved on logout or `/reload`.
- Enemies nearby panel: a second line under each enemy in view with health in hit points, a power
  bar, tags (targeting you, PvP flagged, casting, in combat) and their buffs and debuffs. Big
  cooldowns and crowd control are shown first and highlighted. Hover a row for all of it in words,
  plus honor rank. Settings: General > Panel > Enemy details.
- Fixed: players of your own faction could show up in the Enemies nearby list (as `?`) when the
  game hid whether they were hostile, most often in combat. Your faction, your group and friendly
  players are now filtered out, and anyone already listed is dropped as soon as they read as
  allies. Duel opponents and players in free-for-all areas (Gurubashi Arena) are still listed.

### Under the hood: version tracking

- The version now goes up with every update. `version.json` keeps the version and its history;
  `python tools/version.py bump` writes it to the TOC (what the game shows) and stamps this changelog.
  `tests/run.py` and the release build fail when they disagree.

## 0.1.0 — first build (untested in game)

New addon: restart World of Warcraft (not just `/reload`) the first time you install it.

- Enemy spotted alerts (nameplate, target, mouseover), loud for KoS, chosen classes, skulls and
  higher levels.
- Enemies nearby panel with distance brackets, threat sorting, hover details and click to target.
- Nameplate badges and a target readout with your key spells in range.
- Hardcore safety: PvP flag indicator, "this would flag you" target warnings, contested-zone banner.
- Journal: sightings, kill-on-sight and avoid lists, notes, outcomes.
- Optional vanished-stealther alert.
- `/talod probe` reports what your client lets addons read about enemy players.
