"""Saved data across an update and back (tests/run.py runs it; also on its own):

    python tests/cross_version.py              # the checks below, against the commit in BASE
    python tests/cross_version.py --survey     # what each old scenario leaves in the saved table

An update may arrive by a plain /reload, even one that loads some files of the
old version and some of the new while they are being copied. So:
  (a) the old version plays a session on a rich saved file (built from the old
      version's own scenarios) and logs out;
  (b) the new version loads that file with its new texture files missing (a
      /reload does not see them): no error, every page, tab and view builds,
      and after its logout every key holds what the old version would have
      left itself (only the new settings with their defaults are added);
  (c) the old version loads what the new one saved: no error, its pages build,
      nothing is lost or changed (the new settings stay for the way back);
  (d) a second load of the new version on (c) ends where it would have without
      the trip back;
  (e) mixed loads: the new version with one old file, the old one with one new
      file, and quarter / half / three-quarter copied sets (in load order and
      by name): whatever breaks, the stores (every Store.DEFS key, the
      character table, the archive) are left as a whole version would leave
      them, and a full new load afterwards ends where it would have without
      the mixed one. With the TOC still old (it is copied last) nothing else
      changes either; with the new TOC beside an old file that fails to load,
      that module's settings go back to their defaults (set aside in
      store.quarantine), never a store.
  (h) the packed stores (economy, gear: store v3 since 0.33.0) on a trip
      old -> new -> old -> new: every record the old version had comes back,
      the old version parks the packed stores untouched, and what it gathered
      meanwhile is merged back; with every mixed set before the last load.
      The groups store (v3 since 0.36.0) takes the same trip: the old
      version parks it whole, the new one merges back what it gathered.
  (k) Sell junk's Always sell / Never sell lists (the marks in sellJunkMarks,
      the dates beside them in the store sellJunkMarkedAt): each old version
      (BASE and OLD_ALSO) loads them with every page open and keeps both as
      they were; the new version again reads them unchanged.
  (l) gear records keyed by links with the link level of their day (every
      version before 0.35.0 saved them so): the old version records a
      character's gear and bags at link level 19, the new one loads that file
      with the same items read at level 20: no new ledger change, no new
      acquired record (the old version on the same file does record them: the
      case is a real one).
  (j) whisper delivery marks (a recruit's sentOk, a chat line's ok; the cold
      string's field appended last): the old version (BASE, and each of
      OLD_ALSO) loads them with every page open and keeps them, a cold string
      byte for byte. The mixed loads (e) run on a file holding them.
  (l) one character on two numbers (a bare "First" key beside its full key,
      the same GUID, as 0.36.5 and earlier left it on Forever): the new
      version joins them; SPLIT_BASE plays a blind session on the joined file
      (it writes under the bare key again) and leaves chars.alias and
      chars.surnameLog as they were; the new version joins that again.
Packed records are compared as records (tests/cross_version.lua XV.Unpack
reads them on its own); the update's own notes in store (v3, legacy lines)
are left out of the comparisons. A store parked whole by the old version
(packed, or at a newer version: groups) is compared in (d) and (h), not (c).
(a) to (d) run on both clients (Era, Forever). The old version is read from
git (`git archive BASE`, then BASE_PATCH applied to it when set); without git
or the commit (a release package) the check says SKIP. Update BASE (and the two
versions) at each release.
"""
import io
import pathlib
import re
import subprocess
import sys
import tarfile
import tempfile

from lupa import lua51

TESTS = pathlib.Path(__file__).resolve().parent
REPO = TESTS.parent
# The version players run before this update (what a /reload replaces).
BASE = "07ad8be"
BASE_PATCH = None   # alpha's base needs no patch (int2's cross_version_base.patch was for its own base)
OLD_VERSION, NEW_VERSION = "0.34.4", "0.34.10"
# Other old versions that must read what this one saves ((j) only): commit, version.
OLD_ALSO = [("07ad8be", "0.34.4"), ("d379cd0", "0.34.3"), ("0bb8351", "0.34.0"), ("e49c5ed", "0.33.1"), ("a2d5314", "0.34.1"), ("b812bdf", "0.34.2"), ("d95d5dc", "0.34.2")]
FIXED_NOW = 1790000000
VERBOSE = "-v" in sys.argv

# Keys the new version adds, with their defaults (None: set at login, any
# value). Anything else it adds, drops or changes is a failure. 0.34.5 adds
# none (its holder log versionChannels[realm|faction].w / wg sits inside a key
# 0.34.3 added). 0.34.4 added sellJunkGrayDefault and switched sellJunkQuality.
# 0.34.6 adds none; 0.34.7 adds the group announcement settings (Groups.lua); 0.34.8,
# 0.34.9 and 0.34.10 add none. The next version adds the Overview settings
# (Core.lua); its two tables hold edits and the selected tab, so any value.
# 0.36.0 adds guildChatRecord (GuildChat.lua, off by default). 0.41.0 adds
# ahMineGroup (AuctionDesk.lua, off) and alertCrowd (Core.lua, on). 0.44.0 adds
# introSeen (Options.lua, the settings tour: false until it is closed once).
# Loot release B adds the gains, simulator and Best in Slot settings and the dungeon entrance
# pins (LootPins.lua). The guild bank gifts add guildBankRecord (GuildBank.lua, off by default).
# The ten-minute roster reads add guildTrackRecord (GuildTrack.lua, off by default).
# The release after 0.54.0 turns both on by default and once on older saves (guildBankRecordOn, guildTrackRecordOn).
# 0.50.0 adds craftQueue (CraftTrack.lua, the crafting queue per character: empty until used).
NEW_KEYS = {"ahQueuePanel": "true", "mailCollectPanel": "true", "craftQueue": None, "introSeen": "false", "lootTipGain": "true", "lootRollAdvice": "true", "lootSimSpeed": '"smooth"', "lootSimAuto": "true",
            "lootRateBy": '"simulator"', "lootSimBar": "true", "lootMapPins": "true",
            "ahMineGroup": "false", "alertCrowd": "true", "guildChatRecord": "false", "guildBankRecord": "true", "guildTrackRecord": "true", "guildBankRecordOn": "true", "guildTrackRecordOn": "true", "groupsAnnounce": "false", "groupsAnnounceOom": "true", "groupsAnnounceOomPct": "10",
            "groupsAnnounceDrink": "true", "groupsAnnounceEat": "false", "groupsAnnounceRaid": "false",
            "groupsAnnounceInstance": "true",
            "overviewNPCs": "false", "overviewSuggest": "false", "overviewDropWindow": "3",
            "overviewTabs": None, "overviewTab": None,
            # 0.47.0: not a setting but written at every logout (the bags read for TALOA,
            # Holdings.lua): only its presence is checked, and that the old version keeps it.
            "holdings": None}

# Stores the new version adds (Store.DEFS; an unversioned store is written as
# version 2): their version line in store.v is the only trace they leave until
# something is written to them. 0.34.5 adds none; 0.36.0 adds guildChat
# (written only while an officer keeps guild chat); the Loot simulator adds lootSim (its runs);
# 0.47.0 adds holdings (bags, bank and mailbox per character, for TALOA).
NEW_STORES = ("guildChat", "lootSim", "holdings")

# Stores whose packed form is newer than the old version reads (it parks them
# whole). 0.34.1 already reads economy and gear packed (store v3): none now.
PACKED = ()

# Stores at a version newer than the old version reads, not packed: it parks
# them whole too and the new version merges back what it gathered meanwhile
# (cross_version.lua XV.WithoutMerged). 0.36.0: groups v3 (its export fields;
# Groups.MergeOlder).
NEWER = ("groups",)
# Every store the old version parks whole.
PARKS = tuple(PACKED) + NEWER

