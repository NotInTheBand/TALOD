"""Offline smoke tests for TALOD: runs tests/scenarios.lua against tests/wowmock.lua
in a fresh Lua 5.1 state per scenario. Requires `pip install lupa`.

    python tests/run.py            # all scenarios
    python tests/run.py -v         # also print addon chat output
    python tests/run.py --no-cross # without the cross-version check (tests/cross_version.py)
    python tests/run.py --no-net   # without the version channel with several copies (tests/version_net.py)
    python tests/run.py --replies FILE  # also guild_reply_samples: real replies kept outside the repository
    python tests/run.py --root <staging>/TALOD  # another copy; from a plain copy (no .git) the git-only checks are skipped and reported
"""
import os
import pathlib
import re
import sys
import time

from lupa import lua51

TESTS = pathlib.Path(__file__).resolve().parent
# --root <folder> runs the suite against another copy of the addon (e.g. the
# built release in dist/TALOD); default is this working folder.
ROOT = TESTS.parent
if "--root" in sys.argv:
    ROOT = pathlib.Path(sys.argv[sys.argv.index("--root") + 1]).resolve()
TOC = next(ROOT.glob("*.toc"))

SCENARIOS = [
    "era_boot",
    "spotted_alert_and_panel",
    "alert_rules",
    "target_readout_and_flag_safety",
    "journal_and_lists",
    "vanish_heuristic",
    "combat_lockdown",
    "forever_secrets",
    "slash_and_options",
    "missing_templates",
    "savedvariables_upgrade",
    "panel_details",
    "panel_details_secrets",
    "allies_filtered",
    "census_logging",
    "gear_ledger",
    "skills_tracking",
    "gear_conditions",
    "gear_combat",
    "enhance_view",
    "economy_tracking",
    "profession_plan",
    "skills_forever_professions",
    "skills_c_skillinfo",
    "crafting_log",
    "minimap_button",
    "auction_prices",
    "market",
    "ah_helper",
    "ah_helper_modern",
    "fishing",
    "fishing_forever",
    "fishing_crash_recovery",
    "fishing_no_false_alarm",
    "fishing_sound_restore",
    "list_filters",
    "flag_safety_npcs",
    "review_fixes",
    "data_integrity",
    "panel_mute_alerts",
]


# Scenario files besides scenarios.lua: tests/scenarios_<area>.lua, their
# scenario names read from "scenarios.<name> = function".
EXTRA_FILES = sorted(TESTS.glob("scenarios_*.lua"))
for _extra in EXTRA_FILES:
    for _name in re.findall(r"^scenarios\.(\w+)\s*=\s*function", _extra.read_text(encoding="utf-8"), re.M):
        if _name not in SCENARIOS:
            SCENARIOS.append(_name)


def toc_files():
    files = []
    for line in TOC.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            files.append(line.replace("\\", "/"))
    return files


def toc_check():
    folder = ROOT.name
    problems = []
    if TOC.stem != folder:
        problems.append(f"TOC name {TOC.name} does not match folder {folder}")
    for f in toc_files():
        if not (ROOT / f).exists():
            problems.append(f"TOC lists missing file {f}")
    if not re.search(r"^## Interface:.*\b16001\b", TOC.read_text(encoding="utf-8"), re.M):
        problems.append("TOC does not list Interface 16001")
    # The archive addon (a subfolder here, its own folder in the package): names as Brand.lua builds them.
    side = ROOT / (folder + "_Archive")
    if side.exists() or ROOT == TESTS.parent:
        toc = side / f"{folder}_Archive.toc"
        text = toc.read_text(encoding="utf-8") if toc.exists() else ""
        for want in (r"^## LoadOnDemand: 1\s*$", rf"^## Dependencies: {folder}\s*$",
                     rf"^## SavedVariables: {folder}ArchiveDB\s*$", r"^## Interface:.*\b16001\b"):
            if not re.search(want, text, re.M):
                problems.append(f"archive TOC {toc.name}: missing {want}")
        for line in text.splitlines():
            if line.strip() and not line.startswith("#") and not (side / line.strip()).exists():
                problems.append(f"archive TOC lists missing file {line.strip()}")
    return problems


# Whispers and invites leave the addon only through Outbox.lua (one pace, one
# throttle hold for all of them).
OUTBOX_ONLY = re.compile(r"(?<![\w.:])(SendChatMessage|GuildInvite|InviteUnit|InviteToGroup|BNSendWhisper)\b"
                         r"|C_GuildInfo\s*[.:]\s*Invite\b|C_GuildInfo\s*,\s*\"Invite\"")


def outbox_check():
    problems = []
    for f in toc_files():
        if not f.endswith(".lua") or f == "Outbox.lua":
            continue
        for n, line in enumerate((ROOT / f).read_text(encoding="utf-8").splitlines(), 1):
            code = line.split("--", 1)[0]
            if OUTBOX_ONLY.search(code):
                problems.append(f"{f}:{n} sends outside Outbox.lua: {line.strip()}")
    return problems



# Tooltips are written only by Tooltip.lua (one look for every tooltip). Reading
# the game's tooltip (FishingGear's pool name) is fine.
TOOLTIP_ONLY = re.compile(r"\b(GameTooltip|ItemRefTooltip|tooltip|tip)\s*[:.]\s*"
                          r"(SetOwner|SetText|AddLine|AddDoubleLine|SetHyperlink|SetUnit|SetSpellByID|Hide)\b"
                          r"|AddTooltipPostCall\s*,?\s*\(?\s*Enum\.TooltipDataType\.Item\b|OnTooltipSetItem")


def tooltip_check():
    problems = []
    for f in toc_files():
        if not f.endswith(".lua") or f == "Tooltip.lua":
            continue
        for n, line in enumerate((ROOT / f).read_text(encoding="utf-8").splitlines(), 1):
            code = line.split("--", 1)[0]
            if TOOLTIP_ONLY.search(code):
                problems.append(f"{f}:{n} writes a tooltip outside Tooltip.lua (use ns.Tooltip): {line.strip()}")
    return problems


# Menus are Style's (Style.ContextMenu, Style.OpenDropdown): one look, and the
# game's menu frames taint secure buttons when an addon opens them.
MENU_ONLY = re.compile(r"\b(EasyMenu|EasyMenu_Initialize|ToggleDropDownMenu|UIDropDownMenu_\w+|MenuUtil\s*\.\s*\w+)\b"
                       r"|\bUIDropDownMenuTemplate\b")


def menu_check():
    problems = []
    for f in toc_files():
        if not f.endswith(".lua") or f == "Style.lua":
            continue
        for n, line in enumerate((ROOT / f).read_text(encoding="utf-8").splitlines(), 1):
            code = line.split("--", 1)[0]
            if MENU_ONLY.search(code):
                problems.append(f"{f}:{n} uses the game's menus (use Style.ContextMenu / a list's opts.menu): {line.strip()}")
    return problems


# The addon's name lives in Brand.lua and the slash prefix in Commands.lua only, so a rename is one edit there.
def brand_literal():
    brand = (ROOT / "Brand.lua").read_text(encoding="utf-8")
    name = re.search(r'^ns\.NAME\s*=\s*"([^"]+)"', brand, re.M).group(1)
    commands = (ROOT / "Commands.lua").read_text(encoding="utf-8")
    short = re.search(r'^Cmd\.PREFIX\s*=\s*"([^"]+)"', commands, re.M).group(1)
    # As a word or a prefix of a CamelCase name ("TALODPanel", "TALOD_RESET"), never
    # inside another word ("footer", "FOOTER" for a name like "Foo").
    n, up, slash = re.escape(name), re.escape(name.upper()), re.escape("/" + name.lower())
    return re.compile(rf"(?<![A-Za-z]){n}(?![a-z])|(?<![A-Za-z]){up}(?![A-Za-z])|{slash}(?![a-z])|{re.escape(short)}\b")


def brand_check():
    problems = []
    BRAND_LITERAL = brand_literal()
    for f in toc_files():
        if not f.endswith(".lua") or f in ("Brand.lua", "Commands.lua"):
            continue
        for n, line in enumerate((ROOT / f).read_text(encoding="utf-8").splitlines(), 1):
            code = line.split("--", 1)[0]
            if BRAND_LITERAL.search(code):
                problems.append(f"{f}:{n} names the addon outside Brand.lua (use ns.NAME / ns.FRAME / ns.DB() ...): {line.strip()}")
    return problems

_CODE_DB_KEYS = None


def code_db_keys():
    """Every top-level saved key the addon's Lua names as db().key or ns.DB().key."""
    global _CODE_DB_KEYS
    if _CODE_DB_KEYS is None:
        keys = set()
        for f in toc_files():
            if f.endswith(".lua"):
                code = (ROOT / f).read_text(encoding="utf-8")
                keys.update(re.findall(r"(?:\bdb\(\)|ns\.DB\(\))\.([A-Za-z_]\w*)", code))
                # local d = db() ... d.key (within the next 60 lines)
                for m in re.finditer(r"local (\w+) = (?:db\(\)|ns\.DB\(\))\s*\n", code):
                    near = "\n".join(code[m.end():].split("\n")[:60])
                    keys.update(re.findall(r"\b" + m.group(1) + r"\.([A-Za-z_]\w*)", near))
        _CODE_DB_KEYS = sorted(keys)
    return _CODE_DB_KEYS


