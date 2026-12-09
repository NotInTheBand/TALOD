"""Writes Sell junk's quest item list into Market.lua (Junk.QUEST_IDS).

Sell junk weighs a white Miscellaneous > Junk item by its price. Some of those
are items a quest asks for (turn-ins such as the Darkmoon Faire's, or pages of
a book): this lists every item of class 15 (Miscellaneous) subclass 0 (Junk),
quality gray or white, with a vendor price, that a quest asks for, so Sell
junk keeps it.

Source: CMaNGOS Classic database (https://github.com/cmangos/classic-db,
Full_DB/ClassicDB_1_12_1_*.sql.gz): item_template (class, subclass, quality,
SellPrice) and quest_template (ReqItemId1-4, ReqSourceId1-4). Cached in
tools/cache/ (git-ignored), shared with gen_fishing.py and gen_loot.py.

    python tools/gen_junk_keep.py              # fetch (cache) and rewrite the block in Market.lua
    python tools/gen_junk_keep.py --refresh    # ignore the cache
    python tools/gen_junk_keep.py --cache DIR  # read the cache from another folder
    python tools/gen_junk_keep.py --check      # only say whether Market.lua is up to date

The block sits between "-- BEGIN junk-quest-items" and "-- END junk-quest-items".
See docs/DATA.md.
"""
import gzip
import json
import pathlib
import re
import sys

import gen_fishing
from gen_fishing import fetch, table, CMANGOS_LIST, CMANGOS_RAW

ADDON = pathlib.Path(__file__).resolve().parent.parent
TARGET = ADDON / "Market.lua"
BEGIN, END = "-- BEGIN junk-quest-items", "-- END junk-quest-items"
PER_LINE = 12


def quest_items(refresh):
    listing = json.loads(fetch(CMANGOS_LIST, "cmangos_full_db.json", refresh))
    dump = next(f["name"] for f in listing if f["name"].endswith(".sql.gz"))
    sql = gzip.decompress(fetch(CMANGOS_RAW + dump, dump, refresh, binary=True)).decode("utf-8", "replace")
    items = {int(r["entry"]): r for r in table(sql, "item_template")}
    asked = set()
    for q in table(sql, "quest_template"):
        for k in ("ReqItemId1", "ReqItemId2", "ReqItemId3", "ReqItemId4",
                  "ReqSourceId1", "ReqSourceId2", "ReqSourceId3", "ReqSourceId4"):
            i = int(q.get(k) or 0)
            if i > 0:
                asked.add(i)
    out = []
    for i in sorted(asked):
        r = items.get(i)
        if not r:
            continue
        if int(r["class"]) == 15 and int(r["subclass"]) == 0 and int(r["Quality"]) <= 1 and int(r["SellPrice"]) > 0:
            out.append((i, r["name"]))
    return dump, out


def block(dump, ids):
    lines = [BEGIN, "-- %d items, from %s." % (len(ids), dump), "Junk.QUEST_IDS = {"]
    for k in range(0, len(ids), PER_LINE):
        lines.append("    " + " ".join("%d," % i for i, _ in ids[k:k + PER_LINE]))
    lines.append("}")
    lines.append(END)
    return "\n".join(lines)


def main():
    refresh = "--refresh" in sys.argv
    if "--cache" in sys.argv:
        gen_fishing.CACHE = pathlib.Path(sys.argv[sys.argv.index("--cache") + 1]).resolve()
    dump, ids = quest_items(refresh)
    raw = TARGET.read_bytes().decode("utf-8")
    nl = "\r\n" if "\r\n" in raw else "\n"
    text = raw.replace("\r\n", "\n")
    m = re.search(re.escape(BEGIN) + r".*?" + re.escape(END), text, re.S)
    if not m:
        sys.exit("no %s ... %s block in %s" % (BEGIN, END, TARGET.name))
    new = text[:m.start()] + block(dump, ids) + text[m.end():]
    if "--check" in sys.argv:
        print("up to date" if new == text else "Market.lua's quest item list is out of date")
        sys.exit(0 if new == text else 1)
    TARGET.write_bytes(new.replace("\n", nl).encode("utf-8"))
    print("wrote %d quest items into %s" % (len(ids), TARGET.name))
    for i, name in ids:
        print("  %6d  %s" % (i, name))


if __name__ == "__main__":
    main()