# Checked on its own: it must stay empty.
SKIP_TOP = {"errorLog"}

# Each key of the rich file from the old scenarios that fill it (merged: maps
# key by key, of two lists the longer); every other key from the richest of
# these runs. Short enough to stay fast.
FIXTURE = {
    "players": ["alert_rules", "vanish_heuristic"],
    "journal": ["alert_rules", "vanish_heuristic"],
    "census": ["guild_recruit", "groups_raid_and_short"],
    "gear": ["gear_ledger", "gear_conditions", "enhance_view"],
    "skills": ["skills_forever_professions", "crafting_log", "skills_c_skillinfo"],
    "economy": ["econ_r5_sell_rate_effective", "economy_tracking", "auction_post_item_quantity"],
    "prices": ["large_data_background", "price_chart"],
    "ladders": ["large_data_background", "auction_desk_modern"],
    "ahOwned": ["auction_desk_ladder"],
    "ahBids": ["econ_stats_pages"],
    "ahScanLog": ["ah_helper_modern"],
    "ahFullScan": ["ah_helper"],
    "fishing": ["fishing_lure_id", "fishing_goals_checklist", "fishing_safety_targeting"],
    "craftTrack": ["crafttrack_reagent_bag"],
    "fishSwap": ["fishing_safety_weapon_row"],
    # Live and cold recruits with the text dictionary, the event log, replies.
    "guild": ["pack_recruits", "guild_recruiters", "lag_recruit_order", "guild_whisper_queue"],
    "guildActivity": ["store_seal"],
    "groups": ["groups_party_record", "groups_raid_and_short"],
    "guildShare": ["store_guild_member_sends_seals"],
    "audit": ["audit_share_officer", "audit_flags"],
    "chars": ["store_chars_and_tags"],
    # The legacy log, set-asides and a store parked by a newer version.
    "store": ["store_legacy"],
    "guildMessages": ["version_updated"],
    "guildMyNames": ["guild_forever_split_names"],
    "profPlanTargets": ["profession_plan"],
    "profPlanFrom": ["profession_plan"],
    "profPlanExcluded": ["craft_costs_unknown_price"],
    "navPos": ["navigation"],
    "<archive>": ["archive_prices_come_back", "archive_waits_then_moves", "archive_guild_events",
                  "archive_commands_and_page"],
}
# Settings away from their defaults (each must come back as it was).
SETTINGS = {
    "colorblind": "true", "panelScale": "1.25", "panelRows": "7", "alertSoundChoice": '"raid"',
    "minimapAngle": "33", "enhanceHidden": '{["Tailoring"]=true,}', "enhanceMineOnly": "true",
    "journalMax": "1500", "guildInactiveDays": "21", "fishMaxCasts": "12000", "cleanAuto": "false",
    "memoryCapMB": "200", "versionCheck": "false",
}


def git(*args):
    return subprocess.run(["git", *args], cwd=REPO, capture_output=True, check=True).stdout


def apply_patch(root, patch):
    """A plain `git diff` applied to an extracted tree: each hunk's old lines must be
    found exactly once (line endings aside), or the check stops."""
    for part in re.split(r"(?m)^diff --git ", patch.read_bytes().decode("utf-8").replace("\r\n", "\n"))[1:]:
        name = re.search(r"(?m)^\+\+\+ b/(\S+)", part).group(1)
        path = root / name
        raw = path.read_bytes().decode("utf-8")
        eol = "\r\n" if "\r\n" in raw else "\n"
        text = raw.replace("\r\n", "\n")
        for hunk in re.split(r"(?m)^@@[^\n]*\n", part)[1:]:
            old, new = [], []
            for line in hunk.split("\n"):
                if not line or line[0] not in " +-":
                    continue
                if line[0] in " -":
                    old.append(line[1:])
                if line[0] in " +":
                    new.append(line[1:])
            a, b = "\n".join(old) + "\n", "\n".join(new) + "\n"
            if text.count(a) != 1:
                raise RuntimeError("%s: a hunk for %s does not apply" % (patch.name, name))
            text = text.replace(a, b)
        path.write_bytes(text.replace("\n", eol).encode("utf-8"))


def old_tree(dest, base=BASE):
    """The old version's files under dest/<addon folder>; None when git or the commit is missing."""
    try:
        git("cat-file", "-e", base + "^{commit}")
        data = git("archive", "--format=tar", base)
    except (OSError, subprocess.CalledProcessError):
        return None
    # The addon's folder name comes from its TOC, not from where the checkout sits.
    root = pathlib.Path(dest) / next(REPO.glob("*.toc")).stem
    root.mkdir(parents=True)
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        tar.extractall(root, **({"filter": "data"} if hasattr(tarfile, "data_filter") else {}))
    if base == BASE and BASE_PATCH:
        apply_patch(root, BASE_PATCH)
    return root


def toc_files(root):
    toc = next(root.glob("*.toc"))
    out = []
    for line in toc.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            out.append(line.replace("\\", "/"))
    return out


def file_set(root):
    return [(f, (root / f).as_posix()) for f in toc_files(root)]


def fixed_clock(lua):
    lua.execute(f"local real = os.time; os.time = function(t) if t then return real(t) end return {FIXED_NOW} end")


def runtime(addon_dir):
    """A fresh game: the mock (this repository's, the newest), the driver, a fixed clock."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    fixed_clock(lua)
    g = lua.globals()
    g.ADDON_DIR = addon_dir
    g.ADDON_NAME = pathlib.Path(addon_dir).name
    lua.execute((TESTS / "wowmock.lua").read_text(encoding="utf-8"))
    lua.execute((TESTS / "cross_version.lua").read_text(encoding="utf-8"))
    return lua


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def db_text(db):
    if db is None:
        return "nil"
    return "{" + "".join("[%s]=%s," % (lua_str(k), v) for k, v in sorted(db.items())) + "}"


class Run:
    """One session's result: db {key: text}, archive text, errors, windows opened."""

    def __init__(self, r):
        self.db = dict(r.db.items())
        self.archive = r.archive
        self.errors = list(r.errors.values())
        self.windows = list(r.windows.values())
        self.stores = list(r.stores.values())
        self.gear = r.gear

    def problems(self, label):
        return [f"{label}: {e}" for e in self.errors[:6]] + \
            [f"{label}: window {w}" for w in self.windows if w.endswith("FAILED")]


VIEW_KEY = re.compile(r'\{ key = "(\w+)", label = "[^"]*", build =')


def module_views(files):
    """{ module: [view keys] } from each UI file's VIEWS table (the old version opens views by key)."""
    out = {}
    for name, path in files:
        if name.endswith("UI.lua"):
            keys = VIEW_KEY.findall(pathlib.Path(path).read_text(encoding="utf-8"))
            if keys:
                out[name[:-4]] = keys
    return out


def session(files, db, archive, version, windows=True, media=True, iface=11509, name=None, surname=None, settle=False,
            blind=False, guid=None, setup=None):
    """files: [(name, path)] in load order; iface: the client (11509 Era, 16001 Forever);
    name / surname: the player (default Tester, no surname); setup: Lua run before the addon loads."""
    lua = runtime(pathlib.Path(files[0][1]).parent.as_posix())
    lt = lua.table_from([lua.table_from({"name": n, "path": p}) for n, p in files])
    views = lua.table_from({m: lua.table_from(k) for m, k in module_views(files).items()})
    o = lua.table_from({"files": lt, "db": db_text(db), "archive": archive or "nil", "views": views,
                        "version": version, "windows": windows, "noMedia": not media,
                        "iface": iface, "playerName": name, "surname": surname, "settle": settle,
                        "blind": blind, "guid": guid, "setup": setup})
    return Run(lua.globals().XV.Session(o))