# Real recruit replies to check the reply classifier against (other players'
# words: never in the repository). A JSON list of { "text", "status", "expect" }
# (expect: relevant / declined / soft-no), given with --replies FILE; without
# it guild_reply_samples is skipped.
REPLY_SAMPLES_SCENARIO = "guild_reply_samples"


def reply_samples():
    if "--replies" not in sys.argv:
        return None
    import json
    path = pathlib.Path(sys.argv[sys.argv.index("--replies") + 1])
    return json.loads(path.read_text(encoding="utf-8")) if path.exists() else None


def cpu_clock():
    """Milliseconds of CPU time spent by this thread (the Lua state runs on it), for scenarios that hold a frame
    budget: a busy machine does not count against them, as it does with a wall clock. Windows: QueryThreadCycleTime
    (fine-grained; GetThreadTimes moves in 15.6 ms steps), turned into ms by a rate measured once on a busy loop (the
    highest of several tries, so a try the scheduler cut short does not lower it). Elsewhere: time.thread_time."""
    try:
        import ctypes
        k = ctypes.windll.kernel32
        # Pointer-sized handle: passed as a plain int, the pseudo-handle -2 is cut to 32 bits and the call fails.
        k.GetCurrentThread.restype = ctypes.c_void_p
        k.QueryThreadCycleTime.argtypes = (ctypes.c_void_p, ctypes.POINTER(ctypes.c_ulonglong))
        handle = k.GetCurrentThread()
        cycles = ctypes.c_ulonglong()

        def read():
            if not k.QueryThreadCycleTime(handle, ctypes.byref(cycles)):
                raise OSError("QueryThreadCycleTime failed")
            return cycles.value

        read()
        rate = 0.0
        for _ in range(5):
            c0, t0 = read(), time.perf_counter()
            while time.perf_counter() - t0 < 0.01:
                pass
            c1, t1 = read(), time.perf_counter()
            rate = max(rate, (c1 - c0) / ((t1 - t0) * 1000))
        if rate <= 0:
            raise OSError("no cycle rate")
        return lambda: read() / rate
    except (AttributeError, OSError):
        return lambda: time.thread_time() * 1000


CPU_MS = cpu_clock()


def string_table(lua):
    """Lua's interned-string table, read from the runtime's own memory: a function
    returning (size, nuse) - its bucket count and the strings it holds (live or
    not yet swept) - or None when it cannot be read here.

    Lua 5.1 (lstate.h): a lua_State's global_State pointer sits at byte 32 on a
    64-bit build (CommonHeader 10 bytes, status, then top, base, l_G), and the
    global_State starts with its stringtable { hash, nuse (uint32), size (int) }.
    A thread's address is what tostring() of a coroutine prints. The reading is
    checked before use: 1,000 new strings must add exactly 1,000 to nuse, and
    the size must be a power of two at least as large as nuse."""
    import ctypes
    if ctypes.sizeof(ctypes.c_void_p) != 8 or lua.eval("_VERSION") != "Lua 5.1" or lua.eval("jit") is not None:
        return None
    try:
        lua.execute("STRT_ANCHOR = coroutine.create(function() end)")
        m = re.search(r"([0-9A-Fa-f]{6,16})\s*$", str(lua.eval("tostring(STRT_ANCHOR)")))
        if not m:
            return None
        g = ctypes.c_void_p.from_address(int(m.group(1), 16) + 32).value
        if not g:
            return None

        def read():
            return ctypes.c_int32.from_address(g + 12).value, ctypes.c_uint32.from_address(g + 8).value

        check = lua.eval("""function(read)
            collectgarbage("stop")
            local s0, n0 = read()
            local keep = {}
            for i = 1, 1000 do keep[i] = string.format("strt~check~%d", i) end
            local s1, n1 = read()
            keep = nil
            collectgarbage("restart")
            return s0, n0, s1, n1
        end""")
        s0, n0, s1, n1 = check(read)
        ok = n1 - n0 == 1000 and all(x >= 32 and x & (x - 1) == 0 for x in (s0, s1)) and n0 <= s0 and n1 <= s1
        return read if ok else None
    except Exception:
        return None


REHASH = {}


def rehash_ms(to):
    """What Lua's string table doubling to `to` buckets costs on its own here (ms of
    this thread's CPU): a fresh Lua state is filled to one string short of the
    doubling and the two strings that cross it are timed; the cheapest of three.
    The frame tests take no more than this (with a margin, in the test) off a
    frame that holds a doubling: C work beside the rehash (a sort, a gsub) stays
    the addon's. None when it cannot be measured here."""
    to = int(to)
    if to in REHASH:
        return REHASH[to]
    best = None
    for _ in range(3):
        lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        read = string_table(lua)
        if not read:
            return None
        cost = lua.eval("""function(read, clock, to)
            collectgarbage("stop")
            -- Strings of an ordinary length with other objects between them, as
            -- in a loaded addon (a rehash walks every string where it lies).
            local keep, side, n = {}, {}, 0
            local pad = string.rep("x", 24)
            local fmt = string.format
            while true do
                local size = read()
                if size >= to / 2 then break end
                for _ = 1, 1000 do n = n + 1 keep[n] = fmt("rehash~%d~%s", n, pad) side[n] = { n } end
            end
            local size, nuse = read()
            if size ~= to / 2 then return nil end
            for _ = 1, size - nuse - 1 do n = n + 1 keep[n] = fmt("rehash~%d", n) end
            local t = clock()
            keep[n + 1] = fmt("rehash~%d", n + 1)
            keep[n + 2] = fmt("rehash~%d", n + 2)
            local d = clock() - t
            local after = read()
            keep, side = nil, nil
            collectgarbage("restart")
            return after == to and d or nil
        end""")(read, CPU_MS, to)
        if cost is not None:
            best = cost if best is None else min(best, cost)
    REHASH[to] = best
    return best


FRESH_AGAIN = "FRESH_AGAIN"


def lua_to_py(v):
    """A Lua table of numbers / tables (a frame test's runs) as Python lists and dicts."""
    if lua51.lua_type(v) != "table":
        return v
    keys = list(v.keys())
    if all(isinstance(k, int) for k in keys) and sorted(keys) == list(range(1, len(keys) + 1)):
        return [lua_to_py(v[k]) for k in sorted(keys)]
    return {k: lua_to_py(v[k]) for k in keys}


def py_to_lua(lua, v):
    if isinstance(v, list):
        return lua.table_from([py_to_lua(lua, x) for x in v])
    if isinstance(v, dict):
        return lua.table_from({k: py_to_lua(lua, x) for k, x in v.items()})
    return v


