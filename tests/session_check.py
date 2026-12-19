#!/usr/bin/env python3
"""Independent checker for TALOD-SESSION v1 bundles (with TALOD-ATT v1, TALOD-ROSTER v1, TALOD-BANK v1, TALOD-TRACK v1
and TALOD-CHAT v1 blocks).

Written from the format specs, not from the addon's Lua, so the two can catch each other's mistakes.
Standard library only. Not shipped.

    python tests/session_check.py check <bundle.txt>            OK, or the first bad line and why (exit 0 / 1)
    python tests/session_check.py receipt <bundle.txt> [toUnix]  the receipt codes for A, C, R, B, T and their mixes (hhhh-hhhh)
    python tests/session_check.py --self-test                    built-in cases (exit 0 / 1)

Where the specs left a rule open, TIS settled it in D-162 ("Clarifications", which win over the older ATT and CHAT
wording); those rules are marked "D-162 #n". A rule still open is marked "READING".
"""

import re
import sys
import unicodedata
import zlib

# Limits (SESSION v1 "RULES", ATT v1 "Limits", CHAT v1 "Limits").
MAX_BUNDLE_BYTES = 786432
MAX_ATT_BLOCKS = 32
MAX_BLOCK_BYTES = 65536
MAX_R = 200
MAX_B = 100
MAX_CHAT_ROWS = 20000
MAX_LINE_BYTES = 480
MAX_ROWCOUNT = 40000
MAX_SPAN = 86400            # ATT: end - start
MAX_H_PAST_X = 3600
MAX_H_LEN = 3600            # D-162 #22: H toUnix - fromUnix
MAX_H_COUNT = 100000        # D-162 #22
MIN_UNIX = 1704067200       # D-162 #22: every unix value, 2024-01-01 00:00 UTC
MAX_INT32 = 2147483647      # D-162 #22: X seq and stripVersion         # D-162 #20: H toUnix <= X toUnix + 3600 (M hiUnix <= X toUnix)
MAX_DIGITS = 10             # D-162 #16: every number in all three formats has at most 10 digits

INSTANCE_TYPES = ("none", "party", "raid", "pvp", "arena", "scenario")
MARKS = ("BENCH", "LATE", "EARLY")
M_KINDS = ("join", "leave", "kick", "promote", "demote", "motd", "rankperm")
M_SRCS = ("sys", "diff", "log")
CHAT_ORDER = {"K": 0, "S": 1, "P": 2, "C": 3, "H": 4, "M": 5}
SORT_KEY = {"K": "rankIndex", "S": "fromUnix", "P": "hourUnix", "C": "unix", "H": "fromUnix", "M": "loUnix"}
FIELDS = {"G": 6, "E": 8, "V": 3, "R": 13, "B": 4, "X": 5, "K": 3, "S": 3, "P": 4, "C": 5, "H": 4, "M": 11, "END": 3,
          "Y": 5, "N": 12, "D": 9}
MAX_MEMBERS = 1000          # ROSTER v1: N lines, and Y skipped
MAX_GIFTS = 3000            # BANK v1 (D-2100): D lines
MAX_ITEM_COUNT = 10000      # BANK v1: units of one item in one gift
MAX_READS = 1008            # TRACK v1 (D-2401): T lines
MAX_SEEN = 20000            # TRACK v1: P lines
MIN_READ_GAP = 300          # TRACK v1 "track-dense": seconds between two reads
MAX_WAITING = 100000        # TRACK v1: V waiting
# Receipt parts: any non-empty pick of A, C, R, B, T, in that order (BANK v1 adds B, TRACK v1 adds T), counted as bits
# A=1 C=2 R=4 B=8 T=16.
RECEIPT_PARTS = tuple("".join(c for i, c in enumerate("ACRBT") if m >> i & 1) for m in range(1, 32))
HEADS = ("TALOD-ATT^", "TALOD-ROSTER^", "TALOD-BANK^", "TALOD-TRACK^", "TALOD-CHAT^")

NUM_RE = re.compile(r"^(0|[1-9][0-9]*)$")
CLASS_RE = re.compile(r"^[A-Z]{1,20}$")
VERSION_RE = re.compile(r"^[0-9A-Za-z.-]{1,20}$")
CRC_RE = re.compile(r"^[0-9a-f]{8}$")


class Bad(Exception):
    def __init__(self, line, reason):
        Exception.__init__(self, "line %d: %s" % (line, reason))
        self.line = line
        self.reason = reason


def crc32_hex(data):
    """CRC-32, zlib / ISO-HDLC parameters, 8 lower-case hex digits."""
    return "%08x" % (zlib.crc32(data) & 0xFFFFFFFF)


# ---------------------------------------------------------------------------------------------------------------------
# Field rules

LINE_SEPARATORS = ("\u2028", "\u2029")


# D-162 #21: Default_Ignorable_Code_Point (Unicode DerivedCoreProperties; unicodedata has no such property).
DEFAULT_IGNORABLE = (
    (0x00AD, 0x00AD), (0x034F, 0x034F), (0x061C, 0x061C), (0x115F, 0x1160), (0x17B4, 0x17B5), (0x180B, 0x180F),
    (0x200B, 0x200F), (0x202A, 0x202E), (0x2060, 0x206F), (0x3164, 0x3164), (0xFE00, 0xFE0F), (0xFEFF, 0xFEFF),
    (0xFFA0, 0xFFA0), (0xFFF0, 0xFFF8), (0x1BCA0, 0x1BCA3), (0x1D173, 0x1D17A), (0xE0000, 0xE0FFF),
)


def is_default_ignorable(ch):
    c = ord(ch)
    return any(lo <= c <= hi for lo, hi in DEFAULT_IGNORABLE)


def is_forbidden(ch):
    # D-162 #9: Unicode Cc (control) and Cf (format: bidi overrides, zero-width characters), plus U+2028 / U+2029.
    # D-162 #21: Default_Ignorable_Code_Point, and every space separator (Zs) other than U+0020.
    cat = unicodedata.category(ch)
    return (cat in ("Cc", "Cf") or ch in LINE_SEPARATORS or is_default_ignorable(ch)
            or (cat == "Zs" and ch != " "))


def num(n, value, what, lo=None, hi=None):
    if not NUM_RE.match(value):
        raise Bad(n, "%s %r is not an unsigned decimal number without leading zeros" % (what, value))
    if len(value) > MAX_DIGITS:
        raise Bad(n, "%s %r has more than %d digits" % (what, value, MAX_DIGITS))
    v = int(value)
    if lo is not None and v < lo:
        raise Bad(n, "%s %d is below %d" % (what, v, lo))
    if hi is not None and v > hi:
        raise Bad(n, "%s %d is above %d" % (what, v, hi))
    return v


def unix(n, value, what):
    # D-162 #22: every unix value is at least MIN_UNIX.
    return num(n, value, what, MIN_UNIX)


def text(n, value, what, lo, hi):
    # Separators and forbidden characters are refused for the whole line before fields are read.
    # D-162 #8: lengths are Unicode code points of the text as sent (names: after NFC, see name()).
    if not lo <= len(value) <= hi:
        raise Bad(n, "%s is %d characters, must be %d-%d" % (what, len(value), lo, hi))
    return value


def name(n, value, what):
    """One part (Era) or "First Surname" (Forever): letters only, first part 2-12, at most 40 in all."""
    # D-162 #8: validated and counted after NFC.
    v = unicodedata.normalize("NFC", value)
    parts = v.split(" ")
    if "" in parts:
        raise Bad(n, "%s %r is empty or has a stray space" % (what, value))
    if len(parts) > 2:
        raise Bad(n, "%s %r has more than two parts" % (what, value))
    for p in parts:
        # D-162 #21: letters are category L except Lm (modifier letters).
        for ch in p:
            cat = unicodedata.category(ch)
            if cat == "Lm":
                raise Bad(n, "%s %r has a modifier letter U+%04X" % (what, value, ord(ch)))
            if not cat.startswith("L"):
                raise Bad(n, "%s %r has a character that is not a letter" % (what, value))
    if not 2 <= len(parts[0]) <= 12:
        raise Bad(n, "%s %r: first name must be 2-12 letters" % (what, value))
    if len(v) > 40:
        raise Bad(n, "%s %r is over 40 characters" % (what, value))
    return value


def realm(n, value, what):
    if not 1 <= len(value) <= 32:
        raise Bad(n, "%s is %d characters, must be 1-32" % (what, len(value)))
    if value != value.strip(" "):
        raise Bad(n, "%s %r has a leading or trailing space" % (what, value))
    # D-162 #21: no combining marks, no two spaces in a row.
    if "  " in value:
        raise Bad(n, "%s %r has two spaces in a row" % (what, value))
    for ch in value:
        if unicodedata.category(ch).startswith("M"):
            raise Bad(n, "%s %r has a combining mark U+%04X" % (what, value, ord(ch)))
    return value


def person(n, nm, rl, what, may_be_empty):
    """A name + realm pair. When allowed, both empty means hidden / unknown; one empty alone is refused."""
    if nm == "" and rl == "":
        if may_be_empty:
            return None
        raise Bad(n, "%s name and realm are empty" % what)
    if nm == "" or rl == "":
        raise Bad(n, "%s: name and realm must both be filled or both be empty" % what)
    name(n, nm, what + " name")
    realm(n, rl, what + " realm")
    return (nm, rl)


def char_key(nm, rl):
    # D-162 #11 / #19: "one line per (name, realm)" compares TIS's nameKey: NFC, then JavaScript toLowerCase() with no
    # locale (not a full Unicode fold). str.lower() is the closest match: "Straße" and "Strasse" stay apart.
    return (unicodedata.normalize("NFC", nm).lower(), unicodedata.normalize("NFC", rl).lower())


# ---------------------------------------------------------------------------------------------------------------------
# The bundle

def split_lines(data):
    """Bytes -> list of (line number, text) for every physical line, CRLF accepted."""
    if data.startswith(b"\xef\xbb\xbf"):
        raise Bad(1, "the file starts with a byte order mark (BOM)")
    try:
        s = data.decode("utf-8", errors="strict")
    except UnicodeDecodeError as e:
        line = data[:e.start].count(b"\n") + 1
        raise Bad(line, "not valid UTF-8 (byte %d)" % e.start)
    raw = s.split("\n")
    if raw and raw[-1] == "":
        raw.pop()             # the LF that ends the last line
    out = []
    for i, ln in enumerate(raw):
        if ln.endswith("\r"):
            ln = ln[:-1]
        out.append((i + 1, ln))
    return out


def fields(n, line, kind):
    f = line.split("^")
    want = FIELDS[kind]
    if len(f) != want:
        raise Bad(n, "%s line has %d fields, must have %d" % (kind, len(f), want))
    return f


def check_line_chars(n, line):
    b = len(line.encode("utf-8"))
    # D-162 #6: the 480-byte limit counts the line's UTF-8 bytes without its terminator.
    if b > MAX_LINE_BYTES:
        raise Bad(n, "line is %d bytes, over %d" % (b, MAX_LINE_BYTES))
    if "|" in line:
        raise Bad(n, 'line contains "|"')
    for ch in line:
        if is_forbidden(ch):
            raise Bad(n, "line contains forbidden character U+%04X (control, format, ignorable or a space other than "
                         "U+0020)" % ord(ch))