def run_old_scenario(old_root, name):
    """One of the old version's own scenarios; its saved tables as text."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    fixed_clock(lua)
    g = lua.globals()
    g.ADDON_DIR = old_root.as_posix()
    g.ADDON_FILES = lua.table_from(toc_files(old_root))
    g.SCENARIO = name
    g.EXTRA_SCENARIO_FILES = lua.table_from([f.as_posix() for f in sorted((old_root / "tests").glob("scenarios_*.lua"))])
    g.ADDON_NAME = old_root.name
    lua.execute((old_root / "tests" / "wowmock.lua").read_text(encoding="utf-8"))
    lua.execute((TESTS / "cross_version.lua").read_text(encoding="utf-8"))
    lua.execute((old_root / "tests" / "scenarios.lua").read_text(encoding="utf-8"))
    xv = g.XV
    return dict(xv.SerializeTop(g.TALODDB).items()), xv.Serialize(g[old_root.name + "ArchiveDB"])


def survey(old_root):
    """Every old scenario: which leaves the most of each key."""
    names = []
    for f in sorted((old_root / "tests").glob("scenarios*.lua")):
        names += re.findall(r"^scenarios\.(\w+)\s*=\s*function", f.read_text(encoding="utf-8"), re.M)
    best = {}
    for name in names:
        try:
            db, arch = run_old_scenario(old_root, name)
        except Exception:  # noqa: BLE001 - a failing old scenario leaves nothing to use
            continue
        db["<archive>"] = arch
        for k, v in db.items():
            if len(v) > best.get(k, (0, ""))[0]:
                best[k] = (len(v), name)
    for k, (n, name) in sorted(best.items()):
        print(f"{k:28} {n:9} {name}")


def build_fixture(old_root):
    """The rich saved file and archive, and a Lua state to compare with."""
    names = sorted({n for ns in FIXTURE.values() for n in ns} | {"era_boot"})
    runs = {}
    for name in names:
        db, arch = run_old_scenario(old_root, name)
        db["<archive>"] = arch
        runs[name] = db
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute((TESTS / "cross_version.lua").read_text(encoding="utf-8"))
    xv = lua.globals().XV
    fix = {}
    for db in runs.values():
        for k, v in db.items():
            if k not in FIXTURE and k not in ("errorLog", "lastProbe") and len(v) > len(fix.get(k, "")):
                fix[k] = v
    for k, sources in FIXTURE.items():
        fix[k] = xv.MergeTexts(lua.table_from([runs[n][k] for n in sources if k in runs[n]]))
    fix.update(SETTINGS)
    # Saved by the old version: no key of it is legacy at its own load.
    fix["store"] = re.sub(r'\["addon"\]="[^"]*"', '["addon"]="%s"' % OLD_VERSION, fix["store"])
    archive = fix.pop("<archive>")
    return fix, archive, xv


def addon_free(db):
    """The saved table without the version that saved it (store.addon: newer after the new version ran)."""
    if "store" not in db:
        return db
    out = dict(db)
    out["store"] = re.sub(r'\["addon"\]="[^"]*",', "", db["store"], count=1)
    for key in NEW_STORES:
        out["store"] = re.sub(r'\["' + key + r'"\]=\d+,', "", out["store"])
    return out


# Written once per guild by the new version (when delivery tracking began):
# left out of the comparisons, checked on its own in (j).
SENT_SINCE = re.compile(r'\["sentSince"\]=\d+,')
# Written once per guild when its names were looked over for a bare "-" at
# the end (0.35.2): a marker only, left out of the comparisons too.
REALM_V = re.compile(r'\["realmV"\]=\d+,')


def norm(xv, db, drop_parked=False):
    """The saved table with packed records as tables and without the update's own notes in store."""
    out = dict(db)
    if "guild" in out:
        out["guild"] = REALM_V.sub("", SENT_SINCE.sub("", out["guild"]))
    for k in PACKED:
        if k in out:
            out[k] = xv.Unpack(k, out[k])
    if "store" in out:
        out["store"] = xv.NormStore(out["store"], drop_parked)
    return out


def merged_free(xv, new_db, fresh_db):
    """new_db (normalized) without the records the old version gathered into its fresh
    stores while the packed ones were parked (fresh_db), which the update merged back."""
    out = dict(new_db)
    for k in PARKS:
        if k in out and k in fresh_db:
            out[k] = xv.WithoutMerged(k, out[k], fresh_db[k])
    return out


def still_parked(xv, db):
    return [f"store: {k} still parked after the update back" for k in PARKS
            if xv.ParkedData(db["store"], k) != "nil" or ('["' + k + '#older') in db["store"]]


def parked_whole(xv, old_db, new_db):
    """The old version parks the packed (and newer) stores untouched: each is new_db's, record for record."""
    out = []
    for k in PARKS:
        if xv.ParkedData(old_db["store"], k) != xv.Unpack(k, new_db.get(k, "nil")):
            out.append(f"{k}: not parked whole by the old version")
    return out


def without_surname_log(xv, db):
    """db with chars.surnameLog left out: the surname timing line, one per Forever
    session (0.36.7), which the new version writes on every load. It is a session
    log, not saved state to compare; (c) checks the old version keeps it."""
    if "chars" not in db:
        return db
    t = xv.Parse(db["chars"])
    if lua51.lua_type(t) != "table":
        return db
    t["surnameLog"] = None
    return dict(db, chars=xv.Serialize(t))


def diff(xv, a, b, skip=(), limit=6, session_log=False):
    """Differences between two saved tables, key by key: [text]. With session_log,
    chars.surnameLog is left out (without_surname_log)."""
    a, b = norm(xv, addon_free(a)), norm(xv, addon_free(b))
    if session_log:
        a, b = without_surname_log(xv, a), without_surname_log(xv, b)
    out = []
    for k in sorted(set(a) | set(b)):
        if k in skip or a.get(k) == b.get(k):
            continue
        if k not in a or k not in b:
            out.append(f"{k}: {'added' if k not in a else 'gone'}")
            continue
        parts = list(xv.Diff(a[k], b[k], limit).values())
        if k == "store":
            parts = [x for x in parts if not any(x.startswith(f".v.{n}:") for n in NEW_STORES)]
            if not parts:
                continue
        out.append(f"{k}: " + "; ".join(parts))
    return out


def archive_diff(xv, a, b):
    return [] if a == b else ["archive: " + "; ".join(xv.Diff(a, b, 6).values())]


def empty(text):
    return text is None or text in ("{}", '""', "nil")


def check(new_root=None):
    """[(name, ok, message)], or a string saying why it was skipped."""
    with tempfile.TemporaryDirectory() as tmp:
        old_root = old_tree(tmp)
        if not old_root:
            return "git or commit " + BASE + " not available (a release package?)"
        also = []
        for i, (base, version) in enumerate(OLD_ALSO):
            root = old_tree(pathlib.Path(tmp) / ("also%d" % i), base)
            if root:
                also.append((root, version))
        split = old_tree(pathlib.Path(tmp) / "split", SPLIT_BASE)
        return run_checks(old_root, pathlib.Path(new_root or REPO), also, split)