def run(name, verbose, fresh=None):
    """fresh: what a frame test carried out of its earlier loads (T.frameRuleFresh in scenarios.lua). A test whose
    frame rule fails asks for another fresh load (a new Lua state, nothing interned or warmed) by raising
    FRESH_AGAIN with FRESH_OUT set; each step is then judged at its cheapest over the loads, up to the test's own
    count. A busy machine only adds CPU time, so a real cost shows in every load and cannot be dodged."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    if fresh is not None:
        g.FRESH_IN = py_to_lua(lua, fresh)
    if name == REPLY_SAMPLES_SCENARIO:
        rows = reply_samples() or []
        g.REPLY_SAMPLES = lua.table_from([lua.table_from({"text": r.get("text") or "", "status": r.get("status") or "",
                                                          "expect": r.get("expect") or ""}) for r in rows])
    g.ADDON_DIR = ROOT.as_posix()
    g.TESTS_DIR = TESTS.as_posix()   # the suite's own files, also when --root points at a package without tests
    g.ADDON_FILES = lua.table_from(toc_files())
    g.SCENARIO = name
    g.EXTRA_SCENARIO_FILES = lua.table_from([f.as_posix() for f in EXTRA_FILES])
    g.ADDON_NAME = ROOT.name
    # A real millisecond clock for scenarios that measure frame cost (they set debugprofilestop to it).
    g.PERF_MS = lambda: time.perf_counter() * 1000
    # This thread's CPU time in ms (cpu_clock above), for frame-budget checks that must not fail on a busy machine.
    g.TALOD_CPU_MS = CPU_MS
    # Lua's interned-string table (size, nuse), or nil when it cannot be read: STRT_SAMPLE
    # gives the CPU clock and the size in one call (the frame tests sample it in a hook).
    strt = string_table(lua)
    if strt:
        g.STRT = strt
        g.STRT_SAMPLE = lambda: (CPU_MS(), strt()[0])
        # A doubling's own cost at that size (rehash_ms), for the frames that hold one.
        g.REHASH_MS = rehash_ms
    lua.execute((TESTS / "wowmock.lua").read_text(encoding="utf-8"))
    try:
        lua.execute((TESTS / "scenarios.lua").read_text(encoding="utf-8"))
        ok, err = True, None
        # A protected call outside a click: the game blocks it (ADDON_ACTION_BLOCKED).
        blocked = list(g.MOCK.blocked.values())
        if blocked:
            ok, err = False, "blocked outside a click (ADDON_ACTION_BLOCKED): " + ", ".join(blocked)
        # Every saved top-level key must be declared (a default, a store, Store.EXTRA_KEYS):
        # at the next update an undeclared one is swept as legacy.
        ns = g.MOCK.ns
        if ok and ns and ns.Store and ns.DB():
            unknown = list(ns.Store.Unknown().values())
            # A scenario may name keys it expects undeclared (files not loaded yet).
            expected = g.EXPECTED_UNKNOWN
            if expected:
                unknown = [k for k in unknown if not expected[k]]
            if unknown:
                ok, err = False, "saved keys no code declares (add a default or Store.EXTRA_KEYS): " + ", ".join(unknown)
            # Keys the code reads or writes on paths no scenario reached.
            unread = sorted(k for k in code_db_keys() if not ns.Store.Known(k) and not ns.Store.RETIRED[k])
            if ok and unread:
                ok, err = False, "db() keys in the code that no default declares (add one or Store.EXTRA_KEYS): " + ", ".join(unread)
    except Exception as e:  # lupa raises LuaError
        ok, err = False, str(e)
        carried = g.FRESH_OUT
        if FRESH_AGAIN in err and carried is not None:
            if verbose:
                for line in g.MOCK.prints.values():
                    print("   chat:", line)
            return run(name, verbose, lua_to_py(carried))
    if verbose or not ok:
        for line in g.MOCK.prints.values():
            print("   chat:", line)
    return ok, err


def viewer_check():
    """tools/census_viewer.py: parses SavedVariables and builds the page data."""
    import importlib.util
    viewer_path = ROOT / "tools" / "census_viewer.py"
    if not viewer_path.exists():   # not shipped in the release package
        return []
    spec = importlib.util.spec_from_file_location("census_viewer", viewer_path)
    viewer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(viewer)
    sv = r'''
TALODDB = {
	["enabled"] = true,
	["census"] = {
		["points"] = {
			"1700000000,1429,420,650,H,E,ROGUE,24,Orc,8,20,n,20,c,1,0,Shadowfang,The \"Reds\", Inc", -- [1]
			"1700000005,1429,,,A,F,PRIEST,,Human,,,g,20,,0,1,Buddy,", -- [2]
			"broken", -- [3]
			"1700000009,1429,,,H,E,MAGE,30,Troll,,,n,20,,1,0,Zap,Inc,#1", -- [4]
		},
		["cells"] = { [1429] = { ["21:32:H:E:ROGUE:21:3"] = 2, }, },
		["maps"] = { [1429] = "Elwynn Forest", },
		["labels"] = { [1429] = { ["Goldshire"] = { 0.84, 1.3, 2, }, }, },
	},
}
'''
    problems = []
    try:
        census = viewer.Parser(sv).assignments()["TALODDB"]["census"]
        census["_chars"] = {1: "Tester-Mockrealm"}
        maps = viewer.build_data([census])
        m = maps[1429]
        zap = [p for p in m["points"] if p[15] == "Zap"]
        if not zap or zap[0][16] != "Inc" or zap[0][17] != "Tester-Mockrealm" or m["points"][0][17] is not None:
            problems.append(f"viewer point character: {zap}")
        m["points"] = [p for p in m["points"] if p[15] != "Zap"]
        if m["name"] != "Elwynn Forest" or len(m["points"]) != 2:
            problems.append(f"viewer map data: {m['name']} {len(m['points'])} points")
        elif m["points"][0][16] != 'The "Reds", Inc' or m["points"][1][1] is not None:
            problems.append(f"viewer point fields: {m['points']}")
        if m["labels"] != [["Goldshire", 0.42, 0.65]] or m["cells"] != {"21:32:H:E:ROGUE:21:3": 2}:
            problems.append(f"viewer labels/cells: {m['labels']} {m['cells']}")
        if "__DATA__" in viewer.render(maps, {}, []):
            problems.append("viewer page not filled")
    except Exception as e:
        problems.append(f"viewer error: {e!r}")
    return problems


def fishing_viewer_check():
    """tools/fishing_viewer.py: merges the fishing data and builds the page."""
    import importlib.util
    viewer_path = ROOT / "tools" / "fishing_viewer.py"
    if not viewer_path.exists():   # not shipped in the release package
        return []
    spec = importlib.util.spec_from_file_location("fishing_viewer", viewer_path)
    viewer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(viewer)
    sv = r'''
TALODDB = {
	["prices"] = { ["Mockrealm-Alliance"] = { [6291] = { ["p"] = 100, ["t"] = 1700000000, }, }, },
	["fishing"] = {
		["names"] = { [6291] = "Raw Brilliant Smallfish", },
		["maps"] = { [1429] = "Elwynn Forest", },
		["cells"] = { [1429] = { ["21:32"] = { ["n"] = 4, ["c"] = 3, ["a"] = 1, ["s"] = 400, ["x"] = 1, ["it"] = { [6291] = 3, }, }, }, },
		["spots"] = { [1429] = { ["Crystal Lake"] = { ["b"] = { [100] = { ["n"] = 4, ["c"] = 3, ["a"] = 1, ["s"] = 400, ["it"] = { [6291] = 3, }, }, },
			["s"] = 400, ["x"] = 1, ["p"] = 0, ["e"] = 2, ["px"] = 0.84, ["py"] = 1.3, ["pn"] = 2, }, }, },
		["threats"] = { { ["t"] = 1700000100, ["m"] = 1429, ["k"] = "N", ["who"] = "Murloc", ["sub"] = "Crystal Lake", }, },
		["sessions"] = { { ["start"] = 1700000000, ["n"] = 4, ["c"] = 3, ["s"] = 400, ["zone"] = "Elwynn Forest", ["it"] = { [6291] = 3, }, }, },
	},
}
'''
    problems = []
    try:
        db = viewer.Parser(sv).assignments()["TALODDB"]
        data = viewer.build_data([db, db])
        m = data["maps"][1429]
        spot = m["spots"]["Crystal Lake"]
        if m["cells"]["21:32"]["n"] != 8 or m["cells"]["21:32"]["it"]["6291"] != 6:
            problems.append(f"fishing viewer cells: {m['cells']}")
        if spot["all"]["c"] != 6 or spot["all"]["s"] != 800 or spot["all"]["e"] != 4 or m["labels"] != [["Crystal Lake", 0.42, 0.65]]:
            problems.append(f"fishing viewer spot: {spot['all']} {m['labels']}")
        if data["prices"] != {"6291": 95} or len(data["threats"]) != 2 or len(data["sessions"]) != 2:
            problems.append(f"fishing viewer prices/threats/sessions: {data['prices']} {len(data['threats'])} {len(data['sessions'])}")
        if "__DATA__" in viewer.render(data, {}, []):
            problems.append("fishing viewer page not filled")
        old = viewer.parse_cast("1700000000,1429,420,650,c,100,0,0,20,6291:1,Crystal Lake")
        new = viewer.parse_cast("1700000000,1429,420,650,a,100,25,1,20,,Crystal Lake,263,1230,30,pool;x=3")
        if not old or old["sub"] != "Crystal Lake" or old["items"] != {"6291": 1} or old["lureID"] is not None:
            problems.append(f"fishing viewer old cast record: {old}")
        tagged = viewer.parse_cast("1700000000,1429,420,650,a,100,25,1,20,,Crystal Lake,263,1230,30,pool;x=3,2")
        if not tagged or tagged["char"] != 2 or tagged["tags"] != {"pool": True, "x": 3} or old["char"] is not None:
            problems.append(f"fishing viewer cast character: {tagged}")
        if not new or new["lureID"] != 263 or new["serverHour"] != 20 or new["tags"] != {"pool": True, "x": 3}:
            problems.append(f"fishing viewer new cast record: {new}")
        if viewer.parse_cast("garbage") is not None or viewer.parse_cast(None) is not None:
            problems.append("fishing viewer: unreadable cast record not None")
    except Exception as e:
        problems.append(f"fishing viewer error: {e!r}")
    return problems


def data_report_check():
    """tools/data_report.py: sizes and the archive's packed entries read back."""
    import importlib.util
    path = ROOT / "tools" / "data_report.py"
    if not path.exists():
        return []
    spec = importlib.util.spec_from_file_location("data_report", path)
    tool = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tool)
    problems = []
    # Entries as the addon writes them (Archive.Put of Store.PackList / Prices.PackLooks / Guild.PackEvent).
    archive = {"v": 1, "stores": {
        "recruitText": ["n1700000000|n1|sG/Bo-Realm|sshey%253B you %257C 100%2525%3B%3B%3Bs%2523n1%253BT%253BW%253Bn1%3Bn1700000001"],
        "priceHistory": ["n1700000000|n1|sR-A/2589|s1%3A50%3A5%3A1%3A1%3A%2C2%3A60%3A5%3A1%3A1%3A1"],
        "guildEvents": ["n1700000000|n1|sG|sn5%7Csjoin%7CsAl-Realm%7C%7C"],
    }}
    rt = tool.archive_entries(archive, "recruitText")
    want = {"whisper": "hey; you | 100%", "echo": None, "unsent": None,
            "chat": [{"t": 1, "me": True, "text": "hey; you | 100%", "c": 1}], "echoT": 1700000001}
    if len(rt) != 1 or rt[0]["key"] != "G/Bo-Realm" or rt[0]["c"] != 1 or rt[0]["value"] != want:
        problems.append(f"data report recruit entry: {rt}")
    ph = tool.archive_entries(archive, "priceHistory")[0]["value"]
    if len(ph) != 2 or ph[1]["p"] != 60 or ph[1]["b"] != 1 or ph[0]["b"] is not None:
        problems.append(f"data report price looks: {ph}")
    ev = tool.archive_entries(archive, "guildEvents")[0]["value"]
    if ev != {"t": 5, "k": "join", "a": "Al-Realm", "b": None, "rank": None}:
        problems.append(f"data report event: {ev}")
    db = {"guild": {"guilds": {"G": {"recruits": {"B": {"status": "declined"}}, "cold": {"A": "sdeclined|n1", "C": "sinvited|n2"},
                                     "dict": ["text"]}}}, "prices": {}}
    text = tool.report(db, archive, "test")
    if "2 cold, 1 live" not in text or "recruitText: 1 entries" not in text:
        problems.append("data report text: " + text)
    # Cold recruit strings as Guild.lua packs them: the old layout (25 fields,
    # no sentOk) and the new one (sentOk last; a chat line's 5th part ok).
    old = "sdeclined|n5|n5|d1|n22|sHUNTER||||||||||||||shi there|W|n5|||#n5;T;W;n1"
    new = old + ";T~n9;T;sok;n1;T|n6"
    rec_old, rec_new = tool.recruit(old, ["Me-Realm"]), tool.recruit(new, ["Me-Realm"])
    if rec_old != {"status": "declined", "t": 5, "invited": 5, "by": "Me-Realm", "level": 22, "classFile": "HUNTER",
                   "whisper": "hi there", "echo": "hi there", "echoT": 5,
                   "chat": [{"t": 5, "me": True, "text": "hi there", "c": 1}]}:
        problems.append(f"data report cold recruit (old layout): {rec_old}")
    if rec_new.get("sentOk") != 6 or rec_new.get("chat") != [{"t": 5, "me": True, "text": "hi there", "c": 1, "ok": True},
                                                             {"t": 9, "me": True, "text": "ok", "c": 1, "ok": True}]:
        problems.append(f"data report cold recruit (sentOk): {rec_new}")
    text = tool.report({"guild": {"guilds": {"G": {"cold": {"A": old, "B": new}, "dict": ["Me-Realm"],
                                                   "recruits": {"C": {"status": "asked", "sentOk": 7}}}}}}, None, "test")
    if "openers the game showed as sent: 2" not in text:
        problems.append("data report sent count: " + text)
    # Packed economy and gear records as Store.PackRecord writes them (store v3).
    link = "|cff1eff00|Hitem:2589::::::::20:::::::|h[Linen; Cloth]|h|r"
    econ = {"links": [link], "log": [{"t": 1700000200, "kind": "loot", "amount": 3}],
            "packed": ["n1700000000|strade|n-5|||sBo %7C x|||||||##d1,n2~~||##slink:d1,sn:n1~~|#~|||#swhy:sx~"]}
    rec = tool.records("economy", econ)["log"]
    want = {"t": 1700000000, "kind": "trade", "amount": -5, "detail": "Bo | x", "gained": [[link, 2]],
            "gave": [{"link": link, "n": 1}], "got": {}, "why": "x"}
    if len(rec) != 2 or rec[0] != want or rec[1]["amount"] != 3:
        problems.append(f"data report economy record: {rec}")
    gear = {"links": [link], "snapPack": ["n1700000100|n20||sfirst||@d1;;;;;;;;;;;;;;;sx|@;;n26.5|||||||||"]}
    snap = tool.records("gear", gear)["snapshots"]
    if snap != [{"t": 1700000100, "level": 20, "reason": "first", "items": {1: link, 16: "x"}, "stats": {"sta": 26.5}}]:
        problems.append(f"data report gear record: {snap}")
    text = tool.report({"economy": {"A-R": econ}, "gear": {"A-R": gear}}, None, "test")
    if "economy records: 1 packed, 1 tables" not in text or "gear records: 1 packed, 0 tables" not in text:
        problems.append("data report packed counts: " + text)
    return problems