class Bundle(object):
    def __init__(self):
        self.g = None
        self.att = []          # dicts: line, start, end, r, b
        self.chat = None       # dict: line, seq, frm, to, rows
        self.roster = None     # dict: yline, read, members, notes, skipped, ranks
        self.bank = None       # dict: vline, gifts (list of dicts)
        self.track = None      # dict: vline, reads (list of dicts with seen)
        self.row_count = None
        self.crc = None


def check_bytes(data):
    """Validate a whole bundle. Returns a Bundle; raises Bad(line, reason) at the first broken rule."""
    lines = split_lines(data)
    if not lines:
        raise Bad(1, "empty file")

    # Bundle size, named at the line that crosses it. D-162 #6: the raw bytes received, CR included.
    if len(data) > MAX_BUNDLE_BYTES:
        total = 0
        for n, ln in lines:
            total += len(ln.encode("utf-8")) + 1
            if total > MAX_BUNDLE_BYTES:
                raise Bad(n, "bundle is %d bytes, over %d" % (len(data), MAX_BUNDLE_BYTES))
        raise Bad(lines[-1][0], "bundle is %d bytes, over %d" % (len(data), MAX_BUNDLE_BYTES))

    # Find END: the first line whose type is END. After it only blank lines (D-162 #17); a blank line before it is
    # an unknown line and is refused where it stands.
    end_at = None
    for i, (n, ln) in enumerate(lines):
        if ln.split("^", 1)[0] == "END":
            end_at = i
            break
    body = lines if end_at is None else lines[:end_at]

    bd = Bundle()
    pos = 0

    def at(i):
        return body[i] if i < len(body) else None

    # Line 1
    n, ln = body[0] if body else lines[0]
    check_line_chars(n, ln)
    if ln != "TALOD-SESSION^1":
        if ln.startswith("TALOD-SESSION^"):
            raise Bad(n, "unsupported bundle version %r (this checker knows 1)" % ln)
        raise Bad(n, "line 1 must be TALOD-SESSION^1")
    pos = 1

    # Line 2: G
    if at(pos) is None:
        raise Bad(n + 1, "G line missing")
    n, ln = at(pos)
    check_line_chars(n, ln)
    if ln.split("^", 1)[0] != "G":
        raise Bad(n, "line 2 must be the G line")
    f = fields(n, ln, "G")
    # D-162 #10: the guild is required, 1-32; TIS cannot place a bundle without it.
    text(n, f[1], "guild", 1, 32)
    realm(n, f[2], "realm")
    person(n, f[3], f[4], "exporter", False)
    if not VERSION_RE.match(f[5]):
        raise Bad(n, "addonVersion %r must be 1-20 of [0-9A-Za-z.-]" % f[5])
    bd.g = {"guild": f[1], "realm": f[2], "name": f[3], "erealm": f[4], "version": f[5]}
    pos += 1

    last_start = None
    while at(pos) is not None:
        n, ln = at(pos)
        check_line_chars(n, ln)
        if ln == "TALOD-ATT^1":
            if bd.chat is not None:
                raise Bad(n, "an ATT block after the CHAT block (ATT blocks come first)")
            if bd.roster is not None:
                raise Bad(n, "an ATT block after the ROSTER block (ATT blocks come first)")
            if bd.bank is not None:
                raise Bad(n, "an ATT block after the BANK block (ATT blocks come first)")
            if bd.track is not None:
                raise Bad(n, "an ATT block after the TRACK block (ATT blocks come first)")
            if len(bd.att) >= MAX_ATT_BLOCKS:
                raise Bad(n, "more than %d ATT blocks" % MAX_ATT_BLOCKS)
            pos, blk = att_block(body, pos, bd)
            if last_start is not None and blk["start"] <= last_start:
                raise Bad(blk["eline"], "ATT blocks must be in ascending startUnix order, no two equal")
            last_start = blk["start"]
            bd.att.append(blk)
        elif ln == "TALOD-ROSTER^1":
            if bd.roster is not None:
                raise Bad(n, "a second ROSTER block (at most one)")
            if bd.chat is not None:
                raise Bad(n, "a ROSTER block after the CHAT block (ROSTER comes before CHAT)")
            if bd.bank is not None:
                raise Bad(n, "a ROSTER block after the BANK block (ROSTER comes before BANK)")
            if bd.track is not None:
                raise Bad(n, "a ROSTER block after the TRACK block (ROSTER comes before TRACK)")
            pos, bd.roster = roster_block(body, pos, bd)
        elif ln == "TALOD-BANK^1":
            if bd.bank is not None:
                raise Bad(n, "a second BANK block (at most one)")
            if bd.chat is not None:
                raise Bad(n, "a BANK block after the CHAT block (BANK comes before CHAT)")
            if bd.track is not None:
                raise Bad(n, "a BANK block after the TRACK block (BANK comes before TRACK)")
            pos, bd.bank = bank_block(body, pos, bd)
        elif ln == "TALOD-TRACK^1":
            if bd.track is not None:
                raise Bad(n, "a second TRACK block (at most one)")
            if bd.chat is not None:
                raise Bad(n, "a TRACK block after the CHAT block (TRACK comes before CHAT)")
            pos, bd.track = track_block(body, pos, bd)
        elif ln == "TALOD-CHAT^1":
            if bd.chat is not None:
                raise Bad(n, "a second CHAT block (at most one)")
            pos, bd.chat = chat_block(body, pos, bd)
        elif ln.startswith(HEADS):
            raise Bad(n, "unsupported block version %r (this checker knows 1)" % ln)
        else:
            raise Bad(n, "expected TALOD-ATT^1, TALOD-ROSTER^1, TALOD-BANK^1, TALOD-TRACK^1, TALOD-CHAT^1 or END, found a %r line"
                      % ln.split("^", 1)[0])

    if end_at is None:
        raise Bad(lines[-1][0] + 1, "END line missing (the bundle is cut short)")
    n, ln = lines[end_at]
    check_line_chars(n, ln)
    if not bd.att and bd.chat is None and bd.roster is None and bd.bank is None and bd.track is None:
        raise Bad(n, "the bundle has no block (at least one ATT, ROSTER, BANK, TRACK or CHAT block)")
    f = fields(n, ln, "END")
    rc = num(n, f[1], "rowCount", 1, MAX_ROWCOUNT)
    if not CRC_RE.match(f[2]):
        raise Bad(n, "crc32 %r must be 8 lower-case hex digits" % f[2])
    actual_rows = end_at - 1          # D-162 #4: every line after line 1 and before END
    if rc != actual_rows:
        raise Bad(n, "rowCount says %d, the bundle has %d lines between line 1 and END" % (rc, actual_rows))
    # D-162 #7: whatever terminator arrived, the CRC is over each line + exactly one LF.
    blob = "".join(l + "\n" for _, l in lines[:end_at]).encode("utf-8")
    crc = crc32_hex(blob)
    if crc != f[2]:
        raise Bad(n, "crc32 says %s, the bundle's is %s" % (f[2], crc))
    for n2, l2 in lines[end_at + 1:]:
        if l2 != "":
            raise Bad(n2, "text after END")
    bd.row_count = rc
    bd.crc = f[2]
    return bd


def att_block(body, pos, bd):
    hn, hl = body[pos]
    size = len(hl.encode("utf-8")) + 1
    pos += 1
    if pos >= len(body):
        raise Bad(hn + 1, "ATT block has no E line")
    n, ln = body[pos]
    check_line_chars(n, ln)
    if ln.split("^", 1)[0] != "E":
        raise Bad(n, "the line after TALOD-ATT^1 must be the E line")
    size += len(ln.encode("utf-8")) + 1
    f = fields(n, ln, "E")
    text(n, f[1], "eventId", 1, 80)
    start = unix(n, f[2], "startUnix")
    end = unix(n, f[3], "endUnix")
    if not start < end:
        raise Bad(n, "startUnix must be before endUnix")
    if end - start > MAX_SPAN:
        raise Bad(n, "endUnix - startUnix is %d, over %d" % (end - start, MAX_SPAN))
    text(n, f[4], "zone", 0, 64)
    if f[5] not in INSTANCE_TYPES:
        raise Bad(n, "instanceType %r is not one of %s" % (f[5], ", ".join(INSTANCE_TYPES)))
    person(n, f[6], f[7], "exporter", False)
    if f[6] != bd.g["name"] or f[7] != bd.g["erealm"]:
        raise Bad(n, "E exporter %s-%s is not G's exporter %s-%s" % (f[6], f[7], bd.g["name"], bd.g["erealm"]))
    blk = {"eline": n, "start": start, "end": end, "r": 0, "b": 0}
    exporter = char_key(f[6], f[7])
    seen_r = set()
    seen_b = set()
    in_b = False
    pos += 1
    # TC10 D-1503: one optional V^event^<flaggedUnix> line right after E (an event party), inside the span.
    if pos < len(body) and body[pos][1].split("^", 1)[0] == "V":
        n, ln = body[pos]
        check_line_chars(n, ln)
        size += len(ln.encode("utf-8")) + 1
        f = fields(n, ln, "V")
        if f[1] != "event":
            raise Bad(n, "V kind must be event")
        at = unix(n, f[2], "flaggedUnix")
        if not start <= at <= end:
            raise Bad(n, "must have startUnix <= flaggedUnix <= endUnix")
        blk["event"] = at
        pos += 1
    while pos < len(body):
        n, ln = body[pos]
        kind = ln.split("^", 1)[0]
        if ln.startswith(HEADS):
            break
        check_line_chars(n, ln)
        size += len(ln.encode("utf-8")) + 1
        # D-162 #6: the 65536-byte block limit counts TALOD-ATT^1 through its last line, each with one LF.
        if size > MAX_BLOCK_BYTES:
            raise Bad(n, "ATT block is over %d bytes" % MAX_BLOCK_BYTES)
        if kind == "R":
            if in_b:
                raise Bad(n, "R line after a B line (all R lines come first)")
            r_line(n, ln, blk, seen_r)
            blk["r"] += 1
            if blk["r"] > MAX_R:
                raise Bad(n, "more than %d R lines in one ATT block" % MAX_R)
        elif kind == "B":
            in_b = True
            f = fields(n, ln, "B")
            person(n, f[1], f[2], "B", False)
            text(n, f[3], "note", 0, 80)
            k = char_key(f[1], f[2])
            if k in seen_r:
                raise Bad(n, "%s-%s has an R line and a B line" % (f[1], f[2]))
            if k in seen_b:
                raise Bad(n, "%s-%s has two B lines" % (f[1], f[2]))
            seen_b.add(k)
            blk["b"] += 1
            if blk["b"] > MAX_B:
                raise Bad(n, "more than %d B lines in one ATT block" % MAX_B)
        else:
            raise Bad(n, "unknown line type %r in an ATT block" % kind)
        pos += 1
    if blk["r"] < 1:
        raise Bad(blk["eline"], "ATT block has no R line (1-%d)" % MAX_R)
    if exporter not in seen_r:
        raise Bad(blk["eline"], "the exporter has no R line of their own in this block")
    return pos, blk


