"""TALOD data report: what fills TALOD's SavedVariables and its archive.

    python tools/data_report.py                  # every account found (WTF/Account/*/SavedVariables)
    python tools/data_report.py PATH [PATH ...]  # SavedVariables/TALOD.lua files (TALOD_Archive.lua next to each is read too)
    python tools/data_report.py --export DIR     # also write the archive's entries as JSON, one file per kind

SavedVariables are written when you log out or /reload, not live. This tool only
reads them: nothing in the game's files is changed.
"""
import argparse
import importlib.util
import json
import pathlib
import re
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("census_viewer", HERE / "census_viewer.py")
cv = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cv)

NAME = cv.NAME
DB_NAME = cv.DB_NAME
ARCHIVE_ADDON = NAME + "_Archive"
ARCHIVE_DB = NAME + "ArchiveDB"

# What each archive kind holds (the cleanup rule that moved it there).
KINDS = {
    "recruitText": "recruit messages (whisper; echo; unsent; chat; echo time)",
    "priceHistory": "earlier Auction House looks of an item",
    "priceUnseen": "price entries of items not seen for months",
    "guildEvents": "guild event log entries",
}


# ---------------------------------------------------------------------------
# Packed values (Store.lua): "" nil, T / F booleans, n<number>, s<text> with
# separators escaped as %XX.
def unescape(s):
    return re.sub(r"%([0-9A-Fa-f]{2})", lambda m: chr(int(m.group(1), 16)), s)


def unpack_value(s):
    if not s:
        return None
    tag, rest = s[0], s[1:]
    if tag == "s":
        return unescape(rest)
    if tag == "n":
        try:
            n = float(rest)
            return int(n) if n.is_integer() else n
        except ValueError:
            return None
    if tag == "T":
        return True
    if tag == "F":
        return False
    return None


def split_list(s, sep):
    return s.split(sep)


def looks(text):
    """A price history string "t:p:n:a:c:b,..." as a list of dicts."""
    out = []
    for part in (text or "").split(","):
        f = part.split(":")
        if len(f) != 6:
            continue
        num = lambda x: (int(float(x)) if float(x).is_integer() else float(x)) if x else None
        try:
            t, p, n, a, c, b = (num(x) for x in f)
        except ValueError:
            continue
        out.append({"t": t, "p": p, "n": n, "a": a, "c": c, "b": b})
    return out


def chat_lines(text, whisper):
    """A packed recruit chat ("#line~line", each "t;me;text;c[;ok]", W = the opener; ok = the game echoed it)."""
    if not text:
        return None
    lines = []
    for raw in text[1:].split("~") if len(text) > 1 else []:
        f = raw.split(";")
        f += [""] * (4 - len(f))
        line = {"t": unpack_value(f[0]), "me": unpack_value(f[1]),
                "text": whisper if f[2] == "W" else unpack_value(f[2]), "c": unpack_value(f[3])}
        if len(f) > 4 and f[4]:
            line["ok"] = unpack_value(f[4])
        lines.append(line)
    return lines


# Guild.COLD_FIELDS: a settled recruit as one string, fields joined by "|".
# Fields added later come last and a string ends at the last one set, so a
# shorter string is an older layout (the missing fields are nil). "d<i>" in
# by / whisper / unsent is the i-th text of the guild's `dict`; echo "W" = the
# whisper. sentOk: when the game echoed the opener (nil: not confirmed).
RECRUIT_FIELDS = ["status", "t", "invited", "by", "level", "classFile", "replied", "ignoring", "name", "race", "zone",
                  "src", "first", "invites", "seq", "ack", "guid", "saidNo", "noFrom", "whisper", "echo", "echoT",
                  "unsent", "last", "chat", "sentOk"]
ECHO, CHAT = RECRUIT_FIELDS.index("echo"), RECRUIT_FIELDS.index("chat")