def run_checks(old_root, new_root, also=(), split=None):
    results = []

    def result(name, problems):
        results.append((name, not problems, "\n     ".join(problems[:14])))

    fix, archive, xv = build_fixture(old_root)
    old_files, new_files = file_set(old_root), file_set(new_root)
    A = both_ways(xv, fix, archive, old_files, new_files, 11509, "era", result)
    both_ways(xv, fix, archive, old_files, new_files, 16001, "forever", result)
    result("cross_version_e_mixed_loads", mixed(xv, with_delivery(A), old_files, new_files))
    forever_names(xv, fix, archive, old_files, new_files, result)
    result("cross_version_g_kept_copies", kept_copies(xv, A, old_files, new_files))
    result("cross_version_h_packed_round_trip", packed_round_trip(xv, A, old_files, new_files))
    result("cross_version_i_auto_no", auto_no(xv, A, old_files, new_files))
    result("cross_version_j_delivery_marks", delivery_marks(A, [(old_files, OLD_VERSION)]
                                                            + [(file_set(r), v) for r, v in also], new_files))
    result("cross_version_k_junk_lists", junk_lists(A, [(old_files, OLD_VERSION)]
                                                    + [(file_set(r), v) for r, v in also if v.startswith("0.34")], new_files))
    result("cross_version_m_link_levels", link_levels(A, old_files, new_files))
    if split:
        result("cross_version_l_split_join", split_join(xv, file_set(split), new_files))
    return results


# (l) One character on two numbers (Forever, 0.36.5 and earlier): a bare "To"
# key (number 3) beside "To Cloudy-Mockrealm" (number 2), the same GUID. The
# new version joins them; SPLIT_BASE (the last release, which still places a
# blind session on the bare key) then plays on the joined file; the new version
# loads that again. Nothing is lost, the old version leaves chars.alias and
# chars.surnameLog as they were, and what it wrote under the bare key or with
# number 3 is joined again.
SPLIT_BASE, SPLIT_VERSION = "0162618", "0.36.5"
SPLIT_GUID = "Player-1-0001"
SPLIT_SAVE = {
    "chars": '{["ids"]={["Al-Mockrealm"]=1,["To Cloudy-Mockrealm"]=2,["To"]=3,},'
             '["names"]={"Al-Mockrealm","To Cloudy-Mockrealm","To",},["n"]=3,'
             '["info"]={{["first"]=1690000000,["full"]="Al Brook-Mockrealm",["guid"]="Player-1-0099",},'
             '{["first"]=1700000000,["last"]=1763500000,["full"]="To Cloudy-Mockrealm",["class"]="MAGE",["guid"]="%s",},'
             '{["first"]=1763600000,["last"]=1765000000,["full"]="To Cloudy-Mockrealm",["class"]="MAGE",["guid"]="%s",},},}'
             % (SPLIT_GUID, SPLIT_GUID),
    "groups": "{[\"n\"]=44,[\"list\"]={" + "".join(
        '{["id"]=%d,["c"]=%d,["kind"]="party",["start"]=%d,["last"]=%d,["m"]={},["zones"]={},},'
        % (i, 1 if i == 44 else 3, 1764000000 + i * 100, 1764000050 + i * 100) for i in range(1, 45)) + "},}",
    "journal": '{{["t"]=1764000000,["key"]="Foe-Mockrealm",["c"]=3,},{["t"]=1764000001,["key"]="Foe-Mockrealm",["c"]=1,},}',
    "economy": '{["To Cloudy-Mockrealm"]={["log"]={{["t"]=1700000000,["amount"]=5,["kind"]="loot",},},["days"]={},},'
               '["To"]={["log"]={{["t"]=1764000000,["amount"]=7,["kind"]="loot",},},["days"]={},},}',
    "store": '{["v"]={},["addon"]="0.36.4",}',
}


def split_join(xv, old_files, new_files):
    p = []
    F = 16001
    save = dict(SPLIT_SAVE)

    def run(files, db, version):
        return session(files, db, "nil", version, windows=False, iface=F, name="To", blind=True, guid=SPLIT_GUID)

    def c_of(r, n):
        return len(re.findall(r'\["c"\]=%d,' % n, r.db.get("groups", "")))

    N1 = run(new_files, save, NEW_VERSION)
    p += N1.problems("new on the split file")
    if c_of(N1, 3) != 0 or c_of(N1, 2) != 43:
        p.append("new: the 43 groups not moved to number 2 (%d on 3, %d on 2)" % (c_of(N1, 3), c_of(N1, 2)))
    if '["To"]=' in N1.db.get("economy", ""):
        p.append("new: the bare key's economy not joined")
    alias1, log1 = xv.Pick(N1.db["chars"], "alias"), xv.Pick(N1.db["chars"], "surnameLog")
    if '["To"]="To Cloudy-Mockrealm"' not in alias1 or log1 in ("nil", "{}"):
        p.append("new: chars.alias or chars.surnameLog missing: " + alias1[:80] + " / " + log1[:80])
    O = run(old_files, N1.db, SPLIT_VERSION)
    p += O.problems("old after the join")
    if xv.Pick(O.db["chars"], "alias") != alias1:
        p.append("old: chars.alias changed")
    if xv.Pick(O.db["chars"], "surnameLog") != log1:
        p.append("old: chars.surnameLog changed")
    if c_of(O, 3) != 0:
        p.append("old: wrote with number 3 again (%d)" % c_of(O, 3))
    # The case the rerun is for: the old version keeps the bare key's own records.
    if not any('["To"]=' in O.db.get(k, "") for k in PER_CHAR):
        p.append("old: wrote nothing under the bare key (the trip back proves nothing)")
    N2 = run(new_files, O.db, NEW_VERSION)
    p += N2.problems("new again")
    if xv.Pick(N2.db["chars"], "alias") != alias1:
        p.append("new again: chars.alias changed")
    for k in PER_CHAR + ("guildActivity",):
        if '["To"]=' in N2.db.get(k, ""):
            p.append(f"new again: {k}: still a record under the bare key")
    if c_of(N2, 3) != 0 or c_of(N2, 2) != 43:
        p.append("new again: groups (%d on 3, %d on 2)" % (c_of(N2, 3), c_of(N2, 2)))
    eco = xv.Unpack("economy", N2.db.get("economy", "nil"))
    if '["amount"]=7' not in eco or '["amount"]=5' not in eco:
        p.append("new again: an economy entry lost")
    return p


# What the character wears and carries, every link at link level `level` (field 9 of the item string).
GEAR_SETUP = """
local level = %d
local function link(id, name) return "|cff1eff00|Hitem:" .. id .. "::::::::" .. level .. ":::::|h[" .. name .. "]|h|r" end
MOCK.items[990801] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STAMINA_SHORT = 1 } }
MOCK.items[990802] = { equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STAMINA_SHORT = 2 } }
MOCK.items[990803] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_STAMINA_SHORT = 3 } }
MOCK.equipped[1], MOCK.equipped[8] = link(990801, "Level Cap"), link(990802, "Level Boots")
MOCK.bags[0][1] = link(990803, "Level Gloves")
"""


def link_levels(A, old_files, new_files):
    """(l) Gear records saved with the link level of their day (every version before
    0.35.0): the new version, reading the same items at the next link level, records no
    ledger change and no acquired item; the old version on the same file does."""
    p = []
    for iface in (11509, 16001):
        def run(files, r, version, level):
            return session(files, r.db, r.archive, version, windows=False, iface=iface, setup=GEAR_SETUP % level)
        H = Run.__new__(Run)
        H.db, H.archive = dict(A.db), A.archive
        S = run(old_files, H, OLD_VERSION, 19)
        N = run(new_files, S, NEW_VERSION, 20)
        O = run(old_files, S, OLD_VERSION, 20)
        p += S.problems(f"{iface} old") + N.problems(f"{iface} new") + O.problems(f"{iface} old again")
        if not S.gear or not N.gear or not O.gear:
            p.append(f"{iface}: no gear records read ({S.gear} / {N.gear} / {O.gear})")
            continue
        _, l0, a0 = (int(x) for x in S.gear.split(","))
        _, l1, a1 = (int(x) for x in N.gear.split(","))
        _, l2, a2 = (int(x) for x in O.gear.split(","))
        if l1 != l0 or a1 != a0:
            p.append(f"{iface} new: {l1 - l0} ledger entries and {a1 - a0} acquired records added for a link level")
        if l2 == l0 or a2 == a0:
            p.append(f"{iface}: the old version records no change either ({l2 - l0} ledger, {a2 - a0} acquired):"
                     " the case proves nothing")
    return p