def version_check():
    """version.json, the TOC's ## Version and the CHANGELOG agree (tools/version.py).
    Only in the working folder: the release package carries no version.json."""
    if ROOT != TESTS.parent:
        return []
    sys.path.insert(0, str(ROOT / "tools"))
    import version
    return version.problems()


# A plain copy (a staging folder, no .git): the checks that need git are skipped and
# reported, and the key guard scans every file of the folder instead of git's list.
def git_toplevel(folder):
    """The repository holding folder, or None when git can't answer there."""
    import subprocess
    try:
        out = subprocess.run(["git", "-C", str(folder), "rev-parse", "--show-toplevel"],
                             capture_output=True, text=True, check=True).stdout.strip()
        return pathlib.Path(out) if out else None
    except (OSError, subprocess.CalledProcessError):
        return None


IN_REPO = git_toplevel(TESTS.parent) is not None
GIT_ONLY = ("key guard's tracked-file list (every file of the folder is scanned instead)",
            "ignore lists (.gitignore / .pkgmeta / .git/info/exclude)")


def plain_key_matcher(release_sign):
    """The key guard's matcher for a plain copy, built from public keys only (the private key is never
    opened): the pinned keys of a repository reachable from the working directory, else that repository's
    Release.lua, else (no repository at all) the scanned folder's own Release.lua."""
    rs = release_sign
    raw = [rs.marker().encode()]
    if hasattr(rs, "old_fingerprint_marker"):
        raw.append(rs.old_fingerprint_marker().encode())
    if not hasattr(rs, "KeyMatcher"):
        print("note: this copy's key guard knows the key by its marker and field shape only")
        return raw

    def release_ns(text):
        if hasattr(rs, "release_ns"):
            return rs.release_ns(text)
        key = rs.read_key(text or "")
        return [key["n"]] if key else []

    usable = getattr(rs, "usable_n", lambda n: isinstance(n, int) and n > 2 and n % 2 == 1)
    ns, where = [], None
    repo = git_toplevel(pathlib.Path.cwd())
    if repo is not None:
        import subprocess
        try:
            common = pathlib.Path(subprocess.run(["git", "-C", str(repo), "rev-parse", "--git-common-dir"],
                                                 capture_output=True, text=True, check=True).stdout.strip())
            pin = (common if common.is_absolute() else repo / common) / f"{rs.name().lower()}-public-keys.txt"
            for line in pin.read_text(encoding="utf-8-sig").splitlines():
                try:
                    ns.append(int(line.strip(), 16))
                except ValueError:
                    pass
            ns = [n for n in ns if usable(n)]
            where = f"the pinned keys in {pin}" if ns else None
        except (OSError, UnicodeDecodeError, subprocess.CalledProcessError):
            ns = []
        if not ns and (repo / "Release.lua").exists():
            ns = [n for n in release_ns((repo / "Release.lua").read_text(encoding="utf-8")) if usable(n)]
            where = f"the repository's Release.lua ({repo})" if ns else None
    elif (ROOT / "Release.lua").exists():
        ns = [n for n in release_ns((ROOT / "Release.lua").read_text(encoding="utf-8")) if usable(n)]
        if ns:
            where = "the scanned folder's own Release.lua (no repository reachable)"
            print("note: key guard: no repository reachable, so the public key comes from the scanned folder's "
                  "own Release.lua, which is also being checked")
    matcher = rs.KeyMatcher(raw, ns)
    if not ns:
        matcher.unusable = ("no public key: nothing pinned, and no Release.lua key line in the repository"
                            if repo is not None else "no public key: no repository reachable and Release.lua has no key line")
    elif where and repo is not None:
        print("note: key guard: public key from " + where)
    return matcher


# The release signing key never sits where git or a package could take it:
# the working folder (what git could commit) or every file of a built package.
def key_check():
    sys.path.insert(0, str(TESTS.parent / "tools"))
    import release_sign
    if not IN_REPO:
        found, problems = plain_key_matcher(release_sign), []
        for path in ROOT.rglob("*"):
            if path.is_file():
                problems += release_sign.scan(path.relative_to(ROOT).as_posix(), path.read_bytes(), found)
        return problems
    if ROOT == TESTS.parent:
        # The tree, the hooks, and every local commit the public remote lacks (a --no-verify commit or push).
        problems = release_sign.guard_tree()
        if hasattr(release_sign, "guard_history"):
            problems += release_sign.guard_history()
        return problems
    found, problems = release_sign.needles(), []
    for path in ROOT.rglob("*"):
        if path.is_file():
            problems += release_sign.scan(path.relative_to(ROOT).as_posix(), path.read_bytes(), found)
    return problems