def recruit(text, dictionary=None):
    """One cold recruit string as a dict (None when it is not a string)."""
    if not isinstance(text, str):
        return None
    words = cv.as_list(dictionary) if dictionary is not None else []
    parts = text.split("|")
    out = {}
    for i, k in enumerate(RECRUIT_FIELDS):
        raw = parts[i] if i < len(parts) else ""
        if i in (ECHO, CHAT):
            continue
        if raw.startswith("d") and raw[1:].isdigit():
            n = int(raw[1:])
            out[k] = words[n - 1] if 0 < n <= len(words) else None
        else:
            out[k] = unpack_value(raw)
    echo = parts[ECHO] if len(parts) > ECHO else ""
    out["echo"] = out.get("whisper") if echo == "W" else unpack_value(echo)
    chat = parts[CHAT] if len(parts) > CHAT else ""
    out["chat"] = chat_lines(chat, out.get("whisper")) if chat else None
    return {k: v for k, v in out.items() if v is not None}


def event(text):
    f = (text or "").split("|") + [""] * 5
    return {"t": unpack_value(f[0]), "k": unpack_value(f[1]), "a": unpack_value(f[2]),
            "b": unpack_value(f[3]), "rank": unpack_value(f[4])}


# ---------------------------------------------------------------------------
# Packed records (Store.PackRecord): the economy log and the gear lists keep
# their settled records as one string each, fields joined by "|" (the fixed
# fields below, then a tree of the rest). A field: "" nil, T / F, n<number>,
# s<text>, d<i> (the i-th of the character's `links`), "#...~" a table
# (values, then key:value, joined by ","), "@a;b;..." a map in a fixed key order.
STAT_KEYS = ["str", "agi", "sta", "int", "spi", "hp", "mana", "armor", "def", "dodge", "parry", "block", "ap", "rap",
             "crit", "rcrit", "hit", "dmgMin", "dmgMax", "speed", "dps", "spell", "heal", "scrit", "shit", "regen", "resFire",
             "resNature", "resFrost", "resShadow", "resArcane"]
PACKED = {
    "economy": [("log", "packed", ["t", "kind", "amount", "zone", "level", "detail", "t2", "count", "value", "sub", "listing",
                                   "refund", "gained", "lost", "gave", "got", "gaveMoney", "gotMoney"], {})],
    "gear": [
        ("snapshots", "snapPack", ["t", "level", "zone", "reason", "name", "items", "stats", "buffs", "buffList", "talents",
                                   "passives", "form", "weapon", "partial", "repaired"],
         {"items": list(range(1, 20)), "stats": STAT_KEYS}),
        ("ledger", "ledgerPack", ["t", "kind", "level", "zone", "snapTime", "changes", "delta", "itemDelta", "hidden", "repaired",
                                  "buffsChanged", "levelChanged", "talentsChanged", "formChanged", "weaponChanged", "offline",
                                  "talentsBefore", "talentsAfter", "talentsGained", "talentsLost", "passivesGained",
                                  "passivesLost"], {}),
        ("acquired", "acquiredPack", ["t", "link", "kind", "zone", "level", "detail", "cost"], {}),
    ],
}


def _token(tok, links):
    if tok.startswith("d") and tok[1:].isdigit():
        i = int(tok[1:])
        return links[i - 1] if 0 < i <= len(links) else None
    return unpack_value(tok)


def _tree(s, i, links):
    """A value starting at s[i]: (value, next index). Tables come back as dicts (a list part as 1, 2, ... keys)."""
    if s[i:i + 1] == "#":
        out, n = {}, 0
        i += 1
        if s[i:i + 1] == "~":
            return out, i + 1
        while True:
            v, i = _tree(s, i, links)
            if s[i:i + 1] == ":":
                k = v
                v, i = _tree(s, i + 1, links)
                out[k] = v
            else:
                n += 1
                out[n] = v
            c = s[i:i + 1]
            i += 1
            if c == "~":
                return (_as_list(out) if out and len(out) == n else out), i
            if c != ",":
                raise ValueError("a table that does not end")
    m = re.compile(r"[~,:;|]").search(s, i)
    j = m.start() if m else len(s)
    return _token(s[i:j], links), j