# Two items on the lists, one of them from before dates were kept (no date).
JUNK_MARKS = '{[7001]="always",[7002]="never",[7003]="always",}'
JUNK_TIMES = '{[7001]=%d,[7002]=%d,}' % (FIXED_NOW - 86400, FIXED_NOW - 3600)


def junk_lists(A, olds, new_files):
    """(k) The lists' marks and dates: new -> old (each 0.34 version) -> new on
    both clients, every page open, nothing lost or changed."""
    p = []
    for old_files, version in olds:
        for iface in (11509, 16001):
            start = dict(A.db)
            start["sellJunkMarks"] = JUNK_MARKS
            start["sellJunkMarkedAt"] = JUNK_TIMES
            N = session(new_files, start, A.archive, NEW_VERSION, iface=iface)
            O = session(old_files, N.db, N.archive, version, iface=iface)
            E = session(new_files, O.db, O.archive, NEW_VERSION, iface=iface)
            for label, r in (("new", N), (f"old {version} after new", O), ("new again", E)):
                p += r.problems(f"{iface} {label}")
                if r.db.get("sellJunkMarks") != JUNK_MARKS:
                    p.append(f"{iface} {label}: marks changed: {r.db.get('sellJunkMarks')}")
                if r.db.get("sellJunkMarkedAt") != JUNK_TIMES:
                    p.append(f"{iface} {label}: dates changed: {r.db.get('sellJunkMarkedAt')}")
    return p


AUTO_NO_LUA = """
local XV = ...
return function(guildText, now)
    local g = XV.Parse(guildText) or {}
    g.guilds = type(g.guilds) == "table" and g.guilds or {}
    local key = next(g.guilds) or "Brave Souls-Mockrealm"
    local gd = g.guilds[key] or {}
    g.guilds[key] = gd
    gd.recruits = type(gd.recruits) == "table" and gd.recruits or {}
    -- Marked declined (auto) from a clear no: saidNo is the time, negative.
    -- One today (kept live), one a month old (settled: may be packed cold).
    for name, age in pairs({ ["Nonow-Mockrealm"] = 60, ["Nolate-Mockrealm"] = 30 * 86400 }) do
        local t = now - age
        gd.recruits[name] = { status = "skipped", t = t, saidNo = -t, noFrom = "asked", invited = t - 30, by = "Tester",
            whisper = "hi, want to join?", replied = t, chat = { { t = t - 30, me = true, text = "hi, want to join?" },
            { t = t, text = "no thanks" } } }
    end
    return XV.Serialize(g)
end
"""


def auto_no(xv, A, old_files, new_files):
    """(i) A player marked declined (auto) (saidNo negative, the record's own
    format) on both clients: the new version keeps it (live or packed cold),
    the old version reads it (every page open) and keeps it, forward again it
    is still auto. Nothing else in the file changes because of it."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute((TESTS / "cross_version.lua").read_text(encoding="utf-8"))
    mark = lua.execute(AUTO_NO_LUA, lua.globals().XV)
    db = dict(A.db)
    db["guild"] = mark(db.get("guild", "nil"), FIXED_NOW)
    stamps = [str(-(FIXED_NOW - 60)), str(-(FIXED_NOW - 30 * 86400))]
    p = []
    for iface in (11509, 16001):
        H = Run.__new__(Run)
        H.db, H.archive = db, A.archive
        N = session(new_files, H.db, H.archive, NEW_VERSION, iface=iface)
        O = session(old_files, N.db, N.archive, OLD_VERSION, iface=iface)
        E = session(new_files, O.db, O.archive, NEW_VERSION, iface=iface)
        for label, r in (("new", N), ("old after new", O), ("new again", E)):
            p += r.problems(f"{iface} {label}")
            text = r.db.get("guild", "")
            for st in stamps:
                if st not in text:
                    p.append(f"{iface} {label}: the auto mark {st} was lost")
    return p


# A cold recruit string as the new version packs it: the old 25 fields, then
# sentOk; the second chat line carries ok (a fifth part).
DELIVERY_T = FIXED_NOW - 30 * 86400
DELIVERY_COLD = "|".join(["sdeclined", "n%d" % DELIVERY_T, "n%d" % DELIVERY_T, "sTester", "n20", "sMAGE"] + [""] * 13
                         + ["shi there", "W", "n%d" % DELIVERY_T, "", "",
                            "#n%d;T;W;n1~n%d;T;sok;n1;T" % (DELIVERY_T, DELIVERY_T + 60), "n%d" % (DELIVERY_T + 1)])
DELIVERY_LIVE = FIXED_NOW - 30

DELIVERY_LUA = """
local XV = ...
return function(guildText, now, cold)
    local g = XV.Parse(guildText) or {}
    g.guilds = type(g.guilds) == "table" and g.guilds or {}
    local key = next(g.guilds) or "Brave Souls-Mockrealm"
    local gd = g.guilds[key] or {}
    g.guilds[key] = gd
    gd.recruits = type(gd.recruits) == "table" and gd.recruits or {}
    gd.cold = type(gd.cold) == "table" and gd.cold or {}
    gd.dict = type(gd.dict) == "table" and gd.dict or {}
    -- Echoed a moment ago (live), and a settled one packed with the mark.
    gd.recruits["Sentnow-Mockrealm"] = { status = "asked", t = now - 40, invited = now - 40, by = "Tester",
        whisper = "hi there", echo = "hi there", echoT = now - 40, sentOk = now - 30,
        chat = { { t = now - 40, me = true, text = "hi there", c = 1 }, { t = now - 20, me = true, text = "ok", c = 1, ok = true } } }
    gd.cold["Sentold-Mockrealm"] = cold
    return XV.Serialize(g)
end
"""


def with_delivery(A):
    """(a)'s session with the delivery marks added to its guild data."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute((TESTS / "cross_version.lua").read_text(encoding="utf-8"))
    mark = lua.execute(DELIVERY_LUA, lua.globals().XV)
    H = Run.__new__(Run)
    H.db, H.archive = dict(A.db), A.archive
    H.errors, H.windows, H.stores = [], [], list(A.stores)
    # The old version (0.34.1 and later) writes sentSince itself: taken out, so the
    # trip still starts from a save that has none (one from before 0.34.1).
    H.db["guild"] = mark(SENT_SINCE.sub("", H.db.get("guild", "nil")), FIXED_NOW, DELIVERY_COLD)
    return H


def delivery_marks(A, olds, new_files):
    """(j) The new version, then each old one, then the new one again, on both
    clients: no error with every page open, the live mark kept, the cold
    string (with its appended field) kept byte for byte, and when tracking
    began (sentSince, written once by the first new load) kept and never
    written again."""
    H = with_delivery(A)
    live, cold = '["sentOk"]=%d' % DELIVERY_LIVE, '"%s"' % DELIVERY_COLD
    since, moved = '["sentSince"]=%d,' % FIXED_NOW, '["sentSince"]=%d,' % (FIXED_NOW - 1000)
    p = []
    for old_files, version in olds:
        for iface in (11509, 16001):
            # A fixture from a version that already writes sentSince (0.34.1 on)
            # starts without it here, as a save from before delivery tracking.
            start = dict(H.db)
            start["guild"] = SENT_SINCE.sub("", start.get("guild", ""))
            if "sentSince" in start["guild"]:
                p.append(f"{iface}: sentSince could not be taken out of the fixture")
            N = session(new_files, start, H.archive, NEW_VERSION, iface=iface)
            O = session(old_files, N.db, N.archive, version, iface=iface)
            # An earlier start than this run's clock: the next new load must keep it.
            back = dict(O.db)
            back["guild"] = back.get("guild", "").replace(since, moved)
            E = session(new_files, back, O.archive, NEW_VERSION, iface=iface)
            for label, r, want, other in (("new", N, since, moved), (f"old {version} after new", O, since, moved),
                                          ("new again", E, moved, since)):
                text = r.db.get("guild", "")
                if want not in text or other in text:
                    p.append(f"{iface} {label}: sentSince not kept as written ({want})")
            for label, r in (("new", N), (f"old {version} after new", O), ("new again", E)):
                p += r.problems(f"{iface} {label}")
                text = r.db.get("guild", "")
                if live not in text:
                    p.append(f"{iface} {label}: the live recruit's sentOk was lost")
                if cold not in text:
                    p.append(f"{iface} {label}: the cold string with sentOk changed or was lost")
                if '["ok"]=true' not in text:
                    p.append(f"{iface} {label}: the chat line's ok was lost")
    return p