# The key guard recognizes the key's numbers from the public key alone, never opening the private key
# (tests/keyguard_check.py: a throwaway key in a scratch folder, never the real one).
def keyguard_check():
    sys.path.insert(0, str(TESTS))
    import keyguard_check
    return keyguard_check.problems() + keyguard_check.archive_checks() + keyguard_check.hook_checks()


# The release tool reads the public key the way the addon does: Release.lua's
# helper numbers (r2, ninv) match n, a signed zip's note checks out with them
# and names the zip's own version; a wrong helper number, a changed note or a
# version that does not match is refused. Uses the test key and test-signed
# notes of tests/scenarios_version.lua: nothing is signed here.
def release_check():
    import tempfile
    import zipfile
    sys.path.insert(0, str(TESTS.parent / "tools"))
    import release_sign as rs
    problems = []
    release = ROOT / "Release.lua"
    if release.exists():
        problems += ["Release.lua: " + x for x in rs.key_problems(rs.read_key(release.read_text(encoding="utf-8")))]
    text = (TESTS / "scenarios_version.lua").read_text(encoding="utf-8")
    key_table = re.search(r"^local KEY = (\{.*\})\s*$", text, re.M).group(1)
    note = re.search(r'^\s*\["0\.26\.0"\] = \{ v = "([^"]+)", d = "([^"]+)", s = "([^"]+)" \},\s*$', text, re.M).groups()
    name = rs.name()
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.execute((ROOT / "Signature.lua").read_text(encoding="utf-8"), name, ns)

    def release_text(key_line, note_line):
        return "local ADDON_NAME, ns = ...\n\n" + key_line + "\n" + note_line + "\n"

    good_key = "ns.RELEASE_KEY = " + key_table
    good_note = rs.note_line(*note)
    key = rs.read_key(release_text(good_key, good_note))
    if not key or rs.key_problems(key):
        problems.append("test key not read: " + str(key and rs.key_problems(key)))
        return problems
    bad_ninv = good_key.replace("ninv = %d" % key["ninv"], "ninv = %d" % (key["ninv"] ^ 2))
    r2_hex = "%0256x" % key["r2"]
    bad_r2 = good_key.replace(r2_hex, "%0256x" % ((key["r2"] + 1) % key["n"]))
    note_text = rs.note_text(note[0], note[1])
    # The Python reading agrees with the addon's own check (Signature.lua in Lua) on good and broken keys.
    for label, line, want in (("good key", good_key, True), ("wrong ninv", bad_ninv, False), ("wrong r2", bad_r2, False)):
        k = rs.read_key(release_text(line, good_note))
        lua_key = lua.eval(line.split(" = ", 1)[1])
        in_lua = ns.Signature.Verify(note_text, note[2], lua_key) is True
        in_py = rs.verify_like_addon(note_text, note[2], k)
        if in_lua != want or in_py != want:
            problems.append("%s: addon says %s, release tool says %s (want %s)" % (label, in_lua, in_py, want))
        if want == (len(rs.key_problems(k)) > 0):
            problems.append("%s: key_problems says %s" % (label, rs.key_problems(k)))
    # verify on a signed zip: a good one passes; each fault is named.
    tampered = list(note)
    tampered[2] = ("A" if note[2][0] != "A" else "B") + note[2][1:]
    cases = (
        ("good", good_key, good_note, note[0], True, None),
        ("wrong ninv", bad_ninv, good_note, note[0], False, "ninv"),
        ("wrong r2", bad_r2, good_note, note[0], False, "r2"),
        ("tampered note", good_key, rs.note_line(*tampered), note[0], False, "does not check out"),
        ("no note", good_key, "ns.RELEASE_NOTE = nil", note[0], False, "no signed note"),
        ("other version", good_key, good_note, "0.26.1", False, "0.26.1"),
    )
    with tempfile.TemporaryDirectory() as tmp:
        for label, key_line, note_line, toc_version, ok, needle in cases:
            path = pathlib.Path(tmp) / (label.replace(" ", "_") + ".zip")
            with zipfile.ZipFile(path, "w") as z:
                z.writestr(name + "/Release.lua", release_text(key_line, note_line))
                z.writestr(name + "/" + name + ".toc", "## Interface: 11509\n## Version: " + toc_version + "\n")
            found = rs.verify_package(path)
            if ok and found:
                problems.append("verify %s: %s" % (label, found))
            elif not ok and not any(needle in x for x in found):
                problems.append("verify %s: wanted a problem naming %r, got %s" % (label, needle, found))
    return problems


# Bindings.xml (read by the game from the folder) must match Brand.lua: the
# binding name, its header and the frame it clicks; the release must pack it.
def bindings_check():
    problems = []
    path = ROOT / "Bindings.xml"
    if not path.exists():
        return ["Bindings.xml is missing"]
    text = path.read_text(encoding="utf-8")
    name = ROOT.name
    want = {
        'name="' + name.upper() + '_RECRUIT_STEP"': "binding name (ns.BINDING_STEP)",
        'header="' + name.upper() + '"': "header (ns.NAME:upper())",
        name + "RecruitStep:Click()": "frame it clicks (ns.FRAME .. \"RecruitStep\")",
        'name="' + name.upper() + '_OPEN"': "binding name (ns.BINDING_OPEN)",
        name + "OpenButton:Click()": "frame it clicks (ns.FRAME .. \"OpenButton\")",
        'name="' + name.upper() + '_LOOT"': "binding name (ns.BINDING_LOOT)",
        name + "LootButton:Click()": "frame it clicks (ns.FRAME .. \"LootButton\")",
    }
    for needle, what in want.items():
        if needle not in text:
            problems.append(f"Bindings.xml: {what} should read {needle}")
    builder = ROOT / "tools" / "build_release.py"   # absent in a built package (--root dist/...)
    if builder.exists() and '"Bindings.xml"' not in builder.read_text(encoding="utf-8"):
        problems.append("tools/build_release.py does not pack Bindings.xml")
    return problems


# The look (Style.lua): colours come from its tokens or Core's safety tones,
# never picked by hand in a module, so both looks and the colorblind palette
# reach every window. A literal that equals a safety colour is the one that
# must never be hand-picked: it would not follow the colorblind setting.
SAFETY_KEYS = ("safe", "threshold", "danger", "unknown")
COLOR_CALL = re.compile(r"\b(?:SetColorTexture|SetVertexColor|SetTextColor|SetStatusBarColor)\(\s*"
                        r"([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)")
COLOR_TABLE = re.compile(r"\{\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)\s*[,}]")


def safety_colors():
    core = (ROOT / "Core.lua").read_text(encoding="utf-8")
    out = []
    for block in ("ns.COLORS", "ns.COLORBLIND_COLORS"):
        body = re.search(re.escape(block) + r"\s*=\s*\{(.*?)\n\}", core, re.S).group(1)
        for key in SAFETY_KEYS:
            m = re.search(r"\b" + key + r"\s*=\s*\{\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)", body)
            if m:
                out.append((block + "." + key, tuple(float(x) for x in m.groups())))
    return out


def code_lines(f):
    for n, line in enumerate((ROOT / f).read_text(encoding="utf-8").splitlines(), 1):
        yield n, line, line.split("--", 1)[0]


def look_check():
    problems = []
    colors = safety_colors()
    if len([c for c in colors if c[0].endswith(".unknown")]) != 2:
        problems.append("Core.lua: unknown missing from ns.COLORS or ns.COLORBLIND_COLORS")
    for f in toc_files():
        if not f.endswith(".lua"):
            continue
        for n, line, code in code_lines(f):
            if f != "Style.lua" and re.search(r"\bSetBackdrop\w*\b|\bBackdropTemplate\b", code):
                problems.append(f"{f}:{n} hand-rolls a backdrop (use Style.Surface / Style.Border): {line.strip()}")
            if f in ("Style.lua", "Core.lua"):
                continue
            for m in list(COLOR_CALL.finditer(code)) + list(COLOR_TABLE.finditer(code)):
                rgb = tuple(float(x) for x in m.groups())
                for name, c in colors:
                    if all(abs(a - b) < 0.011 for a, b in zip(rgb, c)):
                        problems.append(f"{f}:{n} picks the safety colour {name} by hand "
                                        f"(use ns.GetColor / ns.ColorCode): {line.strip()}")
    return problems