def _as_list(d):
    return [d[k] for k in range(1, len(d) + 1)]


def record(text, fields, maps, links):
    """One packed record as a dict (None when it cannot be read)."""
    if not isinstance(text, str):
        return text if isinstance(text, dict) else None
    try:
        parts = text.split("|")
        rec = {}
        for i, k in enumerate(fields):
            f = parts[i]
            if f.startswith("@") and k in maps:
                rec[k] = {maps[k][n]: _token(t, links) for n, t in enumerate(f[1:].split(";")) if t}
            elif f.startswith("#"):
                rec[k] = _tree(f, 0, links)[0]
            else:
                rec[k] = _token(f, links)
        if parts[-1]:
            rec.update(_tree(parts[-1], 0, links)[0])
        return {k: v for k, v in rec.items() if v is not None}
    except (IndexError, ValueError):
        return None


def records(store, char_data):
    """{list name: [records oldest first]} of one character's economy or gear data, packed ones decoded."""
    out = {}
    links = cv.as_list(char_data.get("links"))
    for live, pack, fields, maps in PACKED[store]:
        rows = [record(x, fields, maps, links) for x in cv.as_list(char_data.get(pack))]
        rows += [x for x in cv.as_list(char_data.get(live)) if isinstance(x, dict)]
        out[live] = [r for r in rows if r is not None]
    return out


def decode_value(kind, value):
    """An archived value in readable form."""
    if not isinstance(value, str):
        return value
    if kind == "recruitText":
        f = value.split(";") + [""] * 5
        whisper = unpack_value(f[0])
        echo = unpack_value(f[1])
        return {"whisper": whisper, "echo": echo, "unsent": unpack_value(f[2]),
                "chat": chat_lines(unpack_value(f[3]), whisper), "echoT": unpack_value(f[4])}
    if kind == "priceHistory":
        return looks(value)
    if kind == "priceUnseen":
        f = value.split(";") + [""] * 9
        return {"p": unpack_value(f[0]), "t": unpack_value(f[1]), "n": unpack_value(f[2]), "a": unpack_value(f[3]),
                "name": unpack_value(f[4]), "c": unpack_value(f[5]), "history": looks(unpack_value(f[6])),
                "days": unpack_value(f[7]), "browseOnly": bool(unpack_value(f[8]))}
    if kind == "guildEvents":
        return event(value)
    return value


def archive_entries(archive, kind):
    """[{t, c, key, value}] of one kind, oldest first."""
    out = []
    for raw in cv.as_list((archive.get("stores") or {}).get(kind)):
        if not isinstance(raw, str):
            continue
        f = raw.split("|") + [""] * 4
        out.append({"t": unpack_value(f[0]), "c": unpack_value(f[1]), "key": unpack_value(f[2]),
                    "value": decode_value(kind, unpack_value(f[3]))})
    return out


# ---------------------------------------------------------------------------
# Sizes
def weigh(value, seen=None):
    """(estimated bytes in game memory, tables). Lua 5.1 on a 64-bit client: a table header, 40 bytes per
    hash slot (slots rounded up to a power of two), 16 per array slot, a string's header plus its text
    (once: the game keeps one copy of equal strings). `seen` is shared between stores."""
    size, tables = 0, 0
    seen = set() if seen is None else seen
    stack = [value]
    while stack:
        v = stack.pop()
        if isinstance(v, dict):
            tables += 1
            slots = 1
            while slots < len(v):
                slots *= 2
            size += 56 + 40 * slots if v else 56
            for k, x in v.items():
                if isinstance(k, str) and k not in seen:
                    seen.add(k)
                    size += 25 + len(k)
                stack.append(x)
        elif isinstance(v, list):
            tables += 1
            size += 56 + 16 * len(v)
            stack.extend(v)
        elif isinstance(v, str) and v not in seen:
            seen.add(v)
            size += 25 + len(v)
    return size, tables


