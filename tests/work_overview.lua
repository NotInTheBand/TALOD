-- The Overview's work ceilings (tests/scenarios_overview.lua, overview_gate_era and overview_gate_forever),
-- in the busiest frame of a 6 s fight with 20 enemy players and 4 hostile NPCs in view, a group of 4
-- targeting, the Combat tab open and Suggest a target on:
--   addon       Lua instructions in every addon file, counted one by one (the same run, the same count);
--   overview    the part of them inside the Overview's and the panel's ticks;
--   writes      widget calls that change what is drawn (SetPoint, SetText, Show, ...) in the fight;
--   calmWrites  the same out of the fight, where the column lines and the sizers are drawn;
--   calmAddon, calmOverview  instructions in the busiest of 60 frames out of the fight 1 s after it (the catch-up),
--               where the full range ladder (item and interact checks) runs: in a fight only the spells do;
--   steadyAddon, steadyOverview  the same in the busiest of 60 frames 10 s after the fight (the steady state).
-- Instructions allow 0.5% + 200 over a ceiling; writes allow none. Raised only on purpose, with the reason beside it.
return {
    -- In the fight, 0.35.2 (addon / overview): Era 86,214 / 56,788, Forever 88,279 / 57,948, lowered from
    -- 0.35.1's 96,905 / 57,387 and 99,326 / 58,543. Only the class spells are asked for range in a fight
    -- now (the item and interact checks are refused there), about 10,000 instructions fewer; that holds
    -- the hidden health and power draw (+471), the column minimums (+72 Era / +182 Forever) and the
    -- empty-realm checks on names (+12). Widget writes 297 / 273 as in 0.35.1 (348 in 0.35.0).
    -- Out of the fight, addon / overview, 0.35.1 -> 0.35.2:
    --   catch-up 1 s after   Era 97,503 / 56,429 -> 99,070 / 57,026, Forever 99,946 / 57,545 -> 101,578 / 58,207;
    --   steady 10 s after    Era 97,704 / 57,170 -> 99,271 / 57,767, Forever 100,147 / 58,336 -> 101,779 / 58,998.
    -- About 1.4% of it is the combat guard on the item and interact range checks (asked once per range
    -- probe, not once per check); the rest (+165 Era / +240 Forever) is the hidden health and power draw,
    -- the column minimums and the empty-realm checks.
    era = { addon = 86214, overview = 56788, writes = 297, calmWrites = 273,
            calmAddon = 99070, calmOverview = 57026, steadyAddon = 99271, steadyOverview = 57767 },
    forever = { addon = 88279, overview = 57948, writes = 297, calmWrites = 273,
                calmAddon = 101578, calmOverview = 58207, steadyAddon = 101779, steadyOverview = 58998 },
}
