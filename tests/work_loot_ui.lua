-- The work gate's ceilings (tests/scenarios_loot_ui.lua, loot_ui_work_large and
-- loot_ui_work_real_login): counts of 100 Lua instructions on the large save, Forever. The runs are
-- pinned (the date and hour, time() moving with the frames, the random stream seeded, the
-- instruction clock): repeated runs differ by at most one count (the hook's step on each thread).
-- Measured 2026-11-12 after the 0.34.5 merge, with the large save in a guild of real size (434 members, a
-- cold index of 2,290 recruits: the Guild page's warm-up, warm:8, has its real work); before that, an earlier set
-- (the highest of three runs;
-- a full collection every 25 frames in these runs, not by heap growth). WorkCheck allows 0.5% + 2
-- counts over a ceiling; a regression of a few percent fails. Raised only on purpose, with the reason
-- beside the figure.
-- 0.35.0 item clicks (an item of a Journal place selected without drawing the drops again, the
-- pane's sources drawn near the view only, the crafted index in the warm-up): journal-instance
-- 1505 -> 1525, razorfen-downs 1540 -> 1569, item-pane 1405 -> 1432, for-you-all-upgrades 1474 -> 1492
-- (the row keys and pooled-row lookups of a redraw); uldaman 1605 -> 1550 and login 1598 -> 1505 fell.
return {
    -- Re-measured 2026-12-13 on the port onto alpha (D-1653): alpha's test mock (tests/wowmock.lua: tooltip
    -- lines, MOCK.Reveal, stale rects) runs more Lua per widget call, so every screen counts more for the
    -- same addon work (with the integration branch's mock the port ran within the old ceilings except the
    -- lines below). Real changes: warm:11 (+680) is the simulator's data table, built on first use since
    -- D-1642 (one table constructor, no pause inside; was at login); login (+543) is alpha's own login
    -- work; guild:realm, guild:roster and economy:pack are alpha's jobs, first counted here.
    frames = {
        ["bis-gear"] = 1515,
        ["bis-planner"] = 934, -- +15 (D-2027, Loot goals 0.48.0): the Goal button on the filter bar, its text from the goal and "Played as"
        ["bis-sheet"] = 1404, -- +24 (D-2027, Loot goals 0.48.0): the Goal button made and labelled on first open
        ["for-you-all-upgrades"] = 1592, -- +18: crafted source rows made per item (the index keeps ids); +19 (D-2027, Loot goals 0.48.0): each row's goal read and second-goal check
        ["for-you-overview"] = 581, -- +6 after alpha 0.44.0 (D-1659): the rail with the End of day page; +20 (D-2027, Loot goals 0.48.0): the title bar's Goal button
        -- Not a frame as it fell: the bound WorkFrames (bySlice) builds from pieces that do not move with how
        -- the job's steps line up (the slice budget 1200 + the longest Gear step + the scheduler's own work +
        -- the rest of the frame, the periodic tick left out). Measured 1244 (the Ledger view: 1200 + 30 + 6 + 8),
        -- the same with the harness shifted and fixture items added; the ceiling holds 26 counts (2%) over it.
        -- As it fell, the worst frame was 1213-1475 for the same code (1279 was one of those).
        ["gear"] = 1270,
        -- Beside it (WorkFrames, bySlice). The largest call of the addon's periodic tick in the section
        -- (Main's OnUpdate, every 0.25 s; left out of the figure, and not taken off the slice's budget):
        -- 118-211 over the runs above, as the clock falls on the modules' own periods. A full tick (Census
        -- starting its pass 75 + Navigation 92 + Panel 47 + Groups 24 + the rest) is 296-298: on alpha be35e796
        -- it falls outside the three views, but with the frames before them shifted by 4, 8 or 11 it lands in
        -- the Progress or Ledger view (297-298), and 0.47.0 lands it there as run (D-2007). 317 holds 19 over
        -- that. A frame as it fell is within gear + gear:tick.
        ["gear:tick"] = 317,
        -- The scheduler's largest turn without a slice (the Ledger's redraw of what landed): 381-382.
        ["gear:redraw"] = 477,
        -- The scheduler's own work beside a slice + the rest of the frame: 13-15 (the parts of gear besides
        -- the budget and the longest step).
        ["gear:extra"] = 23,
        ["item-pane"] = 1538, -- +27: sources drawn near the view (Lazy entries), pooled-row lookups; +4: the answer stamp read for each drawn drop row
        ["job"] = 1645,
        ["journal-grid"] = 1484,
        ["journal-instance"] = 1546, -- +20: drop rows' signatures, the drops key, pooled-row lookups; +3: the answer stamp read for each drawn drop row; +18 (D-2027, Loot goals 0.48.0): the goal read per drawn row
        ["journal-instance-razorfen-downs"] = 1575, -- +29: as journal-instance; +6: the answer stamp read for each drawn drop row
        ["journal-instance-uldaman"] = 1556, -- +6: the answer stamp read for each drawn drop row
        ["login"] = 2252, -- +204 with alpha 0.43.1 (Economy steps 3-6, D-1657): reverting either its core or its UI files
        -- alone brings it back to 2048, so it is their joined login work; the Loot code is unchanged
        ["open-world"] = 1609, -- +6: the answer stamp read for each drawn drop row; +10 (0.55.0): the strings loaded with Leveling move this frame (an unused table of three strings on 0.54.3 does the same), no new work in it
        ["search-results"] = 1306,
        ["wishlist"] = 296, -- +14 (D-2027, Loot goals 0.48.0): the goal read per drawn row
    },
    stretch = {
        ["economy:pack"] = 2,
        ["gear:pack"] = 3,
        ["job:desk:summary"] = 18,
        ["job:gear:snapshots"] = 21,
        ["job:lootBest"] = 170,
        ["job:lootUpgrades:all:all"] = 487,
        ["job:lootui:quests"] = 46,
        ["job:lootui:search"] = 56,
        ["job:lootui:upgrades"] = 276,
        ["list:gear:ledger"] = 30,
        ["memo:lootui:groupsSeen"] = 10,
        ["prebuild:2"] = 563,
        ["prebuild:3"] = 555, -- +7 after alpha 0.44.0 (D-1659): as for-you-overview
        ["prebuild:4"] = 823,
        ["prebuild:6"] = 378,
        ["prebuild:8"] = 1131,
        -- +5 after the Loot merge (2026-12-13, D-1648): one Sim.Fingerprint, no pause inside it (a pause
        -- there would let a gear change land between the setup read and the cache write). Its own
        -- branches measured it at 132 (sim-core's setup) and 131 (gains-ui's read probe and skill
        -- record); together 134. About 0.2 ms.
        ["sim:fingerprint"] = 134,
        ["warm:11"] = 1167,
        ["warm:2"] = 13,
        ["warm:3"] = 81,
        ["warm:4"] = 316,
        ["warm:6"] = 13,
        ["warm:8"] = 668,
        ["guild:realm:Fixture Guild-Mockrealm"] = 149,
    },
    -- The simulator's job (loot_ui_work_sim): Run my gains with For you open, then the top items it
    -- queues, on the mock warrior (a 2H sword, two rings). Measured 2026-11-16. "sim" (bySlice): the
    -- slice budget 1200 (2 ms, the default pace) + the longest step 220 (All upgrades' walk) + the
    -- scheduler 178, + the rest of the frame 757; as it fell the worst frame was 1372. The simulator's
    -- own job pauses every 121 counts at most (a fight's 16 events, a setup's piece).
    sim = {
        frames = {
            ["sim"] = 2425, -- +25 (D-2027, Loot goals 0.48.0): the "Played as" pin read with every run's options, the goal with every gain
            ["sim:extra"] = 1066, -- +26 (D-2027, Loot goals 0.48.0): the same reads in the redraw after each run
            ["sim:redraw"] = 1,
            ["sim:tick"] = 230,   -- highest of 4 runs on the port (217-222); +4 with the data build waiting for a slice with room (D-1903); +4 (0.55.0): moved by the strings loaded with Leveling, as open-world
        },
        stretch = {
            ["job:desk:summary"] = 13,
            ["job:lootBest"] = 168,
            ["job:lootUpgrades:all:all"] = 220,
            ["lootGainsTop"] = 127,
            ["memo:clean:guildEvents"] = 3,
            ["memo:clean:priceHistory"] = 3,
            ["memo:clean:priceUnseen"] = 3,
            ["memo:clean:recruitText"] = 3,
            ["memo:clean:setAside"] = 3,
            ["prices:order"] = 1,
            ["sim"] = 121,
        },
    },
    -- The login on the real-shaped save (the data there at ADDON_LOADED, the newest records tables).
    -- A Best in Slot search on the large save (loot_ui_work_bis_search): its worst frame and each
    -- of its jobs' longest stretch between two pause points.
    -- Measured 2026-11-16 (short 10, full 30, one round): bis-search 1506, sim 118, lootbis 372.
    bisSearch = {
        frames = { ["bis-search"] = 1506 },
        stretch = { ["sim"] = 118, ["lootbis"] = 372 },
    },
    real = {
        frames = {
            ["rlogin"] = 2722,
        },
        stretch = {
            ["economy:pack"] = 241,
            ["gear:pack"] = 67,
            ["job:desk:summary"] = 18,
            ["prebuild:2"] = 494,
            ["prebuild:3"] = 486, -- +5 after alpha 0.44.0 (D-1659): a window prebuilt with the End of day page in its rail
            ["prebuild:4"] = 695,
            ["prebuild:6"] = 330,
            ["prebuild:8"] = 990,
            ["warm:11"] = 1166,
            ["warm:2"] = 15,
            ["warm:3"] = 80,
            ["warm:4"] = 284,
            ["warm:6"] = 12,
            ["warm:8"] = 668,
            ["guild:realm:Fixture Guild-Mockrealm"] = 150,
            ["guild:roster"] = 1941,
        },
    },
}
