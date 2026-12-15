"""Layout traces of the Loot page: runs the loot_ui_trace scenarios in the mock and writes, per screen
and window size, a readable tree (<screen>-<w>x<h>.txt) and the same frames as JSON (<screen>-<w>x<h>.json),
plus index.txt. Usage: python tests/trace_loot.py OUT_DIR [--only name,...] [--budget]
(needs `pip install lupa`, like tests/run.py)."""
import json
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import run as R  # noqa: E402  (the test runner: its mock setup and file lists)
from lupa import lua51  # noqa: E402


def lua_to_py(v):
    if hasattr(v, 'items') and not isinstance(v, (str, bytes, dict)):
        keys = list(v.keys())
        if keys and all(isinstance(k, int) for k in keys) and sorted(keys) == list(range(1, len(keys) + 1)):
            return [lua_to_py(v[k]) for k in sorted(keys)]
        if not keys:
            return []
        return {str(k): lua_to_py(v[k]) for k in keys}
    return v


def run_scenario(name, out_list):
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    g.ADDON_DIR = R.ROOT.as_posix()
    g.ADDON_FILES = lua.table_from(R.toc_files())
    g.SCENARIO = name
    g.TALOD_TEST_YIELD = False
    g.EXTRA_SCENARIO_FILES = lua.table_from([f.as_posix() for f in R.EXTRA_FILES])
    g.ADDON_NAME = R.ROOT.name
    g.TALOD_CPU_MS = R.CPU_MS
    g.TRACE_OUT = lua.table()
    lua.execute((R.TESTS / "wowmock.lua").read_text(encoding="utf-8"))
    lua.execute((R.TESTS / "scenarios.lua").read_text(encoding="utf-8"))
    t = g.TRACE_OUT
    for i in range(1, len(t) + 1):
        e = t[i]
        out_list.append((e['name'], lua_to_py(e['json']), e['text']))
    budget = g.UI_BUDGET
    return [budget[i] for i in range(1, len(budget) + 1)] if budget else []


def main():
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    only = sys.argv[sys.argv.index('--only') + 1].split(',') if '--only' in sys.argv else None
    traces = []
    for scen in ('loot_ui_trace', 'loot_ui_trace_gains', 'loot_ui_trace_release_a', 'loot_ui_trace_classic', 'loot_ui_trace_roll', 'loot_pins_trace', 'loot_pins_trace_settings'):
        run_scenario(scen, traces)
    index = []
    for name, js, text in traces:
        if only and not any(name.startswith(o) for o in only):
            continue
        (out / (name + '.json')).write_text(json.dumps(js, indent=1, ensure_ascii=False), encoding='utf-8')
        (out / (name + '.txt')).write_text(text, encoding='utf-8')
        index.append('%-55s %5d frames  %s.json  %s.txt' % (name, len(js.get('frames', [])), name, name))
    if '--budget' in sys.argv:
        for scen in ('loot_ui_budget', 'loot_ui_budget_release_a'):
            for line in run_scenario(scen, []):
                index.append('budget  ' + line)
    (out / 'index.txt').write_text('Loot page layout traces (tests/trace_loot.py)\n\n' + '\n'.join(index) + '\n', encoding='utf-8')
    print('\n'.join(index))


if __name__ == '__main__':
    main()