KEEP_LUA = """
local XV = ...
return function(storeText, journalText, guildText, now)
    local s = XV.Parse(storeText) or {}
    s.parked = type(s.parked) == "table" and s.parked or {}
    s.v = type(s.v) == "table" and s.v or {}
    -- A journal a newer version parked, readable again now.
    s.parked.journal = { v = s.v.journal or 1, data = XV.Parse(journalText), t = now - 100, ver = "0.99.0" }
    -- A guild store whose update failed, kept whole.
    s.parked["guild#failed"] = { v = 1, failed = 2, data = XV.Parse(guildText), t = now - 50, ver = "0.32.0" }
    -- The journal at its cap: one failed update (the oldest copy) and three
    -- trips to an older version; restoring the parked journal adds a fourth.
    local j = XV.Parse(journalText)
    s.parked["journal#failed"] = { v = 1, failed = 2, data = j, t = now - 400, ver = "0.31.0" }
    s.parked["journal#older"] = { v = 1, data = j, t = now - 300, ver = "0.31.0", older = true, mark = "oldestcopy" }
    s.parked["journal#older2"] = { v = 1, data = j, t = now - 200, ver = "0.31.0", older = true }
    s.parked["journal#older3"] = { v = 1, data = j, t = now - 150, ver = "0.31.0", older = true }
    return XV.Serialize(s)
end
"""