def r_line(n, ln, blk, seen_r):
    f = fields(n, ln, "R")
    person(n, f[1], f[2], "R", False)
    if not CLASS_RE.match(f[3]):
        raise Bad(n, "CLASS %r must be 1-20 of [A-Z]" % f[3])
    num(n, f[4], "level", 1, 99)
    text(n, f[5], "guild", 0, 32)
    text(n, f[6], "rank", 0, 32)
    if f[5] == "" and f[6] != "":
        raise Bad(n, "rank must be empty when guild is empty")
    # D-162 #12: subgroup 0-8, informational, not cross-checked against instanceType.
    num(n, f[7], "subgroup", 0, 8)
    joined = unix(n, f[8], "joinedUnix")
    left = unix(n, f[9], "leftUnix")
    secs = num(n, f[10], "secondsPresent")
    if not blk["start"] <= joined <= left <= blk["end"]:
        raise Bad(n, "must have startUnix <= joinedUnix <= leftUnix <= endUnix")
    if secs > left - joined:
        raise Bad(n, "secondsPresent %d is more than leftUnix - joinedUnix (%d)" % (secs, left - joined))
    marks(n, f[11])
    text(n, f[12], "note", 0, 80)
    k = char_key(f[1], f[2])
    if k in seen_r:
        raise Bad(n, "%s-%s has two R lines" % (f[1], f[2]))
    seen_r.add(k)


def marks(n, value):
    if value == "":
        return
    toks = value.split(",")
    idx = []
    for t in toks:
        if t not in MARKS:
            raise Bad(n, "unknown mark %r (BENCH, LATE, EARLY)" % t)
        idx.append(MARKS.index(t))
    if idx != sorted(set(idx)):
        raise Bad(n, "marks %r must be in the order BENCH, LATE, EARLY, each at most once" % value)


def chat_block(body, pos, bd):
    hn, _ = body[pos]
    pos += 1
    if pos >= len(body):
        raise Bad(hn + 1, "CHAT block has no X line")
    n, ln = body[pos]
    check_line_chars(n, ln)
    if ln.split("^", 1)[0] != "X":
        raise Bad(n, "the line after TALOD-CHAT^1 must be the X line")
    f = fields(n, ln, "X")
    seq = num(n, f[1], "seq", 0, MAX_INT32)
    frm = unix(n, f[2], "fromUnix")
    to = unix(n, f[3], "toUnix")
    num(n, f[4], "stripVersion", 0, MAX_INT32)
    # D-162 #24 (D-172): no limit on to - from; only from < to.
    if not frm < to:
        raise Bad(n, "X fromUnix must be before toUnix")
    ch = {"xline": n, "seq": seq, "frm": frm, "to": to, "rows": 0}
    spans = []
    order = -1
    last_t = {}
    ranks = set()
    pos += 1
    while pos < len(body):
        n, ln = body[pos]
        if ln.startswith(HEADS):
            break
        check_line_chars(n, ln)
        kind = ln.split("^", 1)[0]
        if kind not in CHAT_ORDER:
            raise Bad(n, "unknown line type %r in a CHAT block" % kind)
        if CHAT_ORDER[kind] < order:
            raise Bad(n, "%s line out of order (K, S, P, C, H, M)" % kind)
        order = CHAT_ORDER[kind]
        ch["rows"] += 1
        if ch["rows"] > MAX_CHAT_ROWS:
            raise Bad(n, "more than %d chat rows" % MAX_CHAT_ROWS)
        f = fields(n, ln, kind)
        t = None
        if kind == "K":
            # D-162 #13: rankIndex 0-9, each at most once, lines ascending by it; rankName 0-32.
            r = num(n, f[1], "rankIndex", 0, 9)
            if r in ranks:
                raise Bad(n, "K rankIndex %d appears twice" % r)
            ranks.add(r)
            text(n, f[2], "rankName", 0, 32)
            t = r
        elif kind == "S":
            a = unix(n, f[1], "S fromUnix")
            b = unix(n, f[2], "S toUnix")
            # D-162 #14: from < to, inside [X from, X to]; spans may touch (to == next from) but not overlap.
            if not a < b:
                raise Bad(n, "S fromUnix must be before toUnix")
            if a < frm or b > to:
                raise Bad(n, "S span %d-%d is not inside the X window %d-%d" % (a, b, frm, to))
            if spans and a < spans[-1][1]:
                raise Bad(n, "S spans must be sorted and must not overlap")
            spans.append((a, b))
            t = a
        elif kind == "P":
            h = unix(n, f[1], "hourUnix")
            if h % 3600 != 0:
                raise Bad(n, "hourUnix %d is not a multiple of 3600" % h)
            person(n, f[2], f[3], "P", False)
            # D-162 #1: the hour [h, h+3600) overlaps at least one span.
            if not any(s < h + 3600 and e >= h for s, e in spans):
                raise Bad(n, "P hour %d does not lie in any S span" % h)
            t = h
        elif kind == "C":
            u = unix(n, f[1], "unix")
            person(n, f[2], f[3], "C sender", True)
            text(n, f[4], "text", 1, 255)
            if not any(s <= u <= e for s, e in spans):
                raise Bad(n, "C line at %d does not lie in any S span" % u)
            t = u
        elif kind == "H":
            a = unix(n, f[1], "H fromUnix")
            b = unix(n, f[2], "H toUnix")
            num(n, f[3], "count", 1, MAX_H_COUNT)
            # D-162 #14: from < to, and the row overlaps at least one span.
            # READING: [from, to) against the closed span, as for P's hour (touching only at H's end is no overlap).
            if not a < b:
                raise Bad(n, "H fromUnix must be before toUnix")
            if b - a > MAX_H_LEN:
                raise Bad(n, "H toUnix - fromUnix is %d, over %d" % (b - a, MAX_H_LEN))
            if b > to + MAX_H_PAST_X:
                raise Bad(n, "H toUnix %d is past X toUnix + %d (%d)" % (b, MAX_H_PAST_X, to + MAX_H_PAST_X))
            if not any(s < b and e >= a for s, e in spans):
                raise Bad(n, "H row %d-%d does not overlap any S span" % (a, b))
            t = a
        elif kind == "M":
            lo = unix(n, f[1], "loUnix")
            hi = unix(n, f[2], "hiUnix")
            if lo > hi:
                raise Bad(n, "M loUnix must not be after hiUnix")
            # D-162 #20
            if hi > to:
                raise Bad(n, "M hiUnix %d is past X toUnix %d" % (hi, to))
            if f[3] not in M_KINDS:
                raise Bad(n, "M kind %r is not one of %s" % (f[3], ", ".join(M_KINDS)))
            if f[4] not in M_SRCS:
                raise Bad(n, "M src %r is not one of %s" % (f[4], ", ".join(M_SRCS)))
            # D-162 #15: a subject for join, leave, kick, promote, demote; none for motd, rankperm.
            if f[3] in ("motd", "rankperm"):
                if f[5] != "" or f[6] != "":
                    raise Bad(n, "M subject must be empty for %s" % f[3])
            else:
                person(n, f[5], f[6], "M subject", False)
            person(n, f[7], f[8], "M actor", True)
            for i, w in ((9, "oldRank"), (10, "newRank")):
                if f[i] != "":
                    num(n, f[i], w, 0, 9)
            # D-162 #2: the window [lo, hi] overlaps at least one span.
            if not any(s <= hi and e >= lo for s, e in spans):
                raise Bad(n, "M window %d-%d does not lie in any S span" % (lo, hi))
            t = lo
        if t is not None:
            # D-162 #3: non-decreasing per type on S from, P hour, C unix, H from, M lo; K strictly by rankIndex
            # (equal rankIndex is already refused above).
            if kind in last_t and t < last_t[kind]:
                raise Bad(n, "%s lines must be sorted ascending by %s" % (kind, SORT_KEY[kind]))
            last_t[kind] = t
        pos += 1
    return pos, ch


def roster_block(body, pos, bd):
    """TALOD-ROSTER v1: Y, then K lines (rank ascending), then N lines, one per member."""
    hn, _ = body[pos]
    pos += 1
    if pos >= len(body):
        raise Bad(hn + 1, "ROSTER block has no Y line")
    n, ln = body[pos]
    check_line_chars(n, ln)
    if ln.split("^", 1)[0] != "Y":
        raise Bad(n, "the line after TALOD-ROSTER^1 must be the Y line")
    f = fields(n, ln, "Y")
    yline = n
    read = unix(n, f[1], "readUnix")
    count = num(n, f[2], "members", 1, MAX_MEMBERS)
    if f[3] not in ("0", "1"):
        raise Bad(n, "officerNotes %r must be 0 or 1" % f[3])
    notes = f[3] == "1"
    skipped = num(n, f[4], "skipped", 0, MAX_MEMBERS)
    ro = {"yline": yline, "read": read, "members": [], "notes": notes, "skipped": skipped, "ranks": []}
    seen = {}
    pos += 1
    while pos < len(body):
        n, ln = body[pos]
        if ln.startswith(HEADS):
            break
        check_line_chars(n, ln)
        kind = ln.split("^", 1)[0]
        if kind == "K":
            if ro["members"]:
                raise Bad(n, "a K line after an N line (ranks come first)")
            f = fields(n, ln, "K")
            ri = num(n, f[1], "rankIndex", 0, 9)
            if ro["ranks"] and ri <= ro["ranks"][-1]:
                raise Bad(n, "K rankIndex must be ascending, each once")
            text(n, f[2], "rankName", 0, 32)
            ro["ranks"].append(ri)
        elif kind == "N":
            if len(ro["members"]) >= MAX_MEMBERS:
                raise Bad(n, "more than %d N lines" % MAX_MEMBERS)
            f = fields(n, ln, "N")
            person(n, f[1], f[2], "member", False)
            if not CLASS_RE.match(f[3]):
                raise Bad(n, "CLASS %r must be 1-20 of A-Z" % f[3])
            num(n, f[4], "level", 1, 99)
            num(n, f[5], "rankIndex", 0, 9)
            if f[6] not in ("0", "1"):
                raise Bad(n, "online %r must be 0 or 1" % f[6])
            if f[7] != "":
                if f[6] == "1":
                    raise Bad(n, "lastOnlineUnix must be empty for a member online")
                if unix(n, f[7], "lastOnlineUnix") > read:
                    raise Bad(n, "lastOnlineUnix after the Y readUnix")
            if f[8] not in ("", "AFK", "DND") or (f[8] != "" and f[6] != "1"):
                raise Bad(n, "status %r must be empty, or AFK / DND for a member online" % f[8])
            text(n, f[9], "zone", 0, 64)
            text(n, f[10], "note", 0, 64)
            text(n, f[11], "officerNote", 0, 64)
            if not notes and f[11] != "":
                raise Bad(n, "an officer note while Y says officer notes were not read")
            key = char_key(f[1], f[2])
            if key in seen:
                raise Bad(n, "%s is listed twice in the roster (line %d)" % (f[1], seen[key]))
            seen[key] = n
            ro["members"].append((f[1], f[2]))
        else:
            raise Bad(n, "a ROSTER block holds only K and N lines after Y, found a %r line" % kind)
        pos += 1
    if len(ro["members"]) != count:
        raise Bad(yline, "Y says %d members, the block has %d N lines" % (count, len(ro["members"])))
    if char_key(bd.g["name"], bd.g["erealm"]) not in seen:
        raise Bad(yline, "the exporter has no N line of their own")
    return pos, ro


