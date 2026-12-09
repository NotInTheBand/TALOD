-- The Overview's allocation ceilings (tests/scenarios_overview.lua, overview_gate_era and
-- overview_gate_forever): the most bytes made in one frame of the gate's fight (see
-- tests/work_overview.lua), the collector stopped for the frame. The mock's widget calls reuse their
-- tables for this count (the game's make no Lua garbage), so the figure is the addon's.
-- Measured 2026-11-28 from one copy of the addon (the same bytes on repeated runs). For comparison,
-- the Enemies tab: 16,706 on both. The exact figure, no margin: raised only on purpose.
return {
    era = 15528,
    forever = 15528,
}