def kept_copies(xv, A, old_files, new_files):
    """(g) Kept copies in store.parked (saved-data-2 / -3): the new version
    keeps what an older version gathered while a store was parked whole
    ("<key>#older") and leaves a failed update's copy ("<key>#failed") alone;
    the old version leaves both as they are; forward again nothing changes."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute((TESTS / "cross_version.lua").read_text(encoding="utf-8"))
    make = lua.execute(KEEP_LUA, lua.globals().XV)
    db = dict(A.db)
    db["store"] = make(db["store"], db["journal"], db["guild"], FIXED_NOW)
    N = session(new_files, db, A.archive, NEW_VERSION)
    p = N.problems("new")
    parked = xv.Parse(N.db["store"]).parked
    keys = sorted(str(k) for k in parked.keys()) if parked else []
    if not any(k.startswith("journal#older") for k in keys):
        p.append("new: what the older version gathered is not kept whole: " + ", ".join(keys))
    if "journal" in keys:
        p.append("new: the parked journal was not restored")
    if "guild#failed" not in keys:
        p.append("new: the failed update's copy is gone")
    if "journal#failed" not in keys:
        p.append("new: past the cap, the journal's failed-update copy is gone: " + ", ".join(keys))
    if sum(1 for k in keys if k.startswith("journal#older")) != 3:
        p.append("new: older journal copies not capped at 3: " + ", ".join(keys))
    if any(parked[k].mark == "oldestcopy" for k in parked.keys()):
        p.append("new: the oldest older copy was kept past the cap")
    q = xv.Parse(N.db["store"]).quarantine
    if not any(e.key == "journal" and "oldestcopy" in str(e.value) for e in (q.values() if q else [])):
        p.append("new: the oldest older copy is not in the set-aside entries")
    O = session(old_files, N.db, N.archive, OLD_VERSION)
    p += O.problems("old")
    # The packed stores are parked by the old version on top (checked in (c)).
    o_parked = xv.Pick(xv.NormStore(O.db["store"], True), "parked")
    if o_parked != xv.Pick(N.db["store"], "parked"):
        p.append("old: kept copies changed: " + "; ".join(xv.Diff(xv.Pick(N.db["store"], "parked"), o_parked, 4).values()))
    E = session(new_files, O.db, O.archive, NEW_VERSION)
    p += E.problems("new again")
    if xv.Pick(E.db["store"], "parked") != xv.Pick(N.db["store"], "parked"):
        p.append("new again: kept copies changed: " + "; ".join(xv.Diff(xv.Pick(N.db["store"], "parked"), xv.Pick(E.db["store"], "parked"), 4).values()))
    return p


HEAVY_LUA = """
local XV = ...
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end
-- Older records before each list of the fixture's characters, many times its own, so a new
-- version packs most of them (it keeps the newest as tables).
local function Grow(list, n, start, step, also)
    if type(list) ~= "table" or #list == 0 then return list end
    local out = {}
    for i = 1, n do
        local r = copy(list[(i - 1) % #list + 1])
        if type(r) == "table" then
            r.t = start + i * step
            if r.t2 then r.t2 = r.t + 30 end
            if also then also(r) end
            out[#out + 1] = r
        end
    end
    for _, r in ipairs(list) do out[#out + 1] = r end
    return out
end
return function(econText, gearText, now)
    local e, g = XV.Parse(econText) or {}, XV.Parse(gearText) or {}
    local start = now - 40 * 86400
    for _, c in pairs(e) do
        if type(c) == "table" then c.log = Grow(c.log, 400, start, 600) end
    end
    for _, c in pairs(g) do
        if type(c) == "table" then
            c.snapshots = Grow(c.snapshots, 60, start, 3000)
            c.ledger = Grow(c.ledger, 90, start, 2000, function(r) r.snapTime = r.snapTime and r.t end)
            c.acquired = Grow(c.acquired, 70, start, 2500)
        end
    end
    return XV.Serialize(e), XV.Serialize(g)
end
"""


def packed_count(xv, text, key):
    """Records packed in a store's text (strings starting with their time)."""
    return len(re.findall(r'"n1\d{9}\|', text))


def packed_round_trip(xv, A, old_files, new_files):
    """(h) Packed stores on a heavy file: old -> new (packed) -> old (parked whole) ->
    new (restored, what the old version gathered merged back), and every mixed set
    on the packed file followed by a full new load. Records compared as records."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute((TESTS / "cross_version.lua").read_text(encoding="utf-8"))
    grow = lua.execute(HEAVY_LUA, lua.globals().XV)
    db = dict(A.db)
    db["economy"], db["gear"] = grow(db["economy"], db["gear"], FIXED_NOW)

    def run(files, r, version):
        return session(files, r.db, r.archive, version, windows=False, settle=True)

    H = Run.__new__(Run)
    H.db, H.archive = db, A.archive
    Bo, Bn = run(old_files, H, OLD_VERSION), run(new_files, H, NEW_VERSION)
    p = Bo.problems("old") + Bn.problems("new")
    for k in PACKED:
        if packed_count(xv, Bn.db.get(k, ""), k) < 50:
            p.append(f"{k}: the new version packed (almost) nothing: the check would prove nothing")
    p += [f"new vs old: {x}" for x in diff(xv, Bo.db, Bn.db, skip=set(NEW_KEYS) | SKIP_TOP)]
    C, D = run(old_files, Bn, OLD_VERSION), run(old_files, Bo, OLD_VERSION)
    p += C.problems("old after new") + parked_whole(xv, C.db, Bn.db)
    E, F = run(new_files, C, NEW_VERSION), run(new_files, D, NEW_VERSION)
    p += E.problems("new again") + still_parked(xv, E.db)
    p += [f"new again: {x}" for x in diff(xv, F.db, merged_free(xv, norm(xv, E.db), C.db), skip=set(NEW_KEYS) | SKIP_TOP)]
    # Twice more: old -> new keeps ending in the same records.
    C2 = run(old_files, E, OLD_VERSION)
    E2 = run(new_files, C2, NEW_VERSION)
    p += C2.problems("old, second trip") + E2.problems("new, second trip") + parked_whole(xv, C2.db, E.db) + still_parked(xv, E2.db)
    for k in PARKS:
        a = xv.WithoutMerged(k, xv.WithoutMerged(k, xv.Unpack(k, E2.db[k]), C2.db[k]), C.db[k])
        b = xv.WithoutMerged(k, xv.Unpack(k, E.db[k]), C.db[k])
        if a != b:
            p.append(f"second trip: {k}: " + "; ".join(xv.Diff(b, a, 4).values()))
    # A /reload during the copy, on the packed file: nothing lost, and the next full load ends
    # where a whole new load would (plus what an old Store.lua gathered while it parked them).
    G = run(new_files, Bn, NEW_VERSION)
    for label, files, version in mixed_sets(old_files, new_files):
        M = run(files, Bn, version)
        for k in PARKS:
            kept = xv.Unpack(k, M.db.get(k, "nil")) in (xv.Unpack(k, Bn.db[k]), xv.Unpack(k, G.db[k]))
            if not kept and xv.ParkedData(M.db.get("store", "nil"), k) != xv.Unpack(k, Bn.db[k]):
                p.append(f"{label}: {k} neither kept nor parked whole")
        N = run(new_files, M, NEW_VERSION)
        p += [f"{label}, then new: {x}" for x in N.problems("then new") + still_parked(xv, N.db)]
        for k in PARKS:
            a = xv.Unpack(k, N.db[k])
            if xv.ParkedData(M.db.get("store", "nil"), k) != "nil":
                a = xv.WithoutMerged(k, a, M.db.get(k, "nil"))
            if a != xv.Unpack(k, G.db[k]):
                p.append(f"{label}, then new: {k}: " + "; ".join(xv.Diff(xv.Unpack(k, G.db[k]), a, 4).values()))
    return p


PER_CHAR = ("gear", "skills", "economy", "ahOwned", "craftTrack", "fishSwap")


def forever_names(xv, fix, archive, old_files, new_files, result):
    """(f) Forever characters by full name: the fixture's character played as
    "Tester Stone" (the game gives the surname as UnitName's second value; the
    old version keys on the first name only). It keeps its old key, so the old
    version finds everything the new one saved, and back; a new character with
    a surname gets a key of its own that the old version leaves alone; mixed
    loads with the surname lose nothing."""
    F = 16001

    def run(files, r, version, name=None, surname="Stone", windows=True):
        return session(files, r.db, r.archive, version, windows=windows, iface=F, name=name, surname=surname)

    # The new version records the old key's owner and, with the full name, the
    # character's GUID (tells it from a namesake while its surname is unreadable),
    # and the surname timing line of each session (chars.surnameLog).
    def chars_ok(paths):
        return all(x.startswith((".own", ".surnameLog")) or re.match(r"\.info\[\d+\]\.guid:", x) for x in paths)

    def compare(a, b, label, packed=True, fresh=None):
        a_db, b_db = (a.db, b.db) if packed else (norm(xv, a.db, True), norm(xv, b.db, True))
        if fresh is not None:
            b_db = merged_free(xv, norm(xv, b_db), fresh.db)
        out = []
        for k in diff(xv, a_db, b_db, skip=set(NEW_KEYS) | SKIP_TOP | (set() if packed else set(PARKS))):
            key = k.split(":", 1)[0]
            if key == "chars" and chars_ok(xv.Diff(addon_free(a.db)["chars"], addon_free(b.db)["chars"], 20).values()):
                continue
            out.append(f"{label}: {k}")
        return out

    A = session(old_files, fix, archive, OLD_VERSION, iface=F, surname="Stone")
    Bo, Bn = run(old_files, A, OLD_VERSION), run(new_files, A, NEW_VERSION, windows=True)
    p = Bn.problems("new") + Bo.problems("old") + compare(Bo, Bn, "new vs old on the old file")
    if '"Tester-Mockrealm"' not in xv.Pick(Bn.db["chars"], "own"):
        p.append("chars: the old key's owner not recorded")
    for k in PER_CHAR:
        if '["Tester Stone-Mockrealm"]=' in Bn.db.get(k, ""):
            p.append(f"{k}: a second record for the same character")
    C, D = run(old_files, Bn, OLD_VERSION), run(old_files, Bo, OLD_VERSION)
    p += C.problems("old after new") + compare(D, C, "old after new vs old after old", packed=False)
    for label, r in (("new", Bn), ("old after new", C)):
        if '["guid"]=' not in r.db.get("chars", ""):
            p.append(f"chars: the character's GUID not kept ({label})")
    p += parked_whole(xv, C.db, Bn.db)
    E = run(new_files, C, NEW_VERSION)
    p += E.problems("new again") + compare(run(new_files, D, NEW_VERSION), E, "forward again", fresh=C)
    p += still_parked(xv, E.db)

    # A new character with a surname: its own key, which the old version keeps as it is.
    N = run(new_files, A, NEW_VERSION, name="Newbie", surname="Fresh")
    p += N.problems("new character")
    if '["Newbie Fresh-Mockrealm"]=' not in N.db.get("gear", ""):
        p.append("gear: the new character's key not used")
    O = run(old_files, N, OLD_VERSION, name="Newbie", surname="Fresh")
    p += O.problems("old on the new character")
    for k in PER_CHAR:
        before, after = xv.Pick(N.db.get(k, "nil"), "Newbie Fresh-Mockrealm"), xv.Pick(O.db.get(k, "nil"), "Newbie Fresh-Mockrealm")
        if k in PACKED:
            # Parked whole by the old version: the record is there as the new version left it.
            before = xv.Pick(xv.Unpack(k, N.db.get(k, "nil")), "Newbie Fresh-Mockrealm")
            after = xv.Pick(xv.ParkedData(O.db["store"], k), "Newbie Fresh-Mockrealm")
        if before != after:
            p.append(f"{k}: the new character's record changed by the old version: " + "; ".join(xv.Diff(before, after, 3).values()))
    result("cross_version_f_forever_names", p)

    # Mixed loads with the surname: the stores as a whole version leaves them.
    Bo2, Bn2 = run(old_files, A, OLD_VERSION, windows=False), run(new_files, A, NEW_VERSION, windows=False)
    q = []
    for label, files, version in mixed_sets(old_files, new_files):
        M = run(files, A, version, windows=False)
        for k in sorted(set(Bn2.stores) | {"chars"}):
            if M.db.get(k) in (A.db.get(k), Bo2.db.get(k), Bn2.db.get(k)):
                continue
            if k == "chars" and chars_ok(xv.Diff(Bo2.db[k], M.db[k], 20).values()):
                continue
            q.append(f"{label}: {k} changed: " + "; ".join(xv.Diff(Bo2.db[k], M.db[k], 4).values()))
        N2 = run(new_files, M, NEW_VERSION, windows=False)
        q += [f"{label}, then new: {x}" for x in N2.problems("then new")]
        for k in PER_CHAR:
            if '["Tester Stone-Mockrealm"]=' in N2.db.get(k, ""):
                q.append(f"{label}, then new: {k}: a second record for the same character")
    result("cross_version_f_forever_names_mixed", q)


def both_ways(xv, fix, archive, old_files, new_files, iface, client, result):
    """(a) to (d) on one client; returns (a)'s session."""

    # Every session opens every page: what a page writes when it opens is
    # part of what is compared.
    def old(r):
        return session(old_files, r.db, r.archive, OLD_VERSION, iface=iface)

    def new(r, media=True):
        return session(new_files, r.db, r.archive, NEW_VERSION, media=media, iface=iface)

    def new_keys(r, label):
        p = []
        for k, want in NEW_KEYS.items():
            if k not in r.db:
                p.append(f"{k}: not saved {label}")
            elif want is not None and r.db[k] != want:
                p.append(f"{k}: {r.db[k]} {label}, not its default {want}")
        return p

    # (a) The old version on the rich file.
    A = session(old_files, fix, archive, OLD_VERSION, iface=iface)
    p = A.problems("old") + [f"fixture: {k} is empty" for k in FIXTURE if k != "<archive>" and empty(A.db.get(k))]
    if len(A.archive) < 200:
        p.append("fixture: the archive is empty")
    result("cross_version_a_old_session_" + client, p)

    # (b) The new version on it (the new media files missing, as after a
    # /reload), against the old version on it.
    Bo, Bn = old(A), new(A, media=False)
    p = Bn.problems("new") + Bo.problems("old")
    p += diff(xv, Bo.db, Bn.db, skip=set(NEW_KEYS) | SKIP_TOP, session_log=True)
    p += new_keys(Bn, "by the new version")
    p += archive_diff(xv, Bo.archive, Bn.archive)
    result("cross_version_b_new_reads_old_" + client, p)

    # (c) The old version on what the new one saved, against old after old:
    # the same, and the new keys still there for the way back.
    # The packed stores and groups (v3) are newer than the old version reads:
    # it parks them whole and gathers into fresh ones (compared in (d)).
    C, D = old(Bn), old(Bo)
    p = C.problems("old after new")
    p += diff(xv, norm(xv, D.db, True), norm(xv, C.db, True), skip=set(NEW_KEYS) | SKIP_TOP | set(PARKS),
              session_log=True)
    # The session log the new version wrote comes through the old version exactly as saved.
    log_new, log_old = xv.Pick(Bn.db.get("chars", "nil"), "surnameLog"), xv.Pick(C.db.get("chars", "nil"), "surnameLog")
    if client == "forever" and log_new == "nil":
        p.append("chars.surnameLog: not written by the new version")
    if log_old != log_new:
        p.append("chars.surnameLog: changed by the old version: " + "; ".join(xv.Diff(log_new, log_old, 4).values()))
    p += parked_whole(xv, C.db, Bn.db)
    p += [f"{k}: not kept by the old version" for k in NEW_KEYS if C.db.get(k) != Bn.db.get(k)]
    p += archive_diff(xv, D.archive, C.archive)
    result("cross_version_c_old_reads_new_" + client, p)

    # (d) Forward again: the same as without the trip back (the new keys as
    # the first new session left them), plus what the old version gathered
    # while the packed stores were parked (merged back).
    E, F = new(C), new(D)
    p = E.problems("new again") + diff(xv, F.db, merged_free(xv, norm(xv, E.db), C.db), skip=set(NEW_KEYS) | SKIP_TOP,
                                       session_log=True)
    p += still_parked(xv, E.db)
    p += archive_diff(xv, F.archive, E.archive) + new_keys(E, "after the trip back")
    result("cross_version_d_forward_again_" + client, p)
    return A


def mixed_sets(old_files, new_files):
    """(label, files, version): a /reload during the copy. The TOC (and so the
    version) is copied after the Lua files; the half-copied sets are also tried
    with the new TOC."""
    old_path = dict(old_files)
    # A file the old TOC did not list is not loaded before a game restart: a /reload during the
    # copy runs without it (and the old files must not need it).
    changed = [n for n, p in new_files
               if n in old_path and pathlib.Path(p).read_bytes() != pathlib.Path(old_path[n]).read_bytes()]

    def with_new(names):
        return [(n, p if n in names else old_path[n]) for n, p in new_files if n in old_path]

    out = []
    for n in changed:
        out.append(("new files, old " + n, with_new(set(changed) - {n}), OLD_VERSION))
        out.append(("old files, new " + n, with_new({n}), OLD_VERSION))
    for order, names in (("load order", changed), ("by name", sorted(changed, key=str.lower))):
        for part in (1, 2, 3):
            first = set(names[:len(names) * part // 4])
            for version in (OLD_VERSION, NEW_VERSION):
                out.append((f"{part}/4 copied ({order}), version {version}", with_new(first), version))
    return out


def mixed(xv, A, old_files, new_files):
    """(e): each mixed set on (a)'s file, then a full new load on what it saved."""
    def run(files, r, version):
        return session(files, r.db, r.archive, version, windows=False)

    # Without pages opened (what a page writes on opening is compared above).
    Bo, Bn = run(old_files, A, OLD_VERSION), run(new_files, A, NEW_VERSION)
    G = run(new_files, Bo, NEW_VERSION)
    stores = sorted(set(Bn.stores) | {"chars"})
    problems, broken, reset = [], 0, set()
    for label, files, version in mixed_sets(old_files, new_files):
        M = run(files, A, version)
        broken += 1 if M.errors else 0
        for k in stores:
            if M.db.get(k) not in (A.db.get(k), Bo.db.get(k), Bn.db.get(k)):
                problems.append(f"{label}: {k} changed: " + "; ".join(xv.Diff(Bo.db[k], M.db[k], 4).values()))
        if M.archive not in (A.archive, Bo.archive, Bn.archive):
            problems.append(f"{label}: archive changed")
        # The next /reload loads every new file: where a whole new load ends.
        N = run(new_files, M, NEW_VERSION)
        p = N.problems("then new")
        n_db, g_db, bn_db = norm(xv, addon_free(N.db)), norm(xv, addon_free(G.db)), norm(xv, addon_free(Bn.db))
        for k in sorted(set(N.db) | set(G.db)):
            if k in NEW_KEYS or k in SKIP_TOP:
                continue
            a, b = n_db.get(k), g_db.get(k)
            if a == b or a == bn_db.get(k):
                continue
            paths = list(xv.Diff(b, a, 4).values()) if a and b else ["gone" if a is None else "added"]
            # Only with the new TOC beside an old file that fails to load (the
            # copy puts the TOC last): that module's settings are unknown to
            # the load, so the legacy sweep sets them aside (kept in
            # store.quarantine, listed by /talod data) and they are back at
            # their defaults. Stores are never touched (checked above).
            if version == NEW_VERSION and k not in stores:
                if k == "store" and all(x.startswith((".legacy", ".quarantine")) for x in paths):
                    continue
                if f'["key"]="{k}",["path"]="{k}",["reason"]="not used by this version"' in M.db.get("store", ""):
                    reset.add(k)
                    continue
            p.append(f"{k}: " + "; ".join(paths))
        problems += [f"{label}, then new: {x}" for x in p]
        if VERBOSE and M.errors:
            print(f"   mixed {label}: {len(M.errors)} errors, first: {M.errors[0][:160]}")
    if VERBOSE:
        print(f"   mixed sets with errors: {broken}; settings set aside with the new TOC: {sorted(reset)}")
    return problems


def main():
    if "--survey" in sys.argv:
        with tempfile.TemporaryDirectory() as tmp:
            survey(old_tree(tmp))
        return 0
    out = check()
    if isinstance(out, str):
        print("SKIP cross_version: " + out)
        return 0
    bad = 0
    for name, ok, msg in out:
        print(("PASS " if ok else "FAIL ") + name + ("" if ok else "\n     " + msg))
        bad += 0 if ok else 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