def bank_block(body, pos, bd):
    """TALOD-BANK v1 (D-2100): V, then 1-3000 D lines in time order (equal times allowed)."""
    hn, _ = body[pos]
    pos += 1
    if pos >= len(body):
        raise Bad(hn + 1, "BANK block has no V line")
    n, ln = body[pos]
    check_line_chars(n, ln)
    if ln.split("^", 1)[0] != "V":
        raise Bad(n, "the line after TALOD-BANK^1 must be the V line")
    f = ln.split("^")
    if len(f) != 2:
        raise Bad(n, "V line has %d fields, expected 2" % len(f))
    vline = n
    count = num(n, f[1], "gifts", 1, MAX_GIFTS)
    bk = {"vline": vline, "gifts": []}
    last = None
    pos += 1
    while pos < len(body):
        n, ln = body[pos]
        if ln.startswith(HEADS):
            break
        check_line_chars(n, ln)
        kind = ln.split("^", 1)[0]
        if kind != "D":
            raise Bad(n, "a BANK block holds only D lines after V, found a %r line" % kind)
        if len(bk["gifts"]) >= MAX_GIFTS:
            raise Bad(n, "more than %d D lines" % MAX_GIFTS)
        f = fields(n, ln, "D")
        t = unix(n, f[1], "unix")
        if last is not None and t < last:
            raise Bad(n, "D unix must not go down (%d after %d)" % (t, last))
        last = t
        if f[3] not in ("W", "M", "T"):
            raise Bad(n, "route %r must be W, M or T" % f[3])
        if f[2] not in ("E", "H", "D"):
            raise Bad(n, "precision %r must be E, H or D" % f[2])
        if (f[3] == "W") != (f[2] != "E"):
            raise Bad(n, "precision %s does not go with route %s (W takes H or D, M and T take E)" % (f[2], f[3]))
        person(n, f[4], f[5], "giver", False)
        if f[6] != "":
            if f[7] != "" or f[8] != "":
                raise Bad(n, "a gift is money or an item, not both")
            gift = {"copper": num(n, f[6], "copper", 1, MAX_INT32)}
        else:
            if f[7] == "" or f[8] == "":
                raise Bad(n, "an item gift needs itemId and count")
            gift = {"item": num(n, f[7], "itemId", 1, MAX_INT32), "count": num(n, f[8], "count", 1, MAX_ITEM_COUNT)}
        gift.update({"line": n, "unix": t, "precision": f[2], "route": f[3], "name": f[4], "realm": f[5]})
        bk["gifts"].append(gift)
        pos += 1
    if len(bk["gifts"]) != count:
        raise Bad(vline, "V says %d gifts, the block has %d D lines" % (count, len(bk["gifts"])))
    return pos, bk


def track_block(body, pos, bd):
    """TALOD-TRACK v1 (D-2401): V^reads^waiting, then 1-1008 reads: T^unix^members^online and its online P lines."""
    hn, _ = body[pos]
    pos += 1
    if pos >= len(body):
        raise Bad(hn + 1, "TRACK block has no V line")
    n, ln = body[pos]
    check_line_chars(n, ln)
    if ln.split("^", 1)[0] != "V":
        raise Bad(n, "the line after TALOD-TRACK^1 must be the V line")
    f = ln.split("^")
    if len(f) != 3:
        raise Bad(n, "V line has %d fields, expected 3" % len(f))
    vline = n
    count = num(n, f[1], "reads", 1, MAX_READS)
    num(n, f[2], "waiting", 0, MAX_WAITING)
    me = char_key(bd.g["name"], bd.g["erealm"])
    tr = {"vline": vline, "reads": []}
    seen = 0
    last = None
    read = None
    pos += 1
    while pos < len(body):
        n, ln = body[pos]
        if ln.startswith(HEADS):
            break
        check_line_chars(n, ln)
        kind = ln.split("^", 1)[0]
        if kind == "T":
            if read is not None and len(read["seen"]) != read["online"]:
                raise Bad(read["line"], "T says %d online, the read has %d P lines" % (read["online"], len(read["seen"])))
            if read is not None and me not in read["keys"]:
                raise Bad(read["line"], "the exporter has no P line in this read (track-self)")
            if len(tr["reads"]) >= MAX_READS:
                raise Bad(n, "more than %d T lines" % MAX_READS)
            f = ln.split("^")
            if len(f) != 4:
                raise Bad(n, "T line has %d fields, expected 4" % len(f))
            t = unix(n, f[1], "readUnix")
            if last is not None and t - last < MIN_READ_GAP:
                raise Bad(n, "T readUnix %d is less than %d s after %d (track-dense)" % (t, MIN_READ_GAP, last))
            last = t
            members = num(n, f[2], "members", 1, MAX_MEMBERS)
            online = num(n, f[3], "online", 1, members)
            read = {"line": n, "unix": t, "members": members, "online": online, "seen": [], "keys": set()}
            tr["reads"].append(read)
        elif kind == "P":
            if read is None:
                raise Bad(n, "a P line before the first T line")
            f = ln.split("^")
            if len(f) != 6:
                raise Bad(n, "P line has %d fields, expected 6" % len(f))
            person(n, f[1], f[2], "member", False)
            if not CLASS_RE.match(f[3]):
                raise Bad(n, "CLASS %r must be 1-20 of A-Z" % f[3])
            lvl = num(n, f[4], "level", 1, 99)
            text(n, f[5], "zone", 0, 64)
            key = char_key(f[1], f[2])
            if key in read["keys"]:
                raise Bad(n, "%s-%s twice in one read" % (f[1], f[2]))
            read["keys"].add(key)
            seen += 1
            if seen > MAX_SEEN:
                raise Bad(n, "more than %d P lines (too-many-rows)" % MAX_SEEN)
            read["seen"].append({"line": n, "name": f[1], "realm": f[2], "class": f[3], "level": lvl, "zone": f[5]})
        else:
            raise Bad(n, "a TRACK block holds only T and P lines after V, found a %r line" % kind)
        pos += 1
    if read is not None and len(read["seen"]) != read["online"]:
        raise Bad(read["line"], "T says %d online, the read has %d P lines" % (read["online"], len(read["seen"])))
    if read is not None and me not in read["keys"]:
        raise Bad(read["line"], "the exporter has no P line in this read (track-self)")
    if len(tr["reads"]) != count:
        raise Bad(vline, "V says %d reads, the block has %d T lines" % (count, len(tr["reads"])))
    return pos, tr


def check_file(path):
    with open(path, "rb") as fh:
        return check_bytes(fh.read())


def receipt_codes(bd, to_unix=None):
    if to_unix is None:
        to_unix = bd.chat["to"] if bd.chat is not None else 0
    out = []
    for parts in RECEIPT_PARTS:
        c = crc32_hex(("TIS-RCPT^2^%s^%d^%d^%s" % (bd.crc, to_unix, bd.row_count, parts)).encode("utf-8"))
        out.append((parts, c[:4] + "-" + c[4:]))
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Self-test. Every name here is made up.

G = "G^Iron Wolves^Stormreach^Aldric Vane^Stormreach^0.36.0"
T0 = 1764000000            # a multiple of 3600

ATT1 = [
    "TALOD-ATT^1",
    "E^raid-1^%d^%d^Molten Core^raid^Aldric Vane^Stormreach" % (T0, T0 + 7200),
    "R^Aldric Vane^Stormreach^WARRIOR^60^Iron Wolves^Officer^1^%d^%d^7200^^" % (T0, T0 + 7200),
    "R^Brenna Ashby^Stormreach^PRIEST^60^Iron Wolves^Member^2^%d^%d^6000^LATE,EARLY^came from work" % (T0 + 600, T0 + 7000),
    "R^Corwin^Stormreach^MAGE^58^^^0^%d^%d^3000^^" % (T0, T0 + 3600),
    "R^Élise Moreau^Silver Hand^ROGUE^60^Iron Wolves^Member^3^%d^%d^7000^BENCH^" % (T0, T0 + 7200),
    "B^Dorrin Hale^Stormreach^asked to sit",
]
ATT2 = [
    "TALOD-ATT^1",
    "E^dungeon^%d^%d^^party^Aldric Vane^Stormreach" % (T0 + 10000, T0 + 12000),
    "R^Aldric Vane^Stormreach^WARRIOR^60^Iron Wolves^Officer^0^%d^%d^2000^^" % (T0 + 10000, T0 + 12000),
]
CHAT = [
    "TALOD-CHAT^1",
    "X^3^%d^%d^1" % (T0 - 10000, T0 + 20000),
    "K^0^Guild Master",
    "K^1^Officer",
    "S^%d^%d" % (T0 - 1000, T0 + 8000),
    "S^%d^%d" % (T0 + 9000, T0 + 19000),
    "P^%d^Brenna Ashby^Stormreach" % T0,
    "P^%d^Aldric Vane^Stormreach" % (T0 + 3600),
    "C^%d^Brenna Ashby^Stormreach^hello [Thunder Hammer] all" % (T0 + 100),
    "C^%d^^^a line from a hidden sender" % (T0 + 200),
    "C^%d^Élise Moreau^Silver Hand^ça va" % (T0 + 9500),
    "H^%d^%d^2" % (T0, T0 + 3600),
    "M^%d^%d^promote^sys^Brenna Ashby^Stormreach^Aldric Vane^Stormreach^3^2" % (T0 + 1000, T0 + 1000),
    "M^%d^%d^join^log^Corwin^Stormreach^^^^" % (T0 + 5000, T0 + 9500),
    "M^%d^%d^motd^sys^^^Aldric Vane^Stormreach^^" % (T0 + 9500, T0 + 9500),
]


def build(body, crlf=False, after_end=""):
    lines = ["TALOD-SESSION^1"] + body
    crc = crc32_hex("".join(l + "\n" for l in lines).encode("utf-8"))
    lines.append("END^%d^%s" % (len(lines) - 1, crc))
    nl = "\r\n" if crlf else "\n"
    return (nl.join(lines) + nl + after_end).encode("utf-8")


def valid_att():
    return [G] + ATT1 + ATT2


def valid_both():
    return [G] + ATT1 + ATT2 + CHAT


def replace(body, prefix, new, nth=0):
    """Replace the nth line starting with prefix. Returns (body, 1-based bundle line number)."""
    out = list(body)
    hits = [i for i, l in enumerate(out) if l.startswith(prefix)]
    i = hits[nth]
    out[i] = new(out[i]) if callable(new) else new
    return out, i + 2


def field_set(i, v):
    def f(line):
        p = line.split("^")
        p[i] = v
        return "^".join(p)
    return f


def bitwise_crc(data):
    c = 0xFFFFFFFF
    for byte in data:
        c ^= byte
        for _ in range(8):
            c = (c >> 1) ^ (0xEDB88320 if c & 1 else 0)
    return "%08x" % (c ^ 0xFFFFFFFF)


