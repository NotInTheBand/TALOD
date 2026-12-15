-- Allocation ceilings of the Loot page (tests/scenarios_loot_ui.lua): every byte the addon allocates
-- in each measured step, in bytes (KB = bytes / 1024), at the fixed date and time the scenarios pin
-- (2026-11-11 12:00), with the setup on a clock of Lua instructions. The gates measure allocation, not
-- retention: what a step creates counts whether or not it is still held afterwards.
-- How it is measured: the collector is stopped from before the boot and stays stopped for the whole
-- run; it collects in full only at fixed points (before each measured step, and every 25 frames of a
-- warm-up), and a full collection does not start it again. After each collection the concatenation
-- buffer is set to one fixed size and the Lua stack is grown again to a fixed depth (300 calls, outside
-- the measured window): a full collection shrinks both, and their regrowth would otherwise land in
-- whichever step first needed it, which followed the folder's path and the order of addresses. So extra
-- call depth costs 0 B in these gates up to that pre-grown depth, and the figures are byte-identical
-- over runs, under load and from any folder (the working tree and a git-archive copy at a deeper path
-- give the same bytes on every line). Lua's string table is grown before the run (StrtGrow in the test file:
-- just over half full at 2^18 buckets, the same from any start), so no step carries its doubling, which landed in
-- whichever step made the string that crossed its edge (+512 KB there) and moved with a few strings more anywhere;
-- the run fails if the table resized while it was measured.
-- The exact figures, no margin: a change that makes more garbage fails, and a figure is raised only on
-- purpose. Steps: see STEPS in the test file. Read only after a run (see ALLOC there).
return {
    -- Re-measured 2026-12-13 for the Loot update on alpha 0.41 (D-1652). Alpha's newer handlers of the
    -- events every view shares allocate a fixed amount more per event on every view (chat +648 B, loot
    -- +648 B, bag +384 B, equip +170..232 B), and its item tooltip sections more per hover (+3.4 KB:
    -- the row-tooltip wrap and the tooltip's own lines since 0.36); the Loot steps' own figures
    -- (open, s1-s6, top, refresh) are the same or lower, except Best in Slot's Planner open +1.9 KB
    -- and Your gear open +0.3 KB (drawn through alpha's newer Style and list code; not traced further).
    -- Then raised to the PC's --check figures where they were higher (61b4cbd9, D-1656): 15 figures by
    -- 12-35 B (one short string each; the PC runs the built package, the cloud the working tree).
    -- Raised again after alpha 0.44.0 (the settings tour) was merged in (D-1659): 90 figures, most by 296 B per
    -- shared event, opens +0.6..4.3 KB (For you, Open world, the item pane the most): Guild > End of day became a page of its own, so the
    -- rail and the page status walk one page more (with 0.43.2's Navigation.lua all but one pass). Loot code unchanged.
    -- Then the PC's built-package figures where higher (9abbc00, D-1902): 11 figures by 11-35 B, as D-1656.
    -- small fixture, Release B
    B = {
        -- equip, and Best in Slot's open / refresh: +1280 B per simulator setup: Forever's hunter has 18 talent keys (the live
        -- tree's Lone Wolf, Rapid Killing, Resourcefulness), so the talent rank and value tables grow past 16 slots.
        -- equip, and Best in Slot's open / refresh: +135 B per run for the notes' line naming the talent values taken
        -- from the client's curves (Sim.NoteCurveTalents).
        -- equip, and Best in Slot's open / refresh: +14 B per setup for the derived cost's label naming its base mana's
        -- source (game / table).
        ["for-you-overview"] = { open = 251534, s1 = 696, s2 = 696, s3 = 696, s4 = 696, s5 = 696, s6 = 696, top = 696, refresh = 22713, sort = 0, hover = 4054, chat = 6995, loot = 18538, bag = 15687, equip = 47517 },
        ["for-you-all-upgrades"] = { open = 2324790, s1 = 94429, s2 = 65134, s3 = 64090, s4 = 65867, s5 = 55249, s6 = 64881, top = 163730, refresh = 161345, sort = 0, hover = 63799, chat = 6255, loot = 6547, bag = 8479, equip = 46272 }, -- open: crafted source rows are made per item (the crafted index keeps ids only)
        ["journal-grid"] = { open = 307826, s1 = 77622, s2 = 960, s3 = 600, s4 = 600, s5 = 344, s6 = 344, top = 34427, refresh = 71341, sort = 0, hover = 6278, chat = 9688, loot = 6563, bag = 8514, equip = 42367 },
        ["journal-instance"] = { open = 395232, s1 = 1296, s2 = 1144, s3 = 888, s4 = 888, s5 = 888, s6 = 888, top = 11592, refresh = 158704, sort = 152, hover = 86046, chat = 9517, loot = 8549, bag = 12192, equip = 44743 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows)
        ["journal-instance-uldaman"] = { open = 418805, s1 = 85090, s2 = 56808, s3 = 1760, s4 = 1896, s5 = 1200, s6 = 888, top = 83387, refresh = 215940, sort = 152, hover = 58330, chat = 6303, loot = 6595, bag = 8479, equip = 44992 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows); hover: the pointer rests on other place tiles (the place list is not drawn again on a data change)
        ["journal-instance-razorfen-downs"] = { open = 360944, s1 = 36194, s2 = 1728, s3 = 1576, s4 = 1160, s5 = 952, s6 = 952, top = 56966, refresh = 216828, sort = 152, hover = 3229, chat = 9691, loot = 6531, bag = 8479, equip = 42402 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows)
        ["open-world"] = { open = 458755, s1 = 115114, s2 = 71602, s3 = 56279, s4 = 35698, s5 = 77548, s6 = 38837, top = 101552, refresh = 243753, sort = 0, hover = 2156, chat = 12564, loot = 7419, bag = 12504, equip = 41608 }, -- s1-s6: a pooled frame keeps what it was filled with (rows put back unfilled)
        ["wishlist"] = { open = 760272, s1 = 94820, s2 = 70294, s3 = 55897, s4 = 77889, s5 = 64983, s6 = 65410, top = 151589, refresh = 500109, sort = 0, hover = 3377, chat = 6239, loot = 6531, bag = 8514, equip = 44992 },
        ["search-results"] = { open = 2812379, s1 = 0, s2 = 0, s3 = 0, s4 = 0, s5 = 0, s6 = 0, top = 0, refresh = 104423, sort = 14226, hover = 1464, chat = 9819, loot = 6659, bag = 9271, equip = 41610 }, -- open: 524,288 less since the string table is grown before the run (it doubled in this step)
        ["item-pane"] = { open = 358980, s1 = 1056, s2 = 1096, s3 = 888, s4 = 888, s5 = 888, s6 = 888, top = 11592, refresh = 115916, sort = 152, hover = 3173, chat = 8257, loot = 7435, bag = 11896, equip = 41575 },
        ["bis-sheet"] = { open = 264804, s1 = 216, s2 = 216, s3 = 216, s4 = 216, s5 = 216, s6 = 216, top = 216, refresh = 58356, sort = 0, hover = 11894, chat = 6911, loot = 7203, bag = 9186, equip = 102622 }, -- open/refresh/equip: Best in Slot reads each item's sources; crafted source rows are made per item
        ["bis-gear"] = { open = 187323, s1 = 216, s2 = 216, s3 = 216, s4 = 216, s5 = 216, s6 = 216, top = 216, refresh = 119586, sort = 0, hover = 11860, chat = 10328, loot = 7995, bag = 9151, equip = 160179 }, -- open/refresh/equip: as bis-sheet
        ["bis-planner"] = { open = 118190, s1 = 216, s2 = 216, s3 = 216, s4 = 216, s5 = 216, s6 = 216, top = 216, refresh = 60018, sort = 0, hover = 11860, chat = 7207, loot = 7811, bag = 12568, equip = 100867 }, -- open/refresh/equip: as bis-sheet
    },
    -- small fixture, Release A (no simulator)
    A = {
        ["for-you-overview"] = { open = 339596, s1 = 824, s2 = 824, s3 = 824, s4 = 824, s5 = 824, s6 = 824, top = 824, refresh = 55628, sort = 0, hover = 39406, chat = 6995, loot = 18538, bag = 15687, equip = 14152 },
        ["for-you-all-upgrades"] = { open = 2302288, s1 = 91691, s2 = 62396, s3 = 61032, s4 = 61529, s5 = 54799, s6 = 61823, top = 155427, refresh = 153057, sort = 0, hover = 51534, chat = 6255, loot = 6547, bag = 8479, equip = 12552 }, -- open: crafted source rows are made per item (the crafted index keeps ids only)
        ["journal-grid"] = { open = 307564, s1 = 77622, s2 = 960, s3 = 600, s4 = 600, s5 = 344, s6 = 344, top = 34427, refresh = 71019, sort = 0, hover = 6278, chat = 9688, loot = 6563, bag = 8479, equip = 8807 },
        ["journal-instance"] = { open = 386896, s1 = 1296, s2 = 1144, s3 = 888, s4 = 888, s5 = 888, s6 = 888, top = 9830, refresh = 150368, sort = 152, hover = 86046, chat = 9517, loot = 8549, bag = 12192, equip = 11183 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows)
        ["journal-instance-uldaman"] = { open = 403781, s1 = 81264, s2 = 52566, s3 = 1760, s4 = 1896, s5 = 1200, s6 = 888, top = 74713, refresh = 201556, sort = 152, hover = 58330, chat = 6303, loot = 6630, bag = 8479, equip = 11432 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows); hover: the pointer rests on other place tiles (the place list is not drawn again on a data change)
        ["journal-instance-razorfen-downs"] = { open = 344797, s1 = 34432, s2 = 1728, s3 = 1576, s4 = 1160, s5 = 952, s6 = 952, top = 48292, refresh = 200716, sort = 152, hover = 3229, chat = 9656, loot = 6531, bag = 8479, equip = 8807 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows)
        ["open-world"] = { open = 454422, s1 = 112920, s2 = 68976, s3 = 54085, s4 = 33936, s5 = 75354, s6 = 37507, top = 97198, refresh = 239271, sort = 0, hover = 2156, chat = 12599, loot = 7419, bag = 12504, equip = 8015 }, -- s1-s6: a pooled frame keeps what it was filled with (rows put back unfilled)
        ["wishlist"] = { open = 751164, s1 = 91762, s2 = 67236, s3 = 53271, s4 = 75263, s5 = 61925, s6 = 62352, top = 144211, refresh = 3381, sort = 0, hover = 2517, chat = 6274, loot = 6531, bag = 8479, equip = 11467 },
        ["search-results"] = { open = 2800593, s1 = 0, s2 = 0, s3 = 0, s4 = 0, s5 = 0, s6 = 0, top = 0, refresh = 100373, sort = 14226, hover = 1464, chat = 9784, loot = 6694, bag = 9271, equip = 8015 },
        ["item-pane"] = { open = 342634, s1 = 1056, s2 = 1096, s3 = 888, s4 = 888, s5 = 888, s6 = 888, top = 9830, refresh = 107732, sort = 152, hover = 3173, chat = 8257, loot = 7435, bag = 11896, equip = 8015 },
    },
    -- the large save (tests/fixture_save.lua), Release B
    LB = {
        ["for-you-overview"] = { open = 320935, s1 = 696, s2 = 696, s3 = 696, s4 = 696, s5 = 696, s6 = 696, top = 696, refresh = 23008, sort = 0, hover = 4054, chat = 11683, loot = 10233, bag = 9750, equip = 48153 },
        ["for-you-all-upgrades"] = { open = 8441042, s1 = 95797, s2 = 65912, s3 = 66574, s4 = 67707, s5 = 56119, s6 = 64557, top = 165658, refresh = 164193, sort = 0, hover = 64285, chat = 7526, loot = 11235, bag = 9750, equip = 49431 }, -- open: crafted source rows are made per item (the crafted index keeps ids only)
        ["journal-grid"] = { open = 322974, s1 = 48967, s2 = 960, s3 = 856, s4 = 472, s5 = 472, s6 = 472, top = 32433, refresh = 73653, sort = 0, hover = 2147, chat = 7542, loot = 7834, bag = 13202, equip = 51076 },
        ["journal-instance"] = { open = 406825, s1 = 1296, s2 = 1144, s3 = 888, s4 = 888, s5 = 888, s6 = 888, top = 11693, refresh = 160354, sort = 152, hover = 87266, chat = 12058, loot = 8098, bag = 9750, equip = 50678 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows)
        ["journal-instance-uldaman"] = { open = 431971, s1 = 89097, s2 = 56981, s3 = 1760, s4 = 1896, s5 = 1200, s6 = 888, top = 88334, refresh = 222557, sort = 152, hover = 57817, chat = 7638, loot = 11283, bag = 9750, equip = 48118 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows); hover: the pointer rests on other place tiles (the place list is not drawn again on a data change)
        ["journal-instance-razorfen-downs"] = { open = 394791, s1 = 38126, s2 = 1728, s3 = 1576, s4 = 1160, s5 = 952, s6 = 952, top = 58510, refresh = 223019, sort = 152, hover = 3229, chat = 7545, loot = 7802, bag = 14693, equip = 52383 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows)
        ["open-world"] = { open = 748624, s1 = 116620, s2 = 81972, s3 = 81428, s4 = 64477, s5 = 94826, s6 = 39998, top = 106250, refresh = 245530, sort = 0, hover = 2194, chat = 11519, loot = 7802, bag = 9750, equip = 48118 }, -- s1-s6: a pooled frame keeps what it was filled with (rows put back unfilled)
        ["wishlist"] = { open = 770958, s1 = 99278, s2 = 73739, s3 = 56669, s4 = 60015, s5 = 68313, s6 = 68494, top = 158385, refresh = 506425, sort = 0, hover = 3377, chat = 7510, loot = 11219, bag = 9750, equip = 48118 },
        ["search-results"] = { open = 893490, s1 = 0, s2 = 0, s3 = 0, s4 = 0, s5 = 0, s6 = 0, top = 0, refresh = 104447, sort = 14226, hover = 1464, chat = 7673, loot = 9456, bag = 13759, equip = 53075 },
        ["item-pane"] = { open = 1430797, s1 = 1056, s2 = 1096, s3 = 888, s4 = 888, s5 = 888, s6 = 888, top = 11652, refresh = 117733, sort = 152, hover = 3173, chat = 11519, loot = 7802, bag = 9750, equip = 48151 },
        ["bis-sheet"] = { open = 282365, s1 = 216, s2 = 216, s3 = 216, s4 = 216, s5 = 216, s6 = 216, top = 216, refresh = 63806, sort = 0, hover = 12023, chat = 8182, loot = 11891, bag = 10457, equip = 118310 }, -- open/refresh/equip: Best in Slot reads each item's sources; crafted source rows are made per item
        ["bis-gear"] = { open = 211800, s1 = 216, s2 = 216, s3 = 216, s4 = 216, s5 = 216, s6 = 216, top = 216, refresh = 135568, sort = 0, hover = 11989, chat = 8182, loot = 10592, bag = 14418, equip = 197038 }, -- open/refresh/equip: as bis-sheet
        ["bis-planner"] = { open = 120565, s1 = 216, s2 = 216, s3 = 216, s4 = 216, s5 = 216, s6 = 216, top = 216, refresh = 65468, sort = 0, hover = 11989, chat = 11895, loot = 8474, bag = 10422, equip = 119972 }, -- open/refresh/equip: as bis-sheet
    },
    -- the large save, Release A
    LA = {
        ["for-you-overview"] = { open = 408332, s1 = 824, s2 = 824, s3 = 824, s4 = 824, s5 = 824, s6 = 824, top = 824, refresh = 56089, sort = 0, hover = 38764, chat = 11683, loot = 10233, bag = 9750, equip = 9481 },
        ["for-you-all-upgrades"] = { open = 8420385, s1 = 93379, s2 = 62854, s3 = 63516, s4 = 64009, s5 = 55029, s6 = 61499, top = 157480, refresh = 155911, sort = 0, hover = 54205, chat = 7526, loot = 11235, bag = 9750, equip = 10406 }, -- open: crafted source rows are made per item (the crafted index keeps ids only)
        ["journal-grid"] = { open = 322652, s1 = 48967, s2 = 960, s3 = 856, s4 = 472, s5 = 472, s6 = 472, top = 32433, refresh = 73331, sort = 0, hover = 2147, chat = 7542, loot = 7834, bag = 13167, equip = 12244 },
        ["journal-instance"] = { open = 398577, s1 = 1296, s2 = 1144, s3 = 888, s4 = 888, s5 = 888, s6 = 888, top = 9931, refresh = 152018, sort = 152, hover = 87266, chat = 12058, loot = 8098, bag = 9785, equip = 11846 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows)
        ["journal-instance-uldaman"] = { open = 416316, s1 = 84311, s2 = 53059, s3 = 1760, s4 = 1896, s5 = 1200, s6 = 888, top = 79660, refresh = 208173, sort = 152, hover = 57817, chat = 7638, loot = 11318, bag = 9750, equip = 9286 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows); hover: the pointer rests on other place tiles (the place list is not drawn again on a data change)
        ["journal-instance-razorfen-downs"] = { open = 379985, s1 = 36364, s2 = 1728, s3 = 1576, s4 = 1160, s5 = 952, s6 = 952, top = 49836, refresh = 206907, sort = 152, hover = 3229, chat = 7510, loot = 7802, bag = 14693, equip = 13220 }, -- open: the drop rows' signatures and the drops key (an item click redraws only two rows)
        ["open-world"] = { open = 744075, s1 = 114426, s2 = 79346, s3 = 79234, s4 = 62715, s5 = 92632, s6 = 38668, top = 101896, refresh = 241048, sort = 0, hover = 2194, chat = 11519, loot = 7802, bag = 9750, equip = 9286 }, -- s1-s6: a pooled frame keeps what it was filled with (rows put back unfilled)
        ["wishlist"] = { open = 761878, s1 = 96220, s2 = 70681, s3 = 54043, s4 = 57389, s5 = 65255, s6 = 65436, top = 151007, refresh = 3405, sort = 0, hover = 2517, chat = 7545, loot = 11219, bag = 9750, equip = 9321 },
        ["search-results"] = { open = 885424, s1 = 0, s2 = 0, s3 = 0, s4 = 0, s5 = 0, s6 = 0, top = 0, refresh = 100397, sort = 14226, hover = 1464, chat = 7638, loot = 9491, bag = 13759, equip = 14180 },
        ["item-pane"] = { open = 1415548, s1 = 1056, s2 = 1096, s3 = 888, s4 = 888, s5 = 888, s6 = 888, top = 9890, refresh = 109549, sort = 152, hover = 3173, chat = 11519, loot = 7802, bag = 9750, equip = 9286 },
    },
    -- The warm-up after login, until idle (small fixture / large save).
    -- loot_ui_alloc_gate: the Journal grid's refresh as its run's first screen (as built).
    gate = { refresh = 88751 },
    -- +120,239 B with the Loot update on alpha 0.41 (2026-12-13, D-1652): alpha's own login work since 0.35
    -- (Overview, guild chat record, Economy, crowd alerts) in the same warm-up.
    -- +9,480 B with alpha 0.43.1 (Economy steps 3-6, D-1657): their pages' own warm-up (most of it from the
    -- Economy/Market/Professions UI files; the Loot code is unchanged).
    -- +11,962 B after alpha 0.44.0 (D-1659): the warm-up draws the rail and statuses with the End of day page.
    login = 9308162, -- the crafted-sources index (ids only) is built in the warm-up, not in an item click
    llogin = 67346570, -- as login
    -- For you's job at level 60, all it allocates (small: a fresh boot at 60; large: after a settled
    -- login at 59 and a level up).
    job = { [16001] = 28557081, [11509] = 28558863 }, -- as login
    ljob = { [16001] = 21655852, [11509] = 21655690 },
    -- loot_ui_alloc_setup_aura: one setup built with Might of Stormwind up (Forever).
    aura = 38736,
}