# Unknown is never shown as safe: every "? yd", "PvP: ?" and "? HP" the addon
# writes is in the unknown tone (ns.ColorCode("unknown"), ns.UnknownText, or a
# tooltip line / tag with the tone "unknown") on the same line. In OverviewUI.lua
# its own Unknown() helper counts too, while that helper builds the text from
# ns.ColorCode("unknown").
UNKNOWN_LITERAL = re.compile(r'"[^"]*(\? yd|PvP: \?|\? HP)[^"]*"')
UNKNOWN_TONED = re.compile(r'ColorCode\("unknown"\)|UnknownText\(|"unknown"')
UNKNOWN_HELPER = re.compile(r'(?<![\w.:])Unknown\("')


def unknown_helper_toned(f):
    """OverviewUI.lua's local Unknown(text) passes only while its body adds the unknown tone."""
    text = open(f, encoding="utf-8").read().replace("\r\n", "\n")
    m = re.search(r'local function Unknown\(text\)(.*?)\nend', text, re.S)
    return bool(m and 'ns.ColorCode("unknown") .. text' in m.group(1))


def unknown_check():
    problems = []
    for f in toc_files():
        if not f.endswith(".lua"):
            continue
        helper = pathlib.Path(f).name == "OverviewUI.lua" and unknown_helper_toned(f)
        for n, line, code in code_lines(f):
            toned = UNKNOWN_TONED.search(code) or (helper and UNKNOWN_HELPER.search(code))
            if UNKNOWN_LITERAL.search(code) and not toned:
                problems.append(f"{f}:{n} shows a hidden value without the unknown tone: {line.strip()}")
    return problems


# Secure buttons: the ones a macro, a key binding or the game's secure code
# can name. Their set and names stay as they are (a rename breaks players'
# macros and bindings). Recorded before the look work; change only on purpose.
SECURE_FRAMES = sorted([
    ("FishingGear.lua", 'ns.FRAME .. "FishingLureButton"'),
    ("FishingGear.lua", 'ns.FRAME .. "FishingLureAgainButton"'),
    ("FishingSafety.lua", 'ns.FRAME .. "FishingSwapButton"'),
    ("FishingSafety.lua", 'ns.FRAME .. "FishingWeaponRowButton"'),
    ("Panel.lua", "nil"),
])
# Named frames a macro or a binding clicks (not secure templates, same rule).
CLICKED_FRAMES = [("Guild.lua", 'CreateFrame("Button", ns.FRAME .. "RecruitStep", UIParent)'),
                  ("AHHelper.lua", '_G[ns.FRAME .. "AHNextButton"] = next'),
                  ("Navigation.lua", 'CreateFrame("Button", ns.FRAME .. "OpenButton", UIParent)'),
                  ("Navigation.lua", 'CreateFrame("Button", ns.FRAME .. "LootButton", UIParent)')]
SECURE_CREATE = re.compile(r'CreateFrame\s*,?\s*\(?\s*"Button"\s*,\s*(ns\.FRAME \.\. "\w+"|nil)\s*,[^\n]*"SecureActionButtonTemplate"')


def secure_check():
    problems, found = [], []
    for f in toc_files():
        if not f.endswith(".lua"):
            continue
        for n, line, code in code_lines(f):
            if "SecureActionButtonTemplate" in code:
                m = SECURE_CREATE.search(code)
                if not m:
                    problems.append(f"{f}:{n} a secure button made another way: {line.strip()}")
                    continue
                found.append((f, m.group(1)))
    if sorted(found) != SECURE_FRAMES:
        problems.append("secure buttons changed: " + repr(sorted(found)) + " (expected " + repr(SECURE_FRAMES) + ")")
    for f, needle in CLICKED_FRAMES:
        if needle not in (ROOT / f).read_text(encoding="utf-8"):
            problems.append(f"{f}: the frame a macro or binding clicks is gone or renamed ({needle})")
    return problems


# Selling: only Sell junk (Market.lua) uses a bag item, slot by slot from its
# own list; nothing calls the game's sell-all-junk shortcut. (A use of a bag
# item at an open vendor sells it: the fishing lure buttons stand down there,
# checked by sell_junk_no_other_use.)
CONTAINER_USE = re.compile(r"\bUseContainerItem\s*\(|pcall\(\s*[\w.]*UseContainerItem\b")
SELL_ALL = re.compile(r"\bSellAllJunkItems\b|\bC_MerchantFrame\b")


def container_check():
    problems = []
    for f in toc_files():
        if not f.endswith(".lua"):
            continue
        for n, line, code in code_lines(f):
            if SELL_ALL.search(code):
                problems.append(f"{f}:{n} the game's sell-all shortcut (Sell junk sells from its own list): {line.strip()}")
            if f != "Market.lua" and CONTAINER_USE.search(code) and "hooksecurefunc" not in code:
                problems.append(f"{f}:{n} uses a bag item outside Sell junk (at a vendor that sells it): {line.strip()}")
    return problems


# Hidden (secret) values, from the source (tests/raw_check.py): a name ending in
# Raw holds S.CallRaw's hidden result and is never read (truth test, comparison,
# arithmetic, '..', '#', tostring, indexing, a table key); "-- raw-ok: <reason>"
# on the line lets one through. The checker's own fixture runs first. The
# guard-based rule B is advisory: printed, never failing.
def shipped_lua():
    files = [f for f in toc_files() if f.lower().endswith(".lua")]
    side = ROOT / (ROOT.name + "_Archive")
    toc = side / f"{ROOT.name}_Archive.toc"
    if toc.exists():
        for line in toc.read_text(encoding="utf-8").splitlines():
            line = line.strip().replace("\\", "/")
            if line and not line.startswith("#") and line.lower().endswith(".lua"):
                files.append(side.name + "/" + line)
    return files


def raw_check():
    sys.path.insert(0, str(TESTS))
    import raw_check as rc
    fixture = rc.self_test()
    failures, advisories = rc.check(ROOT, shipped_lua())
    return fixture + failures, advisories


# Range checks the game refuses in combat (ADDON_ACTION_BLOCKED, while pcall
# says ok): the item and interact checks are named only inside Core.lua
# RunChecker, which answers nil for them while ns.RangeChecksRefused(). Any
# other mention (a call, an alias, C_Item["IsItemInRange"]) is refused, so no
# path around the guard exists. Comments do not count. Two lines may name them:
#   Compat.lua   the alias ns.IsItemInRange (C_Item's or the old global);
#   Core.lua     BuildRangeCheckers' presence test "if CheckInteractDistance then":
#                it only asks whether the function exists (no call), and the
#                interact checker it adds runs through RunChecker.
RANGE_REFUSED_NAME = re.compile(r"IsItemInRange|CheckInteractDistance")
RANGE_ALLOWED = {
    ("Compat.lua", None, "ns.IsItemInRange = (C_Item and C_Item.IsItemInRange) or IsItemInRange"),
    ("Core.lua", "function ns.BuildRangeCheckers(", "if CheckInteractDistance then"),
}


# RunChecker's third argument skips its own ask of ns.RangeChecksRefused(); only
# an explicit true does. Only ns.ProbeUnitRange may pass it, and only as
# `allowed`, set from its own ask in that same call. Every other call passes two
# arguments, and a RunChecker name that is not a call (an alias) is refused.
RUNCHECKER_NAME = re.compile(r"\bRunChecker\b")
RUNCHECKER_EXPORT = ("Core.lua", "ns.RunChecker = RunChecker")
PROBE_FUNC = "function ns.ProbeUnitRange("
PROBE_ALLOWED_SET = "local allowed = not refused"
PROBE_REFUSED_SET = {"local refused = ns.SyncRangeRefusal()", "local refused = ns.RangeChecksRefused()"}


def call_args(code, start):
    """Top-level arguments of the call whose '(' is code[start]; None if not closed on the line."""
    depth, args, cur, i = 0, [], "", start
    while i < len(code):
        ch = code[i]
        if ch in "\"'":
            j = code.find(ch, i + 1)
            if j < 0:
                return None
            cur += code[i:j + 1]
            i = j + 1
            continue
        if ch in "({[":
            depth += 1
            if depth == 1:
                i += 1
                continue
        elif ch in ")}]":
            depth -= 1
            if depth == 0:
                args.append(cur.strip())
                return [] if args == [""] else args
        elif ch == "," and depth == 1:
            args.append(cur.strip())
            cur = ""
            i += 1
            continue
        cur += ch
        i += 1
    return None


def runchecker_arg_problems(f, n, line, code, func):
    out = []
    in_probe = f == "Core.lua" and func == PROBE_FUNC
    if (f, code.strip()) == RUNCHECKER_EXPORT:
        return out
    if in_probe and re.search(r"\ballowed\s*=[^=]", code) and code.strip() != PROBE_ALLOWED_SET:
        out.append(f"{f}:{n} ns.ProbeUnitRange sets `allowed` other than from its own ask "
                   f"({PROBE_ALLOWED_SET}): {line.strip()}")
    if in_probe and re.search(r"\brefused\s*=[^=]", code) and code.strip() not in PROBE_REFUSED_SET:
        out.append(f"{f}:{n} ns.ProbeUnitRange sets `refused` other than from its own ask: "
                   f"{line.strip()}")
    for m in RUNCHECKER_NAME.finditer(code):
        rest = code[m.end():]
        paren = m.end() + len(rest) - len(rest.lstrip())
        if not rest.lstrip().startswith("("):
            out.append(f"{f}:{n} names RunChecker without calling it (an alias would skip the "
                       f"third-argument rule): {line.strip()}")
            continue
        args = call_args(code, paren)
        if args is None:
            out.append(f"{f}:{n} RunChecker call not closed on one line (its arguments cannot be "
                       f"checked): {line.strip()}")
        elif len(args) > 2 and not (in_probe and args[2:] == ["allowed"]):
            out.append(f"{f}:{n} RunChecker gets a third argument outside ns.ProbeUnitRange's own "
                       f"`allowed` (it skips the combat refusal ask): {line.strip()}")
    return out