def r_line_for(nm, i, note=""):
    return "R^%s^Stormreach^MAGE^60^Iron Wolves^Member^1^%d^%d^10^^%s" % (nm, T0 + 10000, T0 + 10100, note)


def letters(i):
    # A unique letters-only name from a number: "Ab" + base-26 suffix.
    s = ""
    while True:
        s = chr(97 + i % 26) + s
        i //= 26
        if i == 0:
            break
    return "Ra" + s


def self_test():
    failures = []

    def expect_ok(label, data):
        try:
            check_bytes(data)
        except Bad as e:
            failures.append("%s: expected OK, got %s" % (label, e))

    def expect_bad(label, data, reason, line=None):
        try:
            check_bytes(data)
        except Bad as e:
            if reason not in e.reason or (line is not None and e.line != line):
                failures.append("%s: expected line %s %r, got line %d %r" % (label, line, reason, e.line, e.reason))
            return
        failures.append("%s: expected refusal (%s), got OK" % (label, reason))

    # CRC-32 parameters.
    if crc32_hex(b"123456789") != "cbf43926":
        failures.append("crc32 check value")
    if bitwise_crc(b"123456789") != "cbf43926":
        failures.append("bitwise crc32 check value")

    # Valid bundles. The specs carry no sample bundles of their own yet (they ask TALOD for them).
    expect_ok("valid ATT only", build(valid_att()))
    expect_ok("valid ATT + CHAT", build(valid_both()))
    expect_ok("valid CHAT only", build([G] + CHAT))
    expect_ok("valid CRLF", build(valid_both(), crlf=True))
    expect_ok("valid blank lines after END", build(valid_att(), after_end="\n\n"))
    expect_ok("valid no LF after END", build(valid_att())[:-1])
    expect_ok("valid 200 R and 100 B", build([G] + ATT2 + [r_line_for(letters(i), i) for i in range(199)]
                                             + ["B^%s^Stormreach^" % letters(1000 + i) for i in range(100)]))
    expect_ok("valid 32 ATT blocks", build([G] + sum(([
        "TALOD-ATT^1",
        "E^e^%d^%d^^none^Aldric Vane^Stormreach" % (T0 + 100 * i, T0 + 100 * i + 50),
        "R^Aldric Vane^Stormreach^WARRIOR^60^^^0^%d^%d^50^^" % (T0 + 100 * i, T0 + 100 * i + 50),
    ] for i in range(32)), [])))
    nfd = unicodedata.normalize("NFD", "Élise Moreau")
    expect_ok("valid decomposed accent (NFC check)", build([G] + ATT2[:3] + [r_line_for(nfd, 0)]))
    expect_ok("valid touching spans", build([G] + CHAT[:4] + ["S^%d^%d" % (T0, T0 + 10), "S^%d^%d" % (T0 + 10, T0 + 20)]))

    # Encoding.
    expect_bad("BOM", b"\xef\xbb\xbf" + build(valid_att()), "byte order mark", 1)
    expect_bad("bad UTF-8", build(valid_att()).replace("Élise".encode("utf-8"), b"\xc3(lise"), "UTF-8", 8)
    b, ln = replace(valid_att(), "R^Corwin", lambda l: l.replace("^^0^", "^^0^", 1) + "|x")
    expect_bad("pipe", build(b), '"|"', ln)
    b, ln = replace(valid_att(), "R^Corwin", lambda l: l + "\tx")
    expect_bad("control character", build(b), "forbidden character U+0009", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(4, "Molten\x7fCore"))
    expect_bad("DEL", build(b), "forbidden character U+007F", ln)
    # D-162 #21 adds Default_Ignorable_Code_Point (034F, 115F, 1160, 180B, 3164, FE0F, FFA0, 1D173, E0100 are not Cf)
    # and every Zs other than U+0020 (00A0, 2000, 200A, 202F, 3000).
    for cp in (0x200B, 0x202E, 0xFEFF, 0x00AD, 0x2028, 0x2029, 0x034F, 0x115F, 0x1160, 0x180B, 0x3164, 0xFE0F, 0xFFA0,
               0x1D173, 0xE0100, 0x00A0, 0x2000, 0x200A, 0x202F, 0x3000):
        b, ln = replace(valid_att(), "R^Brenna", field_set(12, "came" + chr(cp) + "late"))
        expect_bad("forbidden U+%04X (D-162 #9)" % cp, build(b), "forbidden character U+%04X" % cp, ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(12, "x" * 450))
    expect_bad("line over 480 bytes", build(b), "over 480", ln)

    # TC10 D-1503: the event-party V line.
    def with_v(v, at=3):
        out = [G] + list(ATT1) + list(ATT2)
        out.insert(at, v)
        return out
    expect_ok("valid V line (D-1503)", build(with_v("V^event^%d" % (T0 + 300))))
    expect_ok("valid V at the start (D-1503)", build(with_v("V^event^%d" % T0)))
    expect_ok("valid V at the end (D-1503)", build(with_v("V^event^%d" % (T0 + 7200))))
    expect_bad("V kind (D-1503)", build(with_v("V^raid^%d" % T0)), "V kind", 5)
    expect_bad("V fields (D-1503)", build(with_v("V^event^%d^x" % T0)), "fields", 5)
    expect_bad("V before start (D-1503)", build(with_v("V^event^%d" % (T0 - 1))), "flaggedUnix <= endUnix", 5)
    expect_bad("V after end (D-1503)", build(with_v("V^event^%d" % (T0 + 7201))), "flaggedUnix <= endUnix", 5)
    b = with_v("V^event^%d" % T0)
    b.insert(4, "V^event^%d" % T0)
    expect_bad("two V lines (D-1503)", build(b), "unknown line type 'V'", 6)
    expect_bad("V after R (D-1503)", build(with_v("V^event^%d" % T0, 4)), "unknown line type 'V'", 6)

    # Line 1, G, structure.
    expect_bad("line 1", build(valid_att()).replace(b"TALOD-SESSION^1", b"TALOD-SESSION", 1), "line 1", 1)
    expect_bad("bundle version", build(valid_att()).replace(b"TALOD-SESSION^1", b"TALOD-SESSION^2", 1), "unsupported", 1)
    b, ln = replace(valid_att(), "G^", G + "^extra")
    expect_bad("G field count", build(b), "fields", ln)
    b, ln = replace(valid_att(), "G^", field_set(5, "0.36 beta"))
    expect_bad("G addonVersion", build(b), "addonVersion", ln)
    b, ln = replace(valid_att(), "G^", field_set(1, "x" * 33))
    expect_bad("G guild length", build(b), "guild", ln)
    b, ln = replace(valid_att(), "G^", field_set(1, ""))
    expect_bad("G guild empty (D-162 #10)", build(b), "guild is 0 characters", ln)
    b, ln = replace(valid_att(), "G^", field_set(2, " Stormreach"))
    expect_bad("G realm space", build(b), "leading or trailing", ln)
    b, ln = replace(valid_att(), "G^", field_set(2, ""))
    expect_bad("G realm empty", build(b), "1-32", ln)
    expect_bad("no G", build(valid_att()[1:]), "G line", 2)
    expect_bad("no block", build([G]), "no block", 3)
    b = valid_att()
    b.insert(1, "Q^1")
    expect_bad("unknown line between blocks", build(b), "expected TALOD-ATT^1", 3)
    b, ln = replace(valid_att(), "TALOD-ATT^1", "TALOD-ATT^2")
    expect_bad("ATT version", build(b), "unsupported block version", ln)
    # A blank line before END is an unknown line where it stands (bundle line = list index + 2).
    for label, base, at in (("between blocks", valid_att(), 1 + len(ATT1)), ("inside ATT", valid_att(), 3),
                            ("inside CHAT", valid_both(), len(valid_both()) - 2)):
        b = list(base)
        b.insert(at, "")
        expect_bad("blank line %s (D-162 #17)" % label, build(b), "unknown line type ''", at + 2)
    b = ["", G] + ATT2
    expect_bad("blank line 2 (D-162 #17)", build(b), "line 2 must be the G line", 2)
    b = [G] + CHAT + ATT2
    expect_bad("ATT after CHAT", build(b), "after the CHAT block", 2 + len(CHAT) + 1)
    b = [G] + CHAT + CHAT
    expect_bad("two CHAT blocks", build(b), "second CHAT", 2 + len(CHAT) + 1)
    expect_bad("33 ATT blocks", build([G] + sum(([
        "TALOD-ATT^1",
        "E^e^%d^%d^^none^Aldric Vane^Stormreach" % (T0 + 100 * i, T0 + 100 * i + 50),
        "R^Aldric Vane^Stormreach^WARRIOR^60^^^0^%d^%d^50^^" % (T0 + 100 * i, T0 + 100 * i + 50),
    ] for i in range(33)), [])), "more than 32 ATT", 2 + 32 * 3 + 1)
    b = [G] + ATT2 + ATT1
    expect_bad("ATT order", build(b), "ascending startUnix", 2 + len(ATT2) + 2)
    b = [G] + ATT2 + ATT2
    expect_bad("ATT equal start", build(b), "no two equal", 2 + len(ATT2) + 2)

    # D-162 #22: every unix value is at least 1704067200.
    low = 1704067200
    low_att = ["TALOD-ATT^1", "E^e^%d^%d^^none^Aldric Vane^Stormreach" % (low, low + 50),
               "R^Aldric Vane^Stormreach^WARRIOR^60^^^0^%d^%d^50^^" % (low, low + 50)]
    expect_ok("unix exactly 1704067200 (D-162 #22)", build([G] + low_att))
    b, ln = replace([G] + low_att, "E^", field_set(2, str(low - 1)))
    expect_bad("E startUnix 1704067199 (D-162 #22)", build(b), "startUnix 1704067199 is below 1704067200", ln)
    b, ln = replace([G] + low_att, "R^", field_set(8, str(low - 1)))
    expect_bad("R joinedUnix 1704067199 (D-162 #22)", build(b), "joinedUnix 1704067199 is below", ln)
    low_chat = ["TALOD-CHAT^1", "X^1^%d^%d^1" % (low, low + 7200), "S^%d^%d" % (low, low + 3600),
                "P^%d^Brenna Ashby^Stormreach" % low, "C^%d^^^hi" % low, "H^%d^%d^1" % (low, low + 3600),
                "M^%d^%d^motd^sys^^^^^^" % (low, low)]
    expect_ok("CHAT unix values exactly 1704067200 (D-162 #22)", build([G] + low_chat))
    for prefix, i, what in (("X^", 2, "fromUnix"), ("S^", 1, "S fromUnix"), ("P^", 1, "hourUnix"),
                            ("C^", 1, "unix"), ("H^", 1, "H fromUnix"), ("M^", 1, "loUnix")):
        b, ln = replace([G] + low_chat, prefix, field_set(i, str(low - 3600 if prefix == "P^" else low - 1)))
        expect_bad("%s below 1704067200 (D-162 #22)" % what, build(b), "%s %d is below" % (
            what, low - 3600 if prefix == "P^" else low - 1), ln)

    # E line.
    b, ln = replace(valid_att(), "TALOD-ATT^1", lambda l: l)
    b.pop(ln - 1)   # drop the E line after the first header
    expect_bad("missing E", build(b), "E line", ln + 1)
    b, ln = replace(valid_att(), "E^raid-1", field_set(1, ""))
    expect_bad("eventId empty", build(b), "eventId", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(1, "e" * 81))
    expect_bad("eventId long", build(b), "eventId", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(3, str(T0)))
    expect_bad("start not before end", build(b), "before endUnix", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(3, str(T0 + 86401)))
    expect_bad("span over a day", build(b), "over 86400", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(4, "z" * 65))
    expect_bad("zone long", build(b), "zone", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(5, "dungeon"))
    expect_bad("instanceType", build(b), "instanceType", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(6, "Brenna Ashby"))
    expect_bad("E exporter not G's", build(b), "not G's exporter", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(2, "0" + str(T0)))
    expect_bad("leading zero", build(b), "leading zeros", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(2, "-5"))
    expect_bad("signed number", build(b), "unsigned", ln)
    b, ln = replace(valid_att(), "E^raid-1", field_set(3, "17640072000"))
    expect_bad("11 digits", build(b), "digits", ln)

    # R lines.
    b, ln = replace(valid_att(), "R^Corwin", lambda l: l + "^")
    expect_bad("R field count", build(b), "fields", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "C"))
    expect_bad("name too short", build(b), "2-12", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "Corwinabcdefg"))
    expect_bad("name too long", build(b), "2-12", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "Co Rw In"))
    expect_bad("three parts", build(b), "more than two parts", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "Corwin  Hale"))
    expect_bad("double space", build(b), "stray space", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "Corwin-Hale"))
    expect_bad("non-letter in name", build(b), "not a letter", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "Cor\u02b7in"))
    expect_bad("modifier letter in name (D-162 #21)", build(b), "modifier letter U+02B7", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "Cor\u0334win"))
    expect_bad("lone combining mark in name (D-162 #21)", build(b), "not a letter", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "\u00c6lfric \u00de\u00f3rr"))
    expect_ok("letters from Lu and Ll outside ASCII (D-162 #21)", build(b))
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "Corwin " + "h" * 34))
    expect_bad("name over 40", build(b), "over 40", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(2, "Silver  Hand"))
    expect_bad("realm two spaces (D-162 #21)", build(b), "two spaces in a row", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(2, "Stormreach\u0301"))
    expect_bad("realm combining mark (D-162 #21)", build(b), "combining mark U+0301", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(2, "Argent Dawn's Watch"))
    expect_ok("realm one space and punctuation", build(b))
    b, ln = replace(valid_att(), "R^Corwin", field_set(2, "r" * 33))
    expect_bad("realm long", build(b), "1-32", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(3, "Mage"))
    expect_bad("CLASS case", build(b), "CLASS", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(4, "0"))
    expect_bad("level 0", build(b), "level", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(4, "100"))
    expect_bad("level 100", build(b), "level", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(6, "Member"))
    expect_bad("rank without guild", build(b), "rank must be empty", ln)
    b, ln = replace(valid_att(), "R^Brenna", field_set(6, "r" * 33))
    expect_bad("rank long", build(b), "rank", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(7, "9"))
    expect_bad("subgroup", build(b), "subgroup", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(8, str(T0 - 1)))
    expect_bad("joined before start", build(b), "startUnix <= joinedUnix", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(9, str(T0 + 7201)))
    expect_bad("left after end", build(b), "startUnix <= joinedUnix", ln)
    b, ln = replace(valid_att(), "R^Brenna", field_set(9, str(T0 + 500)))
    expect_bad("left before joined", build(b), "startUnix <= joinedUnix", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(10, "3601"))
    expect_bad("secondsPresent", build(b), "secondsPresent", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(11, "AFK"))
    expect_bad("unknown mark", build(b), "unknown mark", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(11, "LATE,BENCH"))
    expect_bad("mark order", build(b), "order", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(11, "LATE,LATE"))
    expect_bad("mark twice", build(b), "order", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(11, "LATE,"))
    expect_bad("mark trailing comma", build(b), "unknown mark", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(12, "n" * 81))
    expect_bad("note long", build(b), "note", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "Brenna Ashby"))
    expect_bad("two R lines", build(b), "two R lines", ln)
    b, ln = replace(valid_att(), "R^Corwin", field_set(1, "brenna ashby"))
    expect_bad("two R lines, case", build(b), "two R lines", ln)
    # D-162 #19: toLowerCase, not a full fold: "ß"/"ss" and "ﬀ"/"ff" are different characters.
    expect_ok("Straße and Strasse are two people (D-162 #19)",
              build([G] + ATT2 + [r_line_for("Straße", 0), r_line_for("Strasse", 1)]))
    expect_ok("ﬀ and ff realms differ (D-162 #19)",
              build([G] + ATT2 + ["B^Corwin^Eﬀendi^", "B^Corwin^Effendi^"]))
    b, ln = replace(valid_att(), "R^Aldric", field_set(1, "Aldrin Vane"))
    expect_bad("exporter has no R line", build(b), "exporter has no R line", ln - 1)
    b = [G] + ATT2[:2] + ["B^Dorrin Hale^Stormreach^"]
    expect_bad("block with no R", build(b), "no R line", 4)
    b = valid_att()
    i = b.index(ATT1[-1])
    b.insert(i + 1, ATT1[-2])
    expect_bad("R after B", build(b), "R line after a B", i + 3)
    b = [G] + ATT2 + [r_line_for(letters(i), i) for i in range(200)]
    expect_bad("201 R", build(b), "more than 200 R", 2 + len(ATT2) + 200)
    b = [G] + ATT2 + ["B^%s^Stormreach^" % letters(i) for i in range(101)]
    expect_bad("101 B", build(b), "more than 100 B", 2 + len(ATT2) + 101)
    wide = "R^%s Abcdefghijklmnopqrstuvwxyz^" + "W" * 32 + "^MAGE^60^" + "g" * 32 + "^" + "r" * 32 + \
        "^1^%d^%d^10^BENCH,LATE,EARLY^" % (T0 + 10000, T0 + 10100) + "n" * 80
    b = [G] + ATT2 + [wide % letters(i) for i in range(199)] + \
        ["B^%s Abcdefghijklmnopqrstuvwxyz^%s^%s" % (letters(1000 + i), "W" * 32, "n" * 80) for i in range(100)]
    expect_bad("block over 65536 bytes", build(b), "over 65536", None)
    b, ln = replace(valid_att(), "R^Corwin", lambda l: "Z" + l)
    expect_bad("unknown line in ATT", build(b), "unknown line type", ln)

    # B lines.
    b, ln = replace(valid_att(), "B^Dorrin", "B^Dorrin Hale^Stormreach")
    expect_bad("B field count", build(b), "fields", ln)
    b, ln = replace(valid_att(), "B^Dorrin", "B^Corwin^Stormreach^")
    expect_bad("R and B", build(b), "R line and a B line", ln)
    b = valid_att()
    i = b.index(ATT1[-1])
    b.insert(i + 1, ATT1[-1])
    expect_bad("two B lines", build(b), "two B lines", i + 3)
    b, ln = replace(valid_att(), "B^Dorrin", "B^^Stormreach^x")
    expect_bad("B name empty", build(b), "both be filled", ln)

    # CHAT block.
    both = valid_both()
    b, ln = replace(both, "X^", field_set(2, str(T0 + 20000)))
    expect_bad("X from not before to", build(b), "before toUnix", ln)
    b, ln = replace(both, "X^", field_set(2, str(T0 + 20001)))
    expect_bad("X from after to", build(b), "before toUnix", ln)
    # D-162 #24 (D-172): a window of any length passes; the spans show what was recorded.
    day = 86400
    wfrom = 1704067200 + day
    wide = ["TALOD-CHAT^1", "X^1^%d^%d^1" % (wfrom, wfrom + 20 * day),
            "S^%d^%d" % (wfrom + 5 * day, wfrom + 5 * day + 7200)]
    expect_ok("X window of 20 days with a 2-hour span (D-162 #24)", build([G] + wide))
    b, ln = replace(both, "X^", field_set(4, "v1"))
    expect_bad("stripVersion", build(b), "stripVersion", ln)
    # D-162 #22: seq and stripVersion are at most 2147483647.
    b, ln = replace(both, "X^", lambda l: field_set(1, "2147483647")(field_set(4, "2147483647")(l)))
    expect_ok("X seq and stripVersion exactly 2147483647 (D-162 #22)", build(b))
    b, ln = replace(both, "X^", field_set(1, "2147483648"))
    expect_bad("X seq 2147483648 (D-162 #22)", build(b), "seq 2147483648 is above", ln)
    b, ln = replace(both, "X^", field_set(4, "2147483648"))
    expect_bad("X stripVersion 2147483648 (D-162 #22)", build(b), "stripVersion 2147483648 is above", ln)
    b, ln = replace(both, "TALOD-CHAT^1", lambda l: l)
    b.pop(ln - 1)
    expect_bad("missing X", build(b), "X line", ln + 1)
    b, ln = replace(both, "K^1", field_set(1, "10"))
    expect_bad("K rankIndex", build(b), "rankIndex", ln)
    b, ln = replace(both, "K^1", field_set(1, "0"))
    expect_bad("K rankIndex twice (D-162 #13)", build(b), "appears twice", ln)
    b, ln = replace(both, "K^0", field_set(1, "2"))
    expect_bad("K sort key rankIndex (D-162 #3)", build(b), "ascending by rankIndex", ln + 1)
    b, ln = replace(both, "K^1", field_set(2, "r" * 33))
    expect_bad("K rankName over 32 (D-162 #13)", build(b), "rankName", ln)
    b, ln = replace(both, "K^1", field_set(2, ""))
    expect_ok("K rankName empty", build(b))
    b, ln = replace(both, "S^", field_set(2, str(T0 - 1000)))
    expect_bad("S empty span", build(b), "S fromUnix", ln)
    b, ln = replace(both, "S^", field_set(1, str(T0 + 7000)), 1)
    expect_bad("S overlap", build(b), "not overlap", ln)
    b, ln = replace(both, "S^", field_set(1, str(T0 - 10001)))
    expect_bad("S before X from (D-162 #14)", build(b), "not inside the X window", ln)
    b, ln = replace(both, "S^", field_set(2, str(T0 + 20001)), 1)
    expect_bad("S after X to (D-162 #14)", build(b), "not inside the X window", ln)
    edges = [G] + CHAT[:4] + ["S^%d^%d" % (T0 - 10000, T0 - 9000), "S^%d^%d" % (T0 + 19000, T0 + 20000)]
    expect_ok("S spans on the X edges (D-162 #14)", build(edges))
    sb = [G] + CHAT[:4] + ["S^%d^%d" % (T0 + 100, T0 + 200), "S^%d^%d" % (T0, T0 + 50)]
    expect_bad("S sort key fromUnix (D-162 #3)", build(sb), "sorted", 8)
    b, ln = replace(both, "P^", field_set(1, str(T0 + 1)))
    expect_bad("P hour", build(b), "multiple of 3600", ln)
    b = [G] + CHAT[:5] + ["P^%d^Brenna Ashby^Stormreach" % (T0 + 36000)]
    expect_bad("P outside spans", build(b), "does not lie in any S span", 8)
    b, ln = replace(both, "P^", field_set(2, ""))
    expect_bad("P name empty", build(b), "both be filled", ln)
    b, ln = replace(both, "C^", field_set(1, str(T0 + 8500)))
    expect_bad("C outside spans", build(b), "does not lie in any S span", ln)
    # D-162 #18: S is closed [from, to]; a C row needs from <= unix <= to.
    b, ln = replace(both, "C^", field_set(1, str(T0 + 8000)), 1)
    expect_ok("C exactly at a span's end (D-162 #18)", build(b))
    b, ln = replace(both, "C^", field_set(1, str(T0 + 8001)), 1)
    expect_bad("C one second after a span's end (D-162 #18)", build(b), "does not lie in any S span", ln)
    b, ln = replace(both, "C^", field_set(4, ""))
    expect_bad("C empty text", build(b), "text", ln)
    b, ln = replace(both, "C^", field_set(4, "t" * 256))
    expect_bad("C text over 255", build(b), "text", ln)
    b, ln = replace(both, "C^", field_set(3, ""), 0)
    expect_bad("C half-hidden sender", build(b), "both be filled", ln)
    b, ln = replace(both, "C^", field_set(1, str(T0 + 50)), 1)
    expect_bad("C sort key unix (D-162 #3)", build(b), "ascending by unix", ln)
    b, ln = replace(both, "P^", field_set(1, str(T0 - 3600)), 1)
    expect_bad("P sort key hourUnix (D-162 #3)", build(b), "ascending by hourUnix", ln)
    b, ln = replace(both, "H^", lambda l: l + "\n" + "H^%d^%d^1" % (T0 - 1000, T0))
    b = "\n".join(b).split("\n")
    expect_bad("H sort key fromUnix (D-162 #3)", build(b), "ascending by fromUnix", ln + 1)
    b, ln = replace(both, "M^", field_set(1, str(T0 + 900)), 1)
    b, ln = replace(b, "M^", field_set(2, str(T0 + 900)), 1)
    expect_bad("M sort key loUnix (D-162 #3)", build(b), "ascending by loUnix", ln)
    b, ln = replace(both, "H^", field_set(3, "0"))
    expect_bad("H count 0", build(b), "count", ln)
    b, ln = replace(both, "H^", field_set(2, str(T0)))
    expect_bad("H empty bucket", build(b), "H fromUnix", ln)
    b, ln = replace(both, "H^", lambda l: "H^%d^%d^1" % (T0 + 8000, T0 + 9000))
    expect_ok("H touching span ends overlaps", build(b))
    b, ln = replace(both, "H^", lambda l: "H^%d^%d^1" % (T0 + 8001, T0 + 9000))
    expect_bad("H outside spans (D-162 #14)", build(b), "does not overlap any S span", ln)
    # D-162 #20: X toUnix is T0 + 20000.
    # The second span is stretched to X toUnix; an H row that starts at a span's end overlaps it (D-162 #18).
    wide_s, _ = replace(both, "S^", "S^%d^%d" % (T0 + 9000, T0 + 20000), 1)
    b, ln = replace(wide_s, "H^", lambda l: l + "\n" + "H^%d^%d^1" % (T0 + 20000, T0 + 23600))
    b = "\n".join(b).split("\n")
    expect_ok("H toUnix exactly X toUnix + 3600 (D-162 #20)", build(b))
    b, ln = replace(wide_s, "H^", lambda l: l + "\n" + "H^%d^%d^1" % (T0 + 20001, T0 + 23601))
    b = "\n".join(b).split("\n")
    expect_bad("H toUnix past X toUnix + 3600 (D-162 #20)", build(b), "past X toUnix + 3600", ln + 1)
    # D-162 #22: H length and count.
    b, ln = replace(both, "H^", lambda l: "H^%d^%d^100000" % (T0, T0 + 3600))
    expect_ok("H length exactly 3600, count exactly 100000 (D-162 #22)", build(b))
    b, ln = replace(both, "H^", lambda l: "H^%d^%d^1" % (T0, T0 + 3601))
    expect_bad("H length 3601 (D-162 #22)", build(b), "over 3600", ln)
    b, ln = replace(both, "H^", field_set(3, "100001"))
    expect_bad("H count 100001 (D-162 #22)", build(b), "count 100001 is above 100000", ln)
    b, ln = replace(both, "M^", field_set(3, "ban"))
    expect_bad("M kind", build(b), "M kind", ln)
    b, ln = replace(both, "M^", field_set(4, "chat"))
    expect_bad("M src", build(b), "M src", ln)
    b, ln = replace(both, "M^", field_set(1, str(T0 + 1001)))
    expect_bad("M lo after hi", build(b), "loUnix", ln)
    b, ln = replace(both, "M^", field_set(2, str(T0 + 20000)), 2)
    expect_ok("M hiUnix exactly X toUnix (D-162 #20)", build(b))
    b, ln = replace(both, "M^", field_set(2, str(T0 + 20001)), 2)
    expect_bad("M hiUnix past X toUnix (D-162 #20)", build(b), "past X toUnix", ln)
    b, ln = replace(both, "M^", field_set(5, "Corwin"), 2)
    expect_bad("M motd with subject", build(b), "subject must be empty", ln)
    b, ln = replace(both, "M^", lambda l: field_set(3, "rankperm")(field_set(5, "")(field_set(6, "")(l))), 2)
    expect_ok("M rankperm without subject", build(b))
    b, ln = replace(both, "M^", field_set(3, "rankperm"), 0)
    expect_bad("M rankperm with subject (D-162 #15)", build(b), "subject must be empty for rankperm", ln)
    for kind in ("join", "leave", "kick", "promote", "demote"):
        b, ln = replace(both, "M^", lambda l: field_set(3, kind)(field_set(5, "")(field_set(6, "")(l))), 1)
        expect_bad("M %s without subject (D-162 #15)" % kind, build(b), "M subject name and realm are empty", ln)
    b, ln = replace(both, "M^", field_set(9, "10"))
    expect_bad("M rank 10", build(b), "oldRank", ln)
    b, ln = replace(both, "M^", field_set(8, ""))
    expect_bad("M actor half", build(b), "both be filled", ln)
    b, ln = replace(both, "M^", lambda l: field_set(1, str(T0 + 8200))(field_set(2, str(T0 + 8300))(l)))
    expect_bad("M outside spans", build(b), "does not lie in any S span", ln)
    # D-162 #18: the M window [lo, hi] is closed; touching a span at one instant is an overlap.
    b, ln = replace(both, "M^", lambda l: field_set(1, str(T0 + 8000))(field_set(2, str(T0 + 8500))(l)), 1)
    expect_ok("M window touching a span's end (D-162 #18)", build(b))
    b, ln = replace(both, "M^", lambda l: field_set(1, str(T0 + 8500))(field_set(2, str(T0 + 9000))(l)), 1)
    expect_ok("M window touching a span's start (D-162 #18)", build(b))
    b, ln = replace(both, "M^", lambda l: field_set(1, str(T0 + 8001))(field_set(2, str(T0 + 8999))(l)), 1)
    expect_bad("M window between spans (D-162 #18)", build(b), "does not lie in any S span", ln)
    b = list(both)
    i = b.index(CHAT[2])
    b.insert(len(b), CHAT[2])
    expect_bad("K after M", build(b), "out of order", len(b) + 1)
    b, ln = replace(both, "H^", lambda l: "Y" + l)
    expect_bad("unknown line in CHAT", build(b), "unknown line type", ln)
    many = [G] + CHAT[:4] + ["S^%d^%d" % (T0, T0 + 3600)] + \
        ["P^%d^Brenna Ashby^Stormreach" % T0 for i in range(20000)]
    expect_bad("20001 chat rows", build(many), "more than 20000 chat rows", 2 + 2 + 20000 + 1)
    big = [G] + CHAT[:5] + ["C^%d^Brenna Ashby^Stormreach^%s" % (T0, "t" * 240) for _ in range(3000)]
    expect_bad("bundle over 768 KiB", build(big), "over 786432", None)

    # END.
    good = build(valid_both())
    end_line = len(valid_both()) + 2
    text_ = good.decode("utf-8")
    head, tail = text_.rsplit("END^", 1)
    rc, crc = tail.strip("\n").split("^")
    expect_bad("END missing", head.encode("utf-8"), "END line missing", end_line)
    expect_bad("END rowCount wrong", (head + "END^%d^%s\n" % (int(rc) + 1, crc)).encode("utf-8"), "rowCount says", end_line)
    expect_bad("END rowCount over 40000", (head + "END^40001^%s\n" % crc).encode("utf-8"), "above 40000", end_line)
    expect_bad("END crc wrong", (head + "END^%s^%08x\n" % (rc, (int(crc, 16) ^ 1))).encode("utf-8"), "crc32 says", end_line)
    expect_bad("END crc upper case", (head + "END^%s^%s\n" % (rc, crc.upper())).encode("utf-8"), "lower-case", end_line)
    expect_bad("END field count", (head + "END^%s^%s^x\n" % (rc, crc)).encode("utf-8"), "fields", end_line)
    expect_bad("text after END", good + b"more\n", "text after END", end_line + 1)
    expect_bad("damaged body", good.replace(b"hello", b"hellO"), "crc32 says", end_line)
    cut = good.decode("utf-8").split("\n")
    expect_bad("cut short", "\n".join(cut[:12]).encode("utf-8"), "END line missing", 13)

    # ROSTER v1 (D-1521): accepted where it stands, and each of its rules.
    roster = ["TALOD-ROSTER^1", "Y^%d^3^1^0" % (T0 + 19000), "K^0^Guild Master", "K^1^Officer",
              "N^Aldric Vane^Stormreach^WARRIOR^60^1^1^^AFK^Ironforge^main tank^loot council",
              "N^Brenna Ashby^Stormreach^PRIEST^60^4^0^%d^^Stormwind City^^" % (T0 + 100),
              "N^Élise Moreau^Silver Hand^ROGUE^60^4^0^^^^^"]
    with_roster = [G] + ATT1 + ATT2 + roster + CHAT
    expect_ok("roster between ATT and CHAT", build(with_roster))
    expect_ok("roster alone", build([G] + roster))
    rl = len([G] + ATT1 + ATT2) + 2       # the bundle line of TALOD-ROSTER^1

    def rost(i, v):
        b = list(with_roster)
        b[rl - 2 + i] = v
        return build(b)
    expect_bad("roster after chat", build([G] + CHAT + roster), "ROSTER block after the CHAT", len(CHAT) + 3)
    expect_bad("att after roster", build([G] + roster + ATT1), "ATT block after the ROSTER", len(roster) + 3)
    expect_bad("second roster", build([G] + roster + roster), "second ROSTER", len(roster) + 3)
    expect_bad("Y count high", rost(1, "Y^%d^4^1^0" % (T0 + 19000)), "Y says 4", rl + 1)
    expect_bad("Y fields", rost(1, "Y^%d^3^1" % (T0 + 19000)), "Y line has 4 fields", rl + 1)
    expect_bad("Y skipped", rost(1, "Y^%d^3^1^1001" % (T0 + 19000)), "skipped", rl + 1)
    expect_bad("K order", rost(3, "K^0^Officer"), "ascending", rl + 3)
    expect_bad("N level", rost(4, "N^Aldric Vane^Stormreach^WARRIOR^0^1^1^^^^^"), "level", rl + 4)
    expect_bad("N online + last", rost(4, "N^Aldric Vane^Stormreach^WARRIOR^60^1^1^%d^^^^" % T0), "lastOnlineUnix",
               rl + 4)
    expect_bad("N last after read", rost(5, "N^Brenna Ashby^Stormreach^PRIEST^60^4^0^%d^^^^" % (T0 + 19001)),
               "after the Y readUnix", rl + 5)
    expect_bad("N status offline", rost(5, "N^Brenna Ashby^Stormreach^PRIEST^60^4^0^^DND^^^"), "status", rl + 5)
    expect_bad("N twice", rost(6, "N^aldric vane^stormreach^ROGUE^60^4^0^^^^^"), "listed twice", rl + 6)
    expect_bad("N officer note unread", rost(1, "Y^%d^3^0^0" % (T0 + 19000)), "officer note", rl + 4)
    expect_bad("no exporter", rost(4, "N^Corwin^Stormreach^MAGE^58^1^1^^^^^"), "no N line", rl + 1)
    bdr = check_bytes(build(with_roster))
    if len(bdr.roster["members"]) != 3 or bdr.roster["skipped"] != 0:
        failures.append("roster members / skipped read back")
    if [p for p, _ in receipt_codes(bdr)] != list(RECEIPT_PARTS):
        failures.append("receipt parts list")

    # BANK v1 (D-2100): between ROSTER and CHAT, and each of its rules.
    bank = ["TALOD-BANK^1", "V^3", "D^%d^H^W^Brenna Ashby^Stormreach^1500000^^" % (T0 + 50),
            "D^%d^E^M^Élise Moreau^Silver Hand^^2589^20" % (T0 + 50), "D^%d^E^T^Aldric Vane^Stormreach^7^^" % (T0 + 90)]
    expect_ok("bank between ROSTER and CHAT", build([G] + ATT1 + roster + bank + CHAT))
    expect_ok("bank alone", build([G] + bank))
    bl = len([G] + roster) + 2            # the bundle line of TALOD-BANK^1

    def bk(i, v):
        b = list(bank)
        b[i] = v
        return build([G] + roster + b)

    expect_bad("bank before roster", build([G] + bank + roster), "after the BANK block", 8)
    expect_bad("ATT after bank", build([G] + bank + ATT1), "ATT block after the BANK", 8)
    expect_bad("bank after chat", build([G] + CHAT + bank), "after the CHAT block", len([G] + CHAT) + 2)
    expect_bad("second bank", build([G] + bank + bank), "second BANK", 8)
    expect_bad("V count", bk(1, "V^2"), "V says 2", bl + 1)
    expect_bad("V zero", bk(1, "V^0"), "gifts", bl + 1)
    expect_bad("D order", bk(4, "D^%d^E^T^Aldric Vane^Stormreach^7^^" % (T0 + 10)), "must not go down", bl + 4)
    expect_bad("D W exact", bk(2, "D^%d^E^W^Brenna Ashby^Stormreach^1^^" % (T0 + 50)), "precision", bl + 2)
    expect_bad("D M hour", bk(3, "D^%d^H^M^Élise Moreau^Silver Hand^^2589^20" % (T0 + 50)), "precision", bl + 3)
    expect_bad("D route", bk(2, "D^%d^H^X^Brenna Ashby^Stormreach^1^^" % (T0 + 50)), "route", bl + 2)
    expect_bad("D both", bk(2, "D^%d^H^W^Brenna Ashby^Stormreach^1^5^1" % (T0 + 50)), "not both", bl + 2)
    expect_bad("D neither", bk(2, "D^%d^H^W^Brenna Ashby^Stormreach^^5^" % (T0 + 50)), "itemId and count", bl + 2)
    expect_bad("D copper 0", bk(2, "D^%d^H^W^Brenna Ashby^Stormreach^0^^" % (T0 + 50)), "copper", bl + 2)
    expect_bad("D count over", bk(3, "D^%d^E^M^Élise Moreau^Silver Hand^^2589^10001" % (T0 + 50)), "count", bl + 3)
    expect_bad("D fields", bk(4, "D^%d^E^T^Aldric Vane^Stormreach^7^" % (T0 + 90)), "fields", bl + 4)
    expect_bad("D before 2024", bk(2, "D^1700000000^H^W^Brenna Ashby^Stormreach^1^^"), "unix", bl + 2)
    expect_bad("other line in bank", bk(4, "N^Aldric Vane^Stormreach^WARRIOR^60^1^1^^^^^"), "only D lines", bl + 4)
    bdb = check_bytes(build([G] + bank))
    if [g.get("copper") for g in bdb.bank["gifts"]] != [1500000, None, 7] or bdb.bank["gifts"][1]["count"] != 20:
        failures.append("bank gifts read back")

    # TRACK v1 (D-2401): between BANK and CHAT, and each of its rules.
    track = ["TALOD-TRACK^1", "V^2^0", "T^%d^40^2" % (T0 + 100), "P^Aldric Vane^Stormreach^WARRIOR^60^Orgrimmar",
             "P^Élise Moreau^Silver Hand^MAGE^34^", "T^%d^40^1" % (T0 + 700), "P^Aldric Vane^Stormreach^WARRIOR^60^Ragefire Chasm"]
    expect_ok("track between BANK and CHAT", build([G] + ATT1 + roster + bank + track + CHAT))
    expect_ok("track alone", build([G] + track))
    tl = len([G] + roster) + 2            # the bundle line of TALOD-TRACK^1

    def tk(i, v):
        t = list(track)
        if v is None:
            del t[i]
        else:
            t[i] = v
        return build([G] + roster + t)

    expect_bad("track before bank", build([G] + track + bank), "after the TRACK block", 10)
    expect_bad("track after chat", build([G] + CHAT + track), "after the CHAT block", len([G] + CHAT) + 2)
    expect_bad("second track", build([G] + track + track), "second TRACK", 10)
    expect_bad("track V count", tk(1, "V^3^0"), "V says 3", tl + 1)
    expect_bad("track V fields", tk(1, "V^2"), "fields", tl + 1)
    expect_bad("track V zero", tk(1, "V^0^0"), "reads", tl + 1)
    expect_bad("track dense", tk(5, "T^%d^40^1" % (T0 + 399)), "track-dense", tl + 5)
    expect_bad("track online count", tk(2, "T^%d^40^3" % (T0 + 100)), "T says 3 online", tl + 2)
    expect_bad("track online over members", tk(2, "T^%d^1^2" % (T0 + 100)), "online", tl + 2)
    expect_bad("track self", tk(3, "P^Brenna Ashby^Stormreach^PRIEST^60^Orgrimmar"), "track-self", tl + 2)
    expect_bad("track twice", tk(4, "P^ALDRIC VANE^Stormreach^WARRIOR^60^"), "twice", tl + 4)
    expect_bad("track class", tk(4, "P^Élise Moreau^Silver Hand^Mage^34^"), "CLASS", tl + 4)
    expect_bad("track level", tk(4, "P^Élise Moreau^Silver Hand^MAGE^100^"), "level", tl + 4)
    expect_bad("track zone", tk(4, "P^Élise Moreau^Silver Hand^MAGE^34^" + "z" * 65), "zone", tl + 4)
    expect_bad("track P first", tk(2, "P^Brenna Ashby^Stormreach^PRIEST^60^"), "before the first T", tl + 2)
    expect_bad("track other line", tk(4, "D^%d^E^T^Aldric Vane^Stormreach^7^^" % T0), "only T and P", tl + 4)
    bdt = check_bytes(build([G] + track))
    if [len(r["seen"]) for r in bdt.track["reads"]] != [2, 1] or bdt.track["reads"][1]["seen"][0]["zone"] != "Ragefire Chasm":
        failures.append("track reads read back")
    if len(RECEIPT_PARTS) != 31 or RECEIPT_PARTS[:15] != ("A", "C", "AC", "R", "AR", "CR", "ACR", "B", "AB", "CB", "ACB",
                                                         "RB", "ARB", "CRB", "ACRB") or RECEIPT_PARTS[-1] != "ACRBT":
        failures.append("receipt parts: 31 in bit order, the first fifteen as before T")

    # Receipt: zlib against an independent bitwise CRC, and the string's shape.
    bd = check_bytes(good)
    codes = dict(receipt_codes(bd))
    for parts in RECEIPT_PARTS:
        s = "TIS-RCPT^2^%s^%d^%d^%s" % (bd.crc, T0 + 20000, bd.row_count, parts)
        want = bitwise_crc(s.encode("utf-8"))
        if codes[parts] != want[:4] + "-" + want[4:]:
            failures.append("receipt %s: %s != %s" % (parts, codes[parts], want))
    bd2 = check_bytes(build(valid_att()))
    s = "TIS-RCPT^2^%s^0^%d^A" % (bd2.crc, bd2.row_count)
    want = bitwise_crc(s.encode("utf-8"))
    if dict(receipt_codes(bd2))["A"] != want[:4] + "-" + want[4:]:
        failures.append("receipt without CHAT uses toUnix 0")
    if dict(receipt_codes(bd2, 123))["C"] != (lambda w: w[:4] + "-" + w[4:])(
            bitwise_crc(("TIS-RCPT^2^%s^123^%d^C" % (bd2.crc, bd2.row_count)).encode("utf-8"))):
        failures.append("receipt toUnix override")

    for f in failures:
        print("FAIL", f)
    if failures:
        print("self-test: %d failed" % len(failures))
        return 1
    print("self-test: OK")
    return 0


def main(argv):
    if len(argv) == 2 and argv[1] == "--self-test":
        return self_test()
    if len(argv) == 3 and argv[1] == "check":
        try:
            check_file(argv[2])
        except Bad as e:
            print("BAD line %d: %s" % (e.line, e.reason))
            return 1
        except OSError as e:
            print("BAD cannot read %s: %s" % (argv[2], e.strerror))
            return 1
        print("OK")
        return 0
    if len(argv) in (3, 4) and argv[1] == "receipt":
        to_unix = None
        if len(argv) == 4:
            if not NUM_RE.match(argv[3]) or len(argv[3]) > MAX_DIGITS:
                print("toUnix must be an unsigned decimal number")
                return 1
            to_unix = int(argv[3])
        try:
            bd = check_file(argv[2])
        except Bad as e:
            print("BAD line %d: %s (no receipt for a refused bundle)" % (e.line, e.reason))
            return 1
        except OSError as e:
            print("BAD cannot read %s: %s" % (argv[2], e.strerror))
            return 1
        for parts, code in receipt_codes(bd, to_unix):
            print("%-2s %s" % (parts, code))
        return 0
    print(__doc__.strip())
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
