-- The Overview's allocation ceilings (tests/scenarios_overview.lua, overview_gate_era and
-- overview_gate_forever): the most bytes made in one frame of the gate's fight (see
-- tests/work_overview.lua), the collector stopped for the frame. The mock's widget calls reuse their
-- tables for this count (the game's make no Lua garbage), so the figure is the addon's.
-- Measured 2026-11-28 from one copy of the addon (the same bytes on repeated runs). For comparison,
-- the Enemies tab: 16,706 on both. The exact figure, no margin: raised only on purpose.
-- 2026-12-13, Loot release B (D-1659): 16,400. The gate's fight starts 2.5 s after login, while the login
-- warm-up still runs between frames; the Loot warm-up's slices (For you, the simulator data, the Loot
-- window's prebuild) land in its first fight frames (1, 17, 33, 49, 65). PC 16,315 era / 16,235 forever,
-- alpha 0.44.0 13,689 / 13,662. With the warm-up finished first, the Loot branch makes 12,971 a frame
-- on both, under alpha: the Overview's own garbage is unchanged.
return {
    era = 16400,
    forever = 16400,
}