def estimate_mb(size):
    return size / (1024 * 1024)


def report(db, archive, path):
    lines = [f"{path}", ""]
    rows, seen = [], set()
    for key, value in db.items():
        if isinstance(value, (dict, list)):
            size, tables = weigh(value, seen)
            rows.append((estimate_mb(size), key, tables))
    rows.sort(reverse=True)
    total = sum(r[0] for r in rows) or 1
    lines.append(f"Saved data, largest first (about {sum(r[0] for r in rows):.1f} MB of game memory):")
    for mb, key, tables in rows[:15]:
        lines.append(f"  {mb:7.2f} MB  {100 * mb / total:4.0f}%  {key}  ({tables} tables)")
    cold = live = sent = 0
    for g in ((db.get("guild") or {}).get("guilds") or {}).values():
        for s in (g.get("cold") or {}).values():
            if isinstance(s, str):
                cold += 1
                sent += 1 if (recruit(s, g.get("dict")) or {}).get("sentOk") is not None else 0
        for r in (g.get("recruits") or {}).values():
            if isinstance(r, dict):
                live += 1
                sent += 1 if r.get("sentOk") is not None else 0
    if cold or live:
        lines.append(f"  recruit records: {cold} cold, {live} live")
        lines.append(f"  openers the game showed as sent: {sent}")
    for store in ("economy", "gear"):
        packed = tables = 0
        for c in (db.get(store) or {}).values():
            if isinstance(c, dict):
                for live_key, pack_key, _, _ in PACKED[store]:
                    packed += len(cv.as_list(c.get(pack_key)))
                    tables += len(cv.as_list(c.get(live_key)))
        if packed or tables:
            lines.append(f"  {store} records: {packed} packed, {tables} tables")
    lines.append("")
    if archive is None:
        lines.append(f"Archive: no {ARCHIVE_ADDON}.lua next to it (not installed, or never loaded).")
    else:
        lines.append("Archive:")
        for kind in sorted((archive.get("stores") or {})):
            entries = archive_entries(archive, kind)
            times = [e["t"] for e in entries if isinstance(e["t"], (int, float))]
            span = (f", moved {time.strftime('%Y-%m-%d', time.localtime(min(times)))}"
                    f" to {time.strftime('%Y-%m-%d', time.localtime(max(times)))}") if times else ""
            lines.append(f"  {kind}: {len(entries)} entries{span}  ({KINDS.get(kind, 'unknown kind')})")
    return "\n".join(lines)


def read_pair(path):
    sv = cv.read_saved_variables(path)
    db = sv.get(DB_NAME) or {}
    archive_path = path.with_name(ARCHIVE_ADDON + ".lua")
    archive = cv.read_saved_variables(archive_path).get(ARCHIVE_DB) if archive_path.exists() else None
    return db, archive


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("paths", nargs="*", type=pathlib.Path, help=f"{NAME}.lua SavedVariables files (default: all accounts)")
    ap.add_argument("--export", type=pathlib.Path, help="folder to write the archive's entries to, as JSON")
    args = ap.parse_args(argv)
    paths = args.paths or cv.find_saved_variables()
    if not paths:
        print(f"No {NAME} SavedVariables found. Pass the file (WTF/Account/<account>/SavedVariables/{NAME}.lua) "
              "or set WOW_DIR to your game folder.")
        return 1
    for path in paths:
        db, archive = read_pair(path)
        print(report(db, archive, path))
        print()
        if args.export and archive is not None:
            account = path.parent.parent.name
            out = args.export / account
            out.mkdir(parents=True, exist_ok=True)
            for kind in (archive.get("stores") or {}):
                target = out / f"{kind}.json"
                target.write_text(json.dumps(archive_entries(archive, kind), indent=1, ensure_ascii=False), encoding="utf-8")
                print(f"  wrote {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