# Pings: the game takes a ping only from the player's own key or click, and an
# addon that asks for one or listens for the ping events is refused (and on
# Forever the realm hides them). TALOD neither calls C_Ping nor names a PING
# event, in any shipped file; comments do not count.
PING_NAME = re.compile(r"\bC_Ping\b|[\"']PING\w*[\"']")


def ping_check():
    problems = []
    for f in shipped_lua():
        for n, line, code in code_lines(f):
            if PING_NAME.search(code):
                problems.append(f"{f}:{n} asks for a ping or names a ping event (refused): {line.strip()}")
    return problems


def range_check():
    problems = []
    for f in toc_files():
        if not f.endswith(".lua"):
            continue
        func = None
        for n, line, code in code_lines(f):
            if not code.startswith((" ", "\t")):
                if code.startswith(("local function ", "function ")):
                    func = code.split(")", 1)[0].split("(", 1)[0] + "("
                    func = func.replace("local function ", "function ")
                elif code.startswith("end"):
                    func = None
            if f == "Core.lua" and func == "function RunChecker(":
                continue
            problems += runchecker_arg_problems(f, n, line, code, func)
            if not RANGE_REFUSED_NAME.search(code):
                continue
            if (f, None, code.strip()) in RANGE_ALLOWED or (f, func, code.strip()) in RANGE_ALLOWED:
                continue
            problems.append(f"{f}:{n} names an item or interact range check outside Core.lua RunChecker "
                            f"(refused in combat): {line.strip()}")
    return problems


# One list of what stays out: every .gitignore pattern is in .pkgmeta's ignore
# (the CurseForge packager), the build refuses a path either one names (read
# from both files at build time), and the local-only files of
# .git/info/exclude are never named in either tracked file nor in the build
# script (plain or as a regular expression).
def ignore_check():
    if not IN_REPO:   # a plain copy: info/exclude is git's (reported as skipped)
        return []
    builder = ROOT / "tools" / "build_release.py"
    if not builder.exists() or not (ROOT / ".gitignore").exists():   # a built package (--root dist/...)
        return []
    import importlib.util
    spec = importlib.util.spec_from_file_location("talod_build_release", builder)
    b = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(b)
    problems = []
    git, pkg = b.gitignore_patterns(ROOT), b.pkgmeta_ignores(ROOT)
    if not git or not pkg:
        return [".gitignore or .pkgmeta ignore list is empty or unreadable"]

    def samples(pattern):
        stem = pattern.strip("/").replace("*", "x")
        inner = stem + "/sample.lua"
        out = [inner] if pattern.endswith("/") else [stem, inner]
        if "/" not in pattern.strip("/"):          # matches at any depth
            out += ["sub/" + s for s in out]
        return out

    for pat in git:
        if pat.rstrip("/") not in pkg:
            problems.append(f".gitignore {pat} is not in .pkgmeta ignore")
        for path in samples(pat):
            if not any(b.pkgmeta_match(path, e) for e in pkg):
                problems.append(f".gitignore {pat}: .pkgmeta does not keep {path} out")
            if not b.ignored(path, ROOT):
                problems.append(f".gitignore {pat}: the build would pack {path}")
    for entry in pkg:
        for path in (entry.replace("*", "x"), entry.replace("*", "x") + "/sample.lua"):
            if not b.ignored(path, ROOT):
                problems.append(f".pkgmeta {entry}: the build would pack {path}")
    exclude = b.exclude_file()
    if exclude.exists():
        texts = {name: (ROOT / name).read_text(encoding="utf-8")
                 for name in (".gitignore", ".pkgmeta", "tools/build_release.py")}
        for line in exclude.read_text(encoding="utf-8").splitlines():
            local = line.strip().rstrip("/")
            if not local or local.startswith("#"):
                continue
            for name, text in texts.items():
                if local in text or re.escape(local) in text:
                    problems.append(f"{name} names a local-only file of .git/info/exclude ({local}); it stays out through info/exclude alone")
    return problems


# The package word scan lets two game names through, exactly as written and in
# the generated loot data file only (as packed: LootData.lua or TALOD/LootData.lua).
# Anything else the scan forbids still fails there, and either name anywhere
# else fails, including the archive folder and player-facing text.
# Lua 5.1's own globals the addon may read (the game's are in tests/game_globals.txt).
LUA_GLOBALS = {"_G", "assert", "collectgarbage", "coroutine", "error", "getmetatable", "ipairs", "loadstring",
               "math", "next", "pairs", "pcall", "print", "rawequal", "rawget", "rawset", "select", "setmetatable",
               "string", "table", "tonumber", "tostring", "type", "unpack", "xpcall"}
# Globals the addon may define (the addon's naming conventions): the saved data, slash commands, the
# compartment function, frames and the key binding's names. Popups are a field of
# StaticPopupDialogs, not a global.
OWN_GLOBALS = re.compile(r"^(TALODDB|SLASH_TALOD\w*|TALOD_OnAddonCompartmentClick|TALOD\w*|"
                         r"BINDING_HEADER_TALOD|BINDING_NAME_TALOD_\w*)$")


def lua_global_access(blob):
    """(kind, name, line) of every GETGLOBAL / SETGLOBAL in a Lua 5.1 string.dump."""
    if blob[:5] != b"\x1bLua\x51":
        raise ValueError("not a Lua 5.1 chunk")
    si, ss, si_, sn = blob[7], blob[8], blob[9], blob[10]
    pos = [12]

    def take(n):
        v = blob[pos[0]:pos[0] + n]
        pos[0] += n
        return v

    def num(size):
        return int.from_bytes(take(size), "little")

    def text():
        n = num(ss)
        return take(n)[:-1].decode("utf-8", "replace") if n else None

    found = []

    def function():
        text()
        num(si), num(si)
        take(4)   # upvalues, parameters, vararg, stack size
        code = [num(si_) for _ in range(num(si))]
        consts = []
        for _ in range(num(si)):
            kind = take(1)[0]
            if kind == 1:
                take(1)
            elif kind == 3:
                take(sn)
            consts.append(text() if kind == 4 else None)
        for _ in range(num(si)):
            function()
        lines = [num(si) for _ in range(num(si))]
        for _ in range(num(si)):
            text(), num(si), num(si)
        for _ in range(num(si)):
            text()
        for pc, ins in enumerate(code):
            op = ins & 0x3F
            if op in (5, 7):   # OP_GETGLOBAL, OP_SETGLOBAL
                found.append(("reads" if op == 5 else "writes", consts[ins >> 14], lines[pc] if lines else 0))

    function()
    return found


def globals_check():
    """Every Lua file in the TOC, compiled: a read or write of a global that is neither
    Lua's, the game's (tests/game_globals.txt) nor one the addon may define fails
    (a missing `local` reads a global that is nil, or whatever another addon left)."""
    allowed = set(LUA_GLOBALS)
    for line in (TESTS / "game_globals.txt").read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            allowed.add(line)
    lua = lua51.LuaRuntime(encoding=None, unpack_returned_tuples=True)
    dump = lua.eval("function(src, name) local f, e = loadstring(src, name) "
                    "if not f then return nil, e end return string.dump(f) end")
    problems = []
    for rel in toc_files():
        if not rel.lower().endswith(".lua"):
            continue
        out = dump((ROOT / rel).read_bytes(), ("@" + rel).encode())
        blob, err = out if isinstance(out, tuple) else (out, None)
        if blob is None:
            problems.append(f"{rel}: does not compile: {err.decode('utf-8', 'replace')}")
            continue
        for kind, name, line in lua_global_access(bytes(blob)):
            if name not in allowed and not OWN_GLOBALS.match(name or ""):
                problems.append(f"{rel}:{line} {kind} the undeclared global `{name}` (a missing local?)")
    return problems


