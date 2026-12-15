"""Writes the "Simulator rules" table of docs/DATA.md from the rules table in Sim.lua (Sim.Rules:
the RULES entries), with the renderer the tests use (tests/sim_rules_md.lua). Requires lupa.

    python tools/gen_sim_rules.py           # rewrite the table in docs/DATA.md
    python tools/gen_sim_rules.py --check   # exit 1 when docs/DATA.md and the table disagree
"""
import pathlib
import sys

from lupa import lua51

ROOT = pathlib.Path(__file__).resolve().parent.parent
HEADER = "| Rule | Family | Era value (tag) | Forever value (tag) | Source / where applied |"


def render():
    src = (ROOT / "Sim.lua").read_text(encoding="utf-8")
    a, b = src.index("local Rules = {}"), src.index("Rules.ENTRIES = RULES")
    start = src.index("local RULES = {", a)
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    entries = lua.execute(src[start:b] + "\nreturn RULES")
    fn = lua.execute((ROOT / "tests" / "sim_rules_md.lua").read_text(encoding="utf-8"))
    return fn(entries)


def section(text):
    """(start, end) of the table in DATA.md: from its header to the first line that is no row."""
    a = text.index(HEADER)
    lines = text[a:].split("\n")
    n = 0
    while n < len(lines) and lines[n].startswith("|"):
        n += 1
    return a, a + len("\n".join(lines[:n]))


def main():
    path = ROOT / "docs" / "DATA.md"
    text = path.read_text(encoding="utf-8")
    a, b = section(text)
    table = render()
    if "--check" in sys.argv:
        if text[a:b] != table:
            print("docs/DATA.md: the simulator rules table differs from Sim.lua (run tools/gen_sim_rules.py)")
            sys.exit(1)
        print("docs/DATA.md: the simulator rules table matches Sim.lua")
        return
    path.write_text(text[:a] + table + text[b:], encoding="utf-8", newline="\n")
    print("docs/DATA.md: simulator rules table written (%d rules)" % (table.count("\n") - 1))


if __name__ == "__main__":
    main()