def game_names_check():
    builder = ROOT / "tools" / "build_release.py"
    if not builder.exists():   # a built package (--root dist/...)
        return []
    import importlib.util
    spec = importlib.util.spec_from_file_location("talod_build_release_names", builder)
    b = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(b)
    j = "".join
    names = [j(["Ser", "ena Bloodfeather"]), j(["Co", "dex of Defense"])]
    word = j(["co", "pilot"])
    problems = []
    if set(b.GAME_NAMES) != {"LootData.lua"}:
        problems.append(f"GAME_NAMES covers {sorted(b.GAME_NAMES)}, not LootData.lua alone")
    both = "\n".join(f'name = "{n}",' for n in names)
    for path in ("LootData.lua", b.PACKAGE + "/LootData.lua"):
        if b.leaks_in(path, both):
            problems.append(f"{path}: the two game names are refused")
        if not b.leaks_in(path, both + f"\n-- {word}"):
            problems.append(f"{path}: an extra forbidden word on its own line passes")
        for n in names:
            if not b.leaks_in(path, f'name = "{n}", -- {word}'):
                problems.append(f"{path}: a forbidden word next to {n[:3]}... passes")
            for variant in (n.lower(), n.upper(), n + "s", "X" + n):
                if not b.leaks_in(path, f'name = "{variant}",'):
                    problems.append(f"{path}: a variant of {n[:3]}... passes")
    others = ("Loot.lua", "LootUI.lua", "Probe.lua", "sub/LootData.lua", b.ARCHIVE + "/LootData.lua",
              b.PACKAGE + "/" + b.ARCHIVE + "/LootData.lua", "LootData.lua.txt", "XLootData.lua", "CHANGELOG.md")
    for path in others:
        for n in names:
            if not b.leaks_in(path, f'name = "{n}",'):
                problems.append(f"{path}: {n[:3]}... passes outside LootData.lua")
    # Player-facing text: every shipped file but the loot data, and the version summaries.
    texts = [f for f in toc_files() if f != "LootData.lua"] + ["CHANGELOG.md", "README.md", "ChangelogData.lua"]
    texts += [str(p.relative_to(ROOT)) for p in sorted((ROOT / "changelogs").glob("*.md"))]
    for rel in texts:
        path = ROOT / rel
        if path.exists() and path.suffix.lower() not in b.SKIP_SUFFIXES:
            text = path.read_text(encoding="utf-8", errors="replace")
            for n in names:
                if n.lower() in text.lower():
                    problems.append(f"{rel} names {n[:3]}...: the exemption is for the loot data only")
    return problems


def bundle_check(folder, verbose):
    """session_check.py check on every bundle the scenarios wrote, and its receipt
    codes against the addon's (<name>.codes). Returns failures and bundles checked."""
    import subprocess
    bad = 0
    names = sorted(f for f in os.listdir(folder) if f.endswith(".txt")) if os.path.isdir(folder) else []
    flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    for f in names:
        path = os.path.join(folder, f)
        c = subprocess.run([sys.executable, str(TESTS / "session_check.py"), "check", path], capture_output=True,
                           text=True, creationflags=flags)
        if c.returncode != 0:
            print("SESSION FAIL", f, (c.stdout + c.stderr).strip())
            bad += 1
            continue
        codes = os.path.join(folder, f[:-4] + ".codes")
        if os.path.exists(codes):
            r = subprocess.run([sys.executable, str(TESTS / "session_check.py"), "receipt", path], capture_output=True,
                               text=True, creationflags=flags)
            theirs = dict(l.split(None, 1) for l in r.stdout.splitlines() if l.strip())
            ours = dict(l.split(None, 1) for l in open(codes, encoding="utf-8").read().splitlines() if l.strip())
            both = [k for k in theirs if k in ours]
            differ = [k for k in both if theirs[k].strip() != ours[k].strip()]
            if r.returncode != 0 or not both or differ:
                print("SESSION FAIL", f, "receipt codes differ:", differ or r.stdout.strip())
                bad += 1
                continue
        if verbose:
            print("     bundle " + f + ": checker OK")
    if names:
        print(("PASS " if not bad else "FAIL ") + "session_bundles_checked (%d)" % len(names))
    return bad, len(names)


def main():
    verbose = "-v" in sys.argv
    failures = 0
    if not IN_REPO:
        print("SKIP git-only checks (no repository here): " + "; ".join(GIT_ONLY))
    for problem in toc_check():
        print("TOC  FAIL", problem)
        failures += 1
    for problem in outbox_check():
        print("OUTBOX FAIL", problem)
        failures += 1
    for problem in brand_check():
        print("BRAND FAIL", problem)
        failures += 1
    for problem in tooltip_check():
        print("TOOLTIP FAIL", problem)
        failures += 1
    for problem in menu_check():
        print("MENU FAIL", problem)
        failures += 1
    for problem in viewer_check() + fishing_viewer_check() + data_report_check():
        print("VIEWER FAIL", problem)
        failures += 1
    for problem in bindings_check():
        print("BINDINGS FAIL", problem)
        failures += 1
    for problem in key_check():
        print("KEY  FAIL", problem)
        failures += 1
    for problem in keyguard_check():
        print("KEYGUARD FAIL", problem)
        failures += 1
    # The session bundle checker's own cases (tests/session_check.py, written from the format specs).
    import subprocess
    check = subprocess.run([sys.executable, str(TESTS / "session_check.py"), "--self-test"], capture_output=True,
                           text=True, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    if check.returncode != 0:
        print("SESSION FAIL", (check.stdout + check.stderr).strip())
        failures += 1
    for problem in release_check():
        print("RELEASE FAIL", problem)
        failures += 1
    for problem in version_check():
        print("VERSION FAIL", problem)
        failures += 1
    for problem in look_check():
        print("LOOK FAIL", problem)
        failures += 1
    for problem in unknown_check():
        print("UNKNOWN FAIL", problem)
        failures += 1
    for problem in secure_check():
        print("SECURE FAIL", problem)
        failures += 1
    for problem in container_check():
        print("SELL FAIL", problem)
        failures += 1
    raw_problems, raw_notes = raw_check()
    for problem in raw_problems:
        print("RAW  FAIL", problem)
        failures += 1
    for note in raw_notes:
        print("RAW  note (advisory)", note)
    for problem in ignore_check():
        print("IGNORE FAIL", problem)
        failures += 1
    for problem in range_check():
        print("RANGE FAIL", problem)
        failures += 1
    for problem in ping_check():
        print("PING FAIL", problem)
        failures += 1
    for problem in game_names_check():
        print("NAMES FAIL", problem)
        failures += 1
    for problem in globals_check():
        print("GLOBALS FAIL", problem)
        failures += 1
    # --only a,b: just these scenarios (checks above still run; cross-version skipped).
    only = sys.argv[sys.argv.index("--only") + 1].split(",") if "--only" in sys.argv else None
    names = [n for n in SCENARIOS if n in only] if only else SCENARIOS
    net_only = [n for n in only if n.startswith("version_net")] if only else None
    if only:
        for n in only:
            if n not in SCENARIOS and not n.startswith("version_net"):
                print("FAIL " + n + " (no such scenario)")
                failures += 1
    total = len(names) + (len([n for n in only if n not in SCENARIOS and not n.startswith("version_net")]) if only else 0)
    # The bundle scenarios write every bundle the addon built here; each one
    # then goes through the independent checker (TALOD_BUNDLE_DIR set by hand
    # keeps them where it points).
    import shutil, tempfile
    bundle_dir = os.environ.get("TALOD_BUNDLE_DIR") or ""
    bundle_tmp = None
    if not bundle_dir:
        bundle_tmp = bundle_dir = tempfile.mkdtemp(prefix="talod-bundles-")
        os.environ["TALOD_BUNDLE_DIR"] = bundle_dir
    for name in names:
        if name == REPLY_SAMPLES_SCENARIO and reply_samples() is None:
            print("SKIP " + name + " (no --replies file)")
            total -= 1
            continue
        ok, err = run(name, verbose)
        print(("PASS " if ok else "FAIL ") + name + ("" if ok else "\n     " + err))
        failures += 0 if ok else 1
    nb, ran = bundle_check(bundle_dir, verbose)
    failures, total = failures + nb, total + ran
    if bundle_tmp:
        del os.environ["TALOD_BUNDLE_DIR"]
        shutil.rmtree(bundle_tmp, ignore_errors=True)
    # Saved data across the update from the last release and back, and
    # /reloads during the copy (tests/cross_version.py). --no-cross skips it.
    if "--no-cross" not in sys.argv and not only:
        sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))   # also when run through a wrapper
        import cross_version
        out = cross_version.check(ROOT)
        if isinstance(out, str):
            print("SKIP cross_version: " + out)
        else:
            for name, ok, err in out:
                print(("PASS " if ok else "FAIL ") + name + ("" if ok else "\n     " + err))
                failures += 0 if ok else 1
            total += len(out)
    # The version channel with several copies, old and new (tests/version_net.py).
    # --no-net skips it; --only version_net_<case> runs just that case.
    if "--no-net" not in sys.argv and (not only or net_only):
        sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
        import version_net
        for name, ok, msg in version_net.check(ROOT, net_only or None):
            if ok is None:
                print("SKIP " + name + ": " + msg)
                continue
            print(("PASS " if ok else "FAIL ") + name + ("" if ok else "\n     " + msg))
            failures += 0 if ok else 1
            total += 1
    print(f"\n{total - failures if failures <= total else 0} passed, {failures} failed")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
