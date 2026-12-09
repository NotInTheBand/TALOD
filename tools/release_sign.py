"""Signs release notes so every copy of the addon can tell a real release from a fake.

A copy that hears "version X is out" on the version channel checks the note's
signature against the public key in Release.lua (Signature.lua). Only the
private key can make a signature, and it never leaves this machine.

    python tools/release_sign.py keygen    # once: new key pair; public half into Release.lua
    python tools/release_sign.py sign-package   # BY HAND ONLY (SIGN_RELEASE.cmd): sign the built zip for upload
    python tools/release_sign.py verify [zip]   # check a signed zip (default: this version's) as the addon would
    python tools/release_sign.py guard     # scan the repository for the private key (also --staged, --push)
    python tools/release_sign.py install-hooks   # git pre-commit / commit-msg / pre-push hooks (with the guard)

The private key: the file named by the environment variable <NAME>_SIGNING_KEY,
else ~/.<name>/<NAME>_PRIVATE_SIGNING_KEY.json. It must stay outside the game
folder (the tool refuses a path inside it) and never be committed, packed or
uploaded: .gitignore, .gitattributes and .pkgmeta name its patterns, the git
hooks refuse a commit or push that carries it, and build_release.py refuses a
package with it. The guard finds it by file name, by the marker inside it and
by its numbers, so a renamed copy is caught too.

The guard never opens the private key and stores nothing about it. It
recognizes the key's numbers from the public key alone: a number is one of
the key's primes when it divides n, and is the private exponent d when it
undoes a test encryption with n. Numbers wrapped over lines, padded, spaced,
quoted or prefixed are joined first. The public key is pinned in
.git/<name>-public-keys.txt on the first run (public data, only ever added
to), so rewriting Release.lua can't blind the guard: a key line that is not
pinned, or one that goes away, is refused unless <NAME>_ALLOW_KEY_CHANGE=1
(then the new key is pinned too). With no public key anywhere, every check
is refused. Needs Python 3.11 or newer. The pin is trusted on first use: if it is deleted or lost, it is
seeded again from HEAD, so a key swapped in with the hooks bypassed would
then be the one pinned. Keep the pin file, and keep an old key pinned after
a rotation (the guard only ever adds to it).

Back it up: lose it and copies already installed can never trust a newer
release; leak it and anyone can make them show the update window (nothing
worse: the window's download link is built into the addon, never taken from
the note).

Nothing signs automatically. build_release.py builds an unsigned zip (test
builds as often as needed); the developer signs by hand, only a version being
uploaded, with SIGN_RELEASE.cmd (= "sign-package": needs a keyboard and the
version typed back) -> dist/<NAME>-<version>-signed.zip, the one to upload.
The repository's Release.lua is never signed: it is the live install, and a
signed note there would announce the version before the upload is approved.
"""
import base64
import datetime
import json
import math
import os
import pathlib
import posixpath
import re
import secrets
import sys

if sys.version_info < (3, 11):      # the key guard's patterns need possessive quantifiers
    sys.exit(f"tools/release_sign.py needs Python 3.11 or newer (this is {sys.version.split()[0]}); "
             "until then every commit, push and build that runs the key guard is refused")

ROOT = pathlib.Path(__file__).resolve().parent.parent
RELEASE = ROOT / "Release.lua"
KEY_BYTES = 128          # 1024-bit key: the signature (base64, 172 chars) fits one addon message
E = 65537
LIMB = 24                # Signature.lua's limb width


def name():
    m = re.search(r'^ns\.NAME\s*=\s*"(\w+)"', (ROOT / "Brand.lua").read_text(encoding="utf-8"), re.M)
    return m.group(1)


def key_file_name():
    return "_".join([name().upper(), "PRIVATE", "SIGNING", "KEY"]) + ".json"


def key_path():
    env = os.environ.get(name().upper() + "_SIGNING_KEY")
    path = pathlib.Path(env) if env else pathlib.Path.home() / ("." + name().lower()) / key_file_name()
    # Never inside the repository, nor inside the game folder when the repository sits in one
    # (<game>/<client>/Interface/AddOns/<addon>: AddOns, WTF backups, synced folders).
    full, guarded = path.resolve(), [ROOT]
    if ROOT.parent.name.lower() == "addons" and ROOT.parent.parent.name.lower() == "interface":
        guarded.append(ROOT.parents[3])
    for folder in guarded:
        if full == folder or folder in full.parents:
            sys.exit(f"the signing key must live outside {folder}, not at {path}")
    return path


# --- Guard: the private key never leaves this machine ---------------------
# Built from pieces so this file never contains the marker itself.
def marker():
    return "-".join([name(), "PRIVATE", "SIGNING", "KEY"])


def old_fingerprint_marker():
    """The marker of a key fingerprint file from an earlier, withdrawn design: such a file is as sensitive
    as the key, so the guard refuses it like one. Nothing reads or trusts it."""
    return "-".join([name(), "KEY", "FINGER" + "PRINT"])


KEY_NAME = re.compile(r"signing.?key|release.?key|key.?finger.?print|\.pem$|\.key$|\.p12$|\.pfx$|id_rsa", re.I)
# A big secret number in a field named d / p / q (how keys are written down).
KEY_FIELD = re.compile(r"""["']?\b(d|p|q)\b["']?\s*[:=]\s*["']?(\d{120,}|[0-9a-fA-F]{120,})""")


# --- Recognizing the key's numbers from the public key alone -----------------
# Candidates: runs of hex digits (decimal is a subset), joined across separators (line breaks, spaces,
# padding, quotes, commas, "+", "&", "_", "..", "\n", a backslash before a line break) so a wrapped,
# padded, spaced, quoted or continued number is whole again. Separator runs are matched possessively and
# the prefix-stripped copy is built in one buffer, so long blank runs cost no extra memory.
# Every file is read twice: as it is, and with each line's prefix (indent, "-- ", "# ", "//", "> ", "- ",
# "12: ", ...) dropped. A candidate x is:
#   p or q   when 1 < x < n and n % x == 0 (exact; microseconds);
#   d        when x e is within k * 2^(bits/2 + 24) of k n for some 1 <= k < e (true of every d: x e - 1 = k phi,
#            and n - phi < 2^(bits/2 + 2)), and then exactly when (b^e)^x = b mod n for b = 2 and 3.
# The public keys come from a pinned list in .git (public data, only ever added to) plus Release.lua in
# the working tree, the index and HEAD (and, on a push, every pushed commit). A key line that is not
# pinned, or a key line that goes away, is refused unless <NAME>_ALLOW_KEY_CHANGE=1; so editing or
# rewriting Release.lua can't blind the guard. The private key is never opened.
SEGMENT = re.compile(rb"[0-9A-Fa-f]+")
SEPARATOR = re.compile(rb"(?:[\s\"'`,+&_]|\\[nrt]|\\\r?\n|\.\.)++")
LINE_PREFIX = re.compile(rb"^[ \t]*(?:\d{1,6}[ \t]*[.:|)\]][ \t]*)?(?:[-#/;>*|!%]+[ \t]*)*", re.M)
KEY_LINE_N = re.compile(r'^\s*ns\.RELEASE_KEY\s*=\s*\{\s*bytes\s*=\s*\d+\s*,\s*n\s*=\s*"(\w+)"', re.M)


def strip_prefixes(data):
    """data with every line's prefix dropped, or None when no line has one. One buffer, no per-line pieces."""
    out, last = None, 0
    for m in LINE_PREFIX.finditer(data):
        s, e = m.span()
        if e == s:
            continue
        if out is None:
            out = bytearray()
        out += data[last:s]
        last = e
    if out is None:
        return None
    out += data[last:]
    return bytes(out)


class KeyMatcher:
    """Recognizes the private key in a file's bytes: its marker, plus its numbers, from the public keys
    alone (nothing private is read)."""

    def __init__(self, raw=(), ns=(), e=E):
        self.raw = [r for r in raw if r]
        self.e = e
        self.exact_tests = 0
        self.unusable = None      # why the key can't be checked at all (then every scan is refused)
        self.keys, sizes = [], set()
        for n in dict.fromkeys(x for x in ns if x):
            hx, dc = len(f"{n:x}"), len(str(n))
            k = {"n": n, "slack": 1 << (n.bit_length() // 2 + 24), "probes": [(b, pow(b, e, n)) for b in (2, 3)],
                 # d > phi / e, so it is at most 5 decimal / 4 hex digits shorter than n
                 "d_hex": set(range(hx - 4, hx + 1)), "d_dec": set(range(dc - 5, dc + 1)),
                 "f_hex": set(range(hx // 2 - 1, hx // 2 + 2)), "f_dec": set(range(dc // 2 - 1, dc // 2 + 3))}
            self.keys.append(k)
            sizes |= k["d_hex"] | k["d_dec"] | k["f_hex"] | k["f_dec"]
        self.n = self.keys[0]["n"] if self.keys else None
        self.sizes = sorted(sizes)
        if sizes:
            self.lo, self.hi = min(sizes), max(sizes)

    def is_key_number(self, text):
        """True when this run of digits is p, q or d of a key behind one of the public keys."""
        size, digits = len(text), text.isdigit()
        for k in self.keys:
            n = k["n"]
            for kind, base in (("f", 10), ("d", 10), ("f", 16), ("d", 16)):
                if base == 10 and not digits or size not in k[kind + ("_dec" if base == 10 else "_hex")]:
                    continue
                x = int(text, base)
                if not 1 < x < n:
                    continue
                if kind == "f":
                    if n % x == 0:
                        return True
                    continue
                m = (x * self.e + n // 2) // n
                if not 1 <= m < self.e or abs(x * self.e - m * n) > m * k["slack"]:
                    continue
                self.exact_tests += 1
                if all(pow(c, x, n) == b for b, c in k["probes"]):
                    return True
        return False

    def candidates(self, data):
        """Strings worth testing, from the text as it is and again with line prefixes dropped: every window
        of a target size inside one run, and every target-size stretch of joined pieces (wrapped / padded /
        spaced / quoted / prefixed lines) that starts where a piece starts or ends where one ends. Linear in
        the data, with bounded memory."""
        yield from self._candidates(data)
        stripped = strip_prefixes(data)
        if stripped is not None:
            yield from self._candidates(stripped)

    def _candidates(self, data):
        chain, total, inside_done = [], 0, 0
        for m in SEGMENT.finditer(data):
            s, e = m.span()
            if chain and not SEPARATOR.fullmatch(data, chain[-1][1], s):
                yield from self._chain(data, chain, inside_done)
                inside_done, chain, total = chain[-1][1], [], 0
            chain.append((s, e))
            total += e - s
            if total > 4 * self.hi and len(chain) > 1:
                # Long chain: test what is there, keep only the last hi characters' pieces (the first one
                # cut to them), so memory and work stay bounded and nothing spanning the cut is lost.
                yield from self._chain(data, chain, inside_done)
                inside_done = chain[-1][1]
                keep, kept = [], 0
                for a, b in reversed(chain):
                    if kept + (b - a) >= self.hi:
                        keep.append((b - (self.hi - kept), b))
                        kept = self.hi
                        break
                    keep.append((a, b))
                    kept += b - a
                chain, total = keep[::-1], kept
        if chain:
            yield from self._chain(data, chain, inside_done)

    def _chain(self, data, chain, inside_done=0):
        if sum(e - s for s, e in chain) < self.lo:
            return
        for s, e in chain:                                 # inside one piece (also a number glued to others)
            if s >= inside_done and e - s >= self.lo:
                seg = data[s:e]
                for size in self.sizes:
                    for i in range(len(seg) - size + 1):
                        yield seg[i:i + size]
        if len(chain) < 2:
            return
        segs = [data[s:e] for s, e in chain]
        whole, starts, at = b"".join(segs), [], 0
        for seg in segs:
            starts.append(at)
            at += len(seg)
        ends = starts[1:] + [len(whole)]
        for size in self.sizes:
            for x in starts:
                if x + size <= len(whole):
                    yield whole[x:x + size]
            for x in ends:
                if x - size >= 0:
                    yield whole[x - size:x]

    def hits(self, data):
        if any(r in data for r in self.raw):
            return True
        if not self.keys:
            return False
        return any(self.is_key_number(c.decode("ascii")) for c in self.candidates(data))


def release_ns(text):
    """Every public n written in a Release.lua text (Lua keeps the last key line; the guard takes them all)."""
    out = []
    for h in KEY_LINE_N.findall(text or ""):
        try:
            out.append(int(h, 16))
        except ValueError:
            out.append(-1)           # not hex: never pinned, so it counts as a change of the key
    return out


# A tripwire for an accidental or careless change of the release key, not a defence against someone who can
# commit (they can edit Signature.lua as easily). The key is normally set only by Release.lua's one generated
# key line, which tools/release_sign.py writes. In the Lua and XML the game loads (tracked .lua / .xml, and a
# tests/ file only when a TOC or an XML file loads it), this flags RELEASE_KEY being assigned, having a field
# assigned (.n, .r2, .ninv, ["n"]) or passed to rawset, and a second key line or anything else written on the
# generated line. Reads (x = ns.RELEASE_KEY, ~= nil, and / or, passing it on) are not flagged, nor is anything
# inside a Lua comment or string. Many other ways to change the key are not seen. The scan is linear in the text.
GENERATED_KEY_LINE = re.compile(r'ns\.RELEASE_KEY = \{ bytes = \d+, n = "[0-9a-f]+", r2 = "[0-9a-f]+", ninv = \d+ \}'
                                r'(?:[ \t]*--[^\n]*)?')
KEY_WORD = re.compile(r"(?<![A-Za-z0-9_])RELEASE_KEY(?![A-Za-z0-9_])")
LUA_SPECIAL = re.compile(r"--|[\"'\[]")
LONG_OPEN = re.compile(r"\[(=*)\[")
NAME_ONLY = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
KEY_TIP = ("a tripwire against an accidental key change: the release key is normally set only by Release.lua's "
           "generated key line (tools/release_sign.py writes it); undo this change, or make it there")


def _blank(text):
    """Spaces for every character but line breaks (so positions and line numbers stay the same)."""
    return re.sub(r"[^\n]", " ", text)


def lua_code_only(text):
    """The Lua text with comments and string contents blanked, same length and lines. A string that holds just
    a name ("RELEASE_KEY", [[n]]) keeps that name, so ns["RELEASE_KEY"].n reads as ns[RELEASE_KEY].n. Linear:
    every step jumps to the next quote, bracket or comment, or to the end of the current one."""
    out, i, size = [], 0, len(text)
    while i < size:
        m = LUA_SPECIAL.search(text, i)
        if not m:
            out.append(text[i:])
            break
        s = m.start()
        out.append(text[i:s])
        tok = m.group()
        if tok == "[":
            lo = LONG_OPEN.match(text, s)
            if not lo:                                        # an index bracket: code
                out.append("[")
                i = s + 1
                continue
            close = "]" + lo.group(1) + "]"
            end = text.find(close, lo.end())
            end = size if end < 0 else end + len(close)
            body = text[lo.end():max(lo.end(), end - len(close))]
            out.append(_string_part(text[s:end], body))
            i = end
            continue
        if tok == "--":
            lo = LONG_OPEN.match(text, s + 2)
            if lo:
                close = "]" + lo.group(1) + "]"
                end = text.find(close, lo.end())
                end = size if end < 0 else end + len(close)
            else:
                end = text.find("\n", s)
                end = size if end < 0 else end
            out.append(_blank(text[s:end]))
            i = end
            continue
        j = s + 1                                             # a quoted string: to the same quote or the line's end
        while j < size and text[j] != tok and text[j] != "\n":
            j += 2 if text[j] == "\\" else 1
        end = min(j + 1, size) if j < size and text[j] == tok else min(j, size)
        out.append(_string_part(text[s:end], text[s + 1:end - 1] if end - s >= 2 else ""))
        i = end
    return "".join(out)


def _string_part(whole, body):
    name = body.strip()
    if NAME_ONLY.fullmatch(name) and "\n" not in whole:
        return name.center(len(whole))
    return _blank(whole)


def xml_code_only(text):
    """The XML text with <!-- comments --> blanked, same length and lines. Linear."""
    out, i = [], 0
    while True:
        s = text.find("<!--", i)
        if s < 0:
            out.append(text[i:])
            return "".join(out)
        e = text.find("-->", s + 4)
        e = len(text) if e < 0 else e + 3
        out.append(text[i:s])
        out.append(_blank(text[s:e]))
        i = e


KEY_LOOKAHEAD = 400          # a write is looked for this far after the name, so each name costs at most this


def _sets_key(code, at):
    """True when the RELEASE_KEY ending at `at` is written: followed (through ], .field, [index]) by a single =
    within KEY_LOOKAHEAD characters."""
    size, i = min(len(code), at + KEY_LOOKAHEAD), at
    while True:
        while i < size and code[i] in " \t\r\n]":
            i += 1
        if i < size and code[i] == ".":
            i += 1
            while i < size and code[i] in " \t\r\n":
                i += 1
            m = NAME_ONLY.match(code, i, size)
            if not m:
                return False
            i = m.end()
            continue
        if i < size and code[i] == "[":
            close = code.find("]", i + 1, size)
            if close < 0:
                return False
            i = close + 1
            continue
        break
    return i < size and code[i] == "=" and (i + 1 >= len(code) or code[i + 1] != "=")


def _local_name(code, at):
    """True when the RELEASE_KEY starting at `at` is a name being declared: local [a, ]RELEASE_KEY."""
    head = code[max(0, at - 120):at]
    return re.search(r"\blocal\s+(?:[A-Za-z_]\w*\s*,\s*){0,4}$", head) is not None


def key_assign_problems(label, text):
    """Places in one Lua / XML text that look like a hand-made change of the release key (see above)."""
    if text is None or "RELEASE_KEY" not in text:
        return []
    # Lua ends a line (a line comment, a short string, the line count) at CR, LF or CRLF: make every one a LF, so
    # "-- x" + CR + a key write is not read as one comment line.
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    is_release = label.replace("\\", "/") == "Release.lua"
    is_xml = label.lower().endswith(".xml")
    code = xml_code_only(text) if is_xml else lua_code_only(text)
    out, generated, line_no, counted, start = [], 0, 1, 0, 0
    for m in KEY_WORD.finditer(code):
        line_no += code.count("\n", counted, m.start())
        nl = code.rfind("\n", counted, m.start())
        start = nl + 1 if nl >= 0 else start
        counted = m.start()
        if is_release and m.start() == start + 3:
            end = text.find("\n", m.start())
            line = text[start:len(text) if end < 0 else end].rstrip(" \t\r")
            if GENERATED_KEY_LINE.fullmatch(line):
                generated += 1
                if generated > 1:
                    out.append(f"{label}, line {line_no}: a second release key line ({KEY_TIP})")
                continue
        if _local_name(code, m.start()):
            continue
        back = code[max(0, m.start() - 200):m.start()]
        call = back.rfind("rawset")
        if _sets_key(code, m.end()):
            what = "sets RELEASE_KEY or one of its fields"
        elif call >= 0 and ")" not in back[call:] and "\n" not in back[call:]:
            what = "passes RELEASE_KEY to rawset"
        else:
            continue
        out.append(f"{label}, line {line_no}: {what} ({KEY_TIP})")
    return out


def toc_loaded(read, names):
    """The tests/ files a TOC or an XML file loads (lower-case, / separated), from the files `names` with text
    from read(rel) (None: absent). TOC lines are paths relative to the TOC; XML file= attributes relative to
    the XML file."""
    loaded = set()
    for rel in names:
        low = rel.lower()
        if not low.endswith((".toc", ".xml")):
            continue
        text = read(rel)
        if not text:
            continue
        base = rel.replace("\\", "/").rpartition("/")[0]
        if low.endswith(".toc"):
            paths = [ln.strip() for ln in text.splitlines() if ln.strip() and not ln.lstrip().startswith("#")]
        else:
            paths = re.findall(r"""\bfile\s*=\s*["']([^"']+)["']""", text, re.I)
        for p in paths:
            full = posixpath.normpath(posixpath.join(base, p.replace("\\", "/"))).lower()
            if full.startswith("tests/"):
                loaded.add(full)
    return loaded


def loaded_code(rel, loaded=frozenset()):
    """True for a tracked file the game may run code from: .lua or .xml outside tests/, or a tests/ file that a
    TOC or an XML file loads (`loaded`, from toc_loaded)."""
    rel = rel.replace("\\", "/")
    if not rel.lower().endswith((".lua", ".xml")):
        return False
    return not rel.lower().startswith("tests/") or rel.lower() in loaded


def usable_n(n):
    """A public modulus of this key size: the only kind pinned or used for matching."""
    return isinstance(n, int) and n > 0 and n.bit_length() == KEY_BYTES * 8 and n & 1 == 1


def _git_text(spec):
    try:
        return git("show", spec).decode("utf-8")
    except Exception:
        return None


def allowed():
    return os.environ.get(name().upper() + "_ALLOW_KEY_CHANGE") == "1"


def pin_path():
    common = pathlib.Path(git("rev-parse", "--git-common-dir").decode().strip())
    return (common if common.is_absolute() else ROOT / common) / f"{name().lower()}-public-keys.txt"


_pin_bad = []
PIN_FIX = ("The pin file holds only public keys, one hex n per line (the n of Release.lua's key line), in UTF-8. "
           "Correct or delete that line by hand; <NAME>_ALLOW_KEY_CHANGE does not apply to the pin file.")


def _pin_fix():
    return PIN_FIX.replace("<NAME>", name().upper())


def read_pins():
    """The pinned public keys (hex n, one per line, in .git; never committed or packaged). UTF-8, UTF-8 with a
    byte-order mark and UTF-16 are read; anything it can't read is noted in pin_problems(), with what is
    wrong and how to fix it."""
    path = pin_path()
    del _pin_bad[:]
    try:
        raw = path.read_bytes()
    except FileNotFoundError:
        return []
    except OSError as e:
        _pin_bad.append(f"the pin file {path} can't be read ({type(e).__name__}); it must be a plain text file. "
                        + _pin_fix())
        return []
    try:
        text = raw.decode("utf-16") if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else raw.decode("utf-8-sig")
    except UnicodeDecodeError:
        _pin_bad.append(f"the pin file {path} is not UTF-8 or UTF-16 text; save it as UTF-8. " + _pin_fix())
        return []
    ns = []
    for number, line in enumerate(text.splitlines(), 1):
        word = line.strip()
        if not word:
            continue
        try:
            n = int(word, 16)
        except ValueError:
            n = None
        if usable_n(n):
            ns.append(n)
            continue
        if n is None:
            what = "is not a hex number"
        elif n.bit_length() != KEY_BYTES * 8:
            what = f"is a {n.bit_length()}-bit number, not a {KEY_BYTES * 8}-bit public key"
        else:
            what = "is an even number, not a public key"
        shown = word[:16] + ("..." if len(word) > 16 else "")
        _pin_bad.append(f"the pin file {path}, line {number} ({shown!r}) {what}. " + _pin_fix())
    return list(dict.fromkeys(ns))


def pin_problems():
    """What is wrong with the pin file: every guard refuses until it is fixed."""
    return list(_pin_bad)


def add_pins(ns, why):
    """Adds public keys to the pinned list (never removes one). The whole file is written again as UTF-8, one
    hex n per line with a final newline, through a temporary file and an atomic replace. Never writes over a
    pin file it can't read: then False, and pin_problems() says why."""
    have = read_pins()
    if _pin_bad:
        return False
    new = [n for n in dict.fromkeys(ns) if usable_n(n) and n not in have]
    if not new:
        return True
    path = pin_path()
    tmp = path.with_name(path.name + ".tmp")
    try:
        tmp.write_text("".join(f"{n:x}\n" for n in have + new), encoding="utf-8", newline="\n")
        os.replace(tmp, path)
    except OSError as e:
        _pin_bad.append(f"the pin file {path} can't be written ({type(e).__name__}: {e.strerror or e}); nothing "
                        f"was pinned. Close any program that has it open, make sure it is a writable file, delete "
                        f"{tmp.name} next to it if it is there, then try again.")
        return False
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass
    print(f"note: pinned {len(new)} public key(s) in {path} ({why})", file=sys.stderr)
    return True


def pins():
    """The pinned public keys; on the first run, pinned from HEAD's Release.lua (else the working tree's).
    Never seeded over a pin file it can't read."""
    ns = read_pins()
    if ns or _pin_bad:
        return ns
    working = RELEASE.read_text(encoding="utf-8") if RELEASE.exists() else None
    for text, where in ((_git_text("HEAD:Release.lua"), "HEAD"), (working, "the working tree")):
        seed = [n for n in release_ns(text) if usable_n(n)]
        if seed:
            if not add_pins(seed, f"first run, from {where}'s Release.lua"):
                return []
            return read_pins()
    return []


def key_line_check(text, where, pinned, had_key=True):
    """Problems with Release.lua's key line in one text (None: file absent): a key that is not pinned, or no
    key at all where there was one, is refused unless <NAME>_ALLOW_KEY_CHANGE=1 (then a new key is pinned)."""
    ns = release_ns(text)
    var = name().upper() + "_ALLOW_KEY_CHANGE"
    if not ns:
        if not (had_key and pinned):
            return []
        if allowed():
            print(f"note: {var}=1: {where} has no public key line in Release.lua", file=sys.stderr)
            return []
        return [f"{where}: removes Release.lua's public key; set {var}=1 if that is meant"]
    new = [n for n in ns if n not in pinned]
    if not new:
        return []
    if not all(usable_n(n) for n in new):
        return [f"{where}: Release.lua's key line is not a {KEY_BYTES * 8}-bit public key"]
    if pin_problems():
        return [f"{where}: Release.lua's public key is not a pinned one, and the pin file can't be read; "
                "fix the pin file first (see above), then commit again"]
    if allowed():
        before = len(_pin_bad)
        if not add_pins(new, f"{var}=1, {where}"):
            why = "; ".join(_pin_bad[before:]) or "see above"
            return [f"{where}: the new public key could not be pinned: {why}"]
        pinned.extend(n for n in new if n not in pinned)
        return []
    return [f"{where}: changes Release.lua's public key (not the pinned one); set {var}=1 if that is meant"]


def needles(extra_ns=(), pinned=None):
    """What recognizes a copy of the private key: its marker, plus its numbers recognized from every public
    key in sight (pinned, Release.lua in the working tree, index and HEAD, and extra_ns). The private key is
    never opened; with no public key at all, every scan is refused."""
    raw = [marker().encode(), old_fingerprint_marker().encode()]
    working = None
    try:
        working = RELEASE.read_text(encoding="utf-8") if RELEASE.exists() else None
    except (OSError, UnicodeDecodeError):
        pass
    ns = list(pins() if pinned is None else pinned)
    for t in (working, _git_text(":Release.lua"), _git_text("HEAD:Release.lua")):
        ns += release_ns(t)
    ns = [n for n in dict.fromkeys(ns + list(extra_ns)) if usable_n(n)]
    matcher = KeyMatcher(raw, ns)
    if not ns:
        matcher.unusable = "no public key: none is pinned in .git and Release.lua has no key line"
    return matcher


def scan(label, data, found=None):
    """Problems in one file: its name looks like a key, or its bytes carry one."""
    problems = []
    base = label.replace("\\", "/").rsplit("/", 1)[-1]
    if KEY_NAME.search(base):
        problems.append(f"{label}: file name looks like a signing key")
    found = found if found is not None else needles()
    if found.unusable:
        problems.append(f"{label}: can't check for the signing key: {found.unusable}")
    elif found.hits(data):
        problems.append(f"{label}: contains the private signing key")
    elif KEY_FIELD.search(data.decode("utf-8", errors="replace")):
        problems.append(f"{label}: contains what looks like a private key number")
    return problems


def git(*args):
    import subprocess
    return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, check=True).stdout


def split0(out):
    return [x for x in out.decode("utf-8").split("\0") if x]


def guard_tree():
    """Every file git could commit or a package could take: tracked plus untracked-not-ignored."""
    pinned = pins()
    problems = pin_problems()
    working = RELEASE.read_text(encoding="utf-8") if RELEASE.exists() else None
    for text, where in ((working, "working tree"), (_git_text(":Release.lua"), "index"),
                        (_git_text("HEAD:Release.lua"), "HEAD")):
        problems += key_line_check(text, where, pinned)
    found = needles(pinned=pinned)
    names = split0(git("ls-files", "-z", "--cached", "--others", "--exclude-standard"))
    loaded = toc_loaded(lambda rel: _text((ROOT / rel).read_bytes()) if (ROOT / rel).is_file() else None, names)
    for rel in names:
        path = ROOT / rel
        if path.is_file():
            data = path.read_bytes()
            problems += scan(rel, data, found) + code_problems(rel, data, loaded)
    return problems


def _text(data):
    return data.decode("utf-8", errors="replace")


def code_problems(rel, data, loaded=frozenset()):
    """key_assign_problems for a file the game may run code from; nothing for any other file."""
    return key_assign_problems(rel, _text(data)) if loaded_code(rel, loaded) else []


def _with_loaded_tests(changed, loaded, names):
    """The changed files plus every tests/ file a TOC or XML loads (so a TOC edit that starts loading an
    unchanged tests/ file still has that file checked)."""
    by_low = {n.replace("\\", "/").lower(): n for n in names}
    return list(dict.fromkeys(list(changed) + [by_low[x] for x in sorted(loaded) if x in by_low]))


def guard_staged():
    pinned = pins()
    problems = pin_problems()
    problems += key_line_check(_git_text(":Release.lua"), "this commit", pinned)
    found = needles(pinned=pinned)
    names = split0(git("ls-files", "-z", "--cached"))
    loaded = toc_loaded(lambda rel: _text(git("show", ":" + rel)), names)
    changed = split0(git("diff", "--cached", "--name-only", "-z", "--diff-filter=ACMRT"))
    for rel in _with_loaded_tests(changed, loaded, names):
        data = git("show", ":" + rel)
        problems += (scan(rel, data, found) if rel in changed else []) + code_problems(rel, data, loaded)
    return problems


def _scan_object(label, obj, found):
    """A pushed object that is not a commit (a tag pointing at a blob or a tree): every blob in it."""
    kind = git("cat-file", "-t", obj).strip()
    if kind == b"blob":
        return scan(label, git("cat-file", "blob", obj), found)
    out = []
    if kind == b"tree":
        for rel in split0(git("ls-tree", "-r", "-z", "--name-only", obj)):
            out += scan(f"{label}:{rel}", git("cat-file", "blob", git("rev-parse", f"{obj}:{rel}").decode().strip()), found)
    return out


def guard_push(lines):
    """pre-push: every file added or changed in the commits about to leave (a merge: against its first
    parent), their messages, any pushed tag's message and any pushed blob or tree; checked against the
    pinned public keys and those of every pushed commit; a commit whose key line is not pinned, or that drops
    the key line its parent had, is refused."""
    problems, zero, commits, tags, objects = [], "0" * 40, [], [], []
    for line in lines:
        parts = line.split()
        if len(parts) != 4 or parts[1] == zero:
            continue
        local, remote = parts[1], parts[3]
        obj = local
        while git("cat-file", "-t", obj).strip() == b"tag":      # peel one level at a time: every message
            tags.append(obj)
            obj = git("cat-file", "tag", obj).split(b"\n", 1)[0].split()[1].decode()
        if git("cat-file", "-t", obj).strip() != b"commit":
            objects.append((parts[0], obj))
            continue
        rng = [obj, "--not", "--remotes"] if remote == zero else [f"{remote}..{obj}"]
        commits += git("rev-list", *rng).decode().split()
    commits = list(dict.fromkeys(commits))
    pinned = pins()
    problems += pin_problems()
    texts = {c: _git_text(f"{c}:Release.lua") for c in commits}
    parents = {c: _git_text(f"{c}^:Release.lua") for c in commits}
    for commit in commits:
        problems += key_line_check(texts[commit], commit[:8], pinned, had_key=bool(release_ns(parents[commit])))
    found = needles([n for t in list(texts.values()) + list(parents.values()) for n in release_ns(t)], pinned)
    for tag in dict.fromkeys(tags):
        problems += [f"tag {tag[:8]} {p}" for p in scan("message", git("cat-file", "-p", tag), found)]
    for ref, obj in objects:
        problems += _scan_object(ref, obj, found)
    for commit in commits:
        problems += [f"{commit[:8]} {p}" for p in scan("message", git("log", "-1", "--format=%B", commit), found)]
        if len(git("rev-list", "--parents", "-n", "1", commit).split()) > 2:
            out = git("diff-tree", "-r", "-z", "--diff-filter=ACMRT", "--name-only", commit + "^1", commit)
        else:
            out = git("diff-tree", "--no-commit-id", "-r", "-z", "--root", "--diff-filter=ACMRT", "--name-only", commit)
        names = split0(git("ls-tree", "-r", "-z", "--name-only", commit))
        loaded = toc_loaded(lambda rel: _text(git("show", f"{commit}:{rel}")), names)
        changed = split0(out)
        for rel in _with_loaded_tests(changed, loaded, names):
            data = git("show", f"{commit}:{rel}")
            found_here = scan(rel, data, found) if rel in changed else []
            problems += [f"{commit[:8]} {p}" for p in found_here + code_problems(rel, data, loaded)]
    return problems


# The git hooks, as install-hooks writes them. Every check lives in the hook itself (shell), so a worktree
# holding an older copy of this file still gets all of them; only the key guard calls back into this file.
#   pre-commit: no file matching .git/info/exclude in the index; then the key guard on staged files.
#   commit-msg: no attribution trailer naming a tool (local merges and messages are otherwise free).
#   pre-push:   in what is about to leave: no local-only file, no commit message or remote branch name
#               naming a tool or a local-only file; then the key guard on every pushed file.
# Tool names are assembled from pieces so this file does not contain them itself.
_P = "".join
HOOK_TOOLS = "|".join([
    _P(["cla", "ude"]), _P(["anthr", "opic"]), _P(["open", "ai"]), _P(["chat", "gpt"]), _P(["cop", "ilot"]),
    _P(["gem", "ini"]), _P(["wind", "surf"]), _P([r"\bLL", r"Ms?\b"]), _P(["language mo", "del"]),
])
HOOK_LOCAL = "|".join([
    _P(["CLA", r"UDE\.md"]), _P(["AGE", r"NTS?\.md"]), _P(["AGENT", "_Map"]), _P(["GEM", r"INI\.md"]),
    _P(["docs/PL", r"AN\.md"]), _P(["con", r"cept\.md"]), "mockups/", _P([r"\.cla", "ude/"]), _P([r"\.ser", "ena"]),
    "HOW_TO_SIGN", "side-session-notes",
])
HOOK_HEAD = """#!/bin/sh
# Installed by tools/release_sign.py install-hooks.
"""
HOOK_EXCLUDE = """root="$(git rev-parse --show-toplevel)"
excl="$(git rev-parse --git-common-dir)/info/exclude"
"""
HOOK_GUARD = """for py in python python3 py; do
    if command -v "$py" >/dev/null 2>&1; then @RUN@; fi
done
echo "no python found: cannot check for the signing key, refusing" >&2
exit 1
"""
HOOKS = {
    "pre-commit": HOOK_HEAD + """# Refuses a commit that carries a file matching .git/info/exclude (local-only files),
# then a commit that would carry the release signing key (tools/release_sign.py guard).
""" + HOOK_EXCLUDE + """if [ -f "$excl" ]; then
    bad="$(git ls-files --cached -i --exclude-from="$excl")"
    if [ -n "$bad" ]; then
        echo "refused: these files are local-only (.git/info/exclude) and must never be committed:" >&2
        echo "$bad" | sed 's/^/  /' >&2
        echo "unstage them with: git rm --cached <file>" >&2
        exit 1
    fi
fi
""" + HOOK_GUARD.replace("@RUN@", 'exec "$py" "$root/tools/release_sign.py" guard --staged'),

    "commit-msg": HOOK_HEAD + """# Refuses a commit message with an attribution trailer naming a tool (Co-Authored-By, "Generated with").
# Everything else is checked only when pushed (pre-push), so local merges are never blocked.
tools='@TOOLS@'
bad="$(grep -v '^#' "$1" | grep -inE "^[[:space:]]*co-authored-by:.*($tools)|generated (with|by).*($tools)")"
if [ -n "$bad" ]; then
    echo "refused: commit messages carry no attribution lines naming a tool:" >&2
    echo "$bad" | sed 's/^/  /' >&2
    exit 1
fi
exit 0
""",

    "pre-push": HOOK_HEAD + """# Refuses a push whose commits carry a file matching .git/info/exclude (local-only files), or whose
# commit messages or remote branch names name a tool or a local-only file, then a push that would
# carry the release signing key (tools/release_sign.py guard). Only what is about to leave is checked.
""" + HOOK_EXCLUDE + """input="$(cat)"
zero=0000000000000000000000000000000000000000
words='@TOOLS@|@LOCAL@'
tmp="$(mktemp)"
echo "$input" | while read -r lref lsha rref rsha; do
    [ -z "$lsha" ] && continue
    [ "$lsha" = "$zero" ] && continue
    echo "${rref#refs/heads/}" | grep -iqE "$words" && echo "branch name $rref" >> "$tmp.msg"
    if [ "$rsha" = "$zero" ]; then range="$lsha --not --remotes"; else range="$rsha..$lsha"; fi
    for c in $(git rev-list $range); do
        if [ -f "$excl" ]; then
            GIT_INDEX_FILE="$tmp.idx" git read-tree "$c" &&
            GIT_INDEX_FILE="$tmp.idx" git ls-files --cached -i --exclude-from="$excl" | sed "s|^|$c: |" >> "$tmp"
        fi
        git log -1 --format=%B "$c" | grep -inE "$words" | sed "s|^|commit $c message line |" >> "$tmp.msg"
    done
done
rm -f "$tmp.idx"
status=0
if [ -s "$tmp" ]; then
    echo "refused: commits in this push carry local-only files (.git/info/exclude):" >&2
    sort -u "$tmp" | sed 's/^/  /' >&2
    status=1
fi
if [ -s "$tmp.msg" ]; then
    echo "refused: this push names a tool or a local-only file (reword the message or the branch):" >&2
    sort -u "$tmp.msg" | sed 's/^/  /' >&2
    status=1
fi
rm -f "$tmp" "$tmp.msg"
[ "$status" = 0 ] || exit 1
""" + HOOK_GUARD.replace("@RUN@", 'echo "$input" | "$py" "$root/tools/release_sign.py" guard --push; exit $?'),
}


def hook_text(hook):
    return HOOKS[hook].replace("@TOOLS@", HOOK_TOOLS).replace("@LOCAL@", HOOK_LOCAL)


def install_hooks():
    """Writes all three hooks into the repository's shared hooks folder (worktrees use it too).
    A hook that differs is kept first as <hook>.bak-<date>; a hook that is not ours is left alone."""
    common = pathlib.Path(git("rev-parse", "--git-common-dir").decode().strip())
    hooks = (common if common.is_absolute() else ROOT / common) / "hooks"
    stamp = datetime.date.today().strftime("%Y%m%d")
    for hook in HOOKS:
        path, text = hooks / hook, hook_text(hook)
        if path.exists():
            old = path.read_text(encoding="utf-8", errors="replace")
            if old == text:
                print(f"unchanged {path}")
                continue
            if "release_sign.py" not in old:
                sys.exit(f"{path} exists and is not ours: add the checks to it by hand")
            path.with_name(f"{hook}.bak-{stamp}").write_text(old, encoding="utf-8", newline="\n")
        path.write_text(text, encoding="utf-8", newline="\n")
        try:
            path.chmod(0o755)
        except OSError:
            pass
        print(f"installed {path}")
    ns = pins()
    if pin_problems():
        sys.exit("hooks installed, but the pin file can't be used:\n  " + "\n  ".join(pin_problems()))
    if not ns:
        print("note: no public key pinned yet (Release.lua has no key line); the guard refuses until one is")


# --- RSA ------------------------------------------------------------------
def probable_prime(n, rounds=48):
    if n < 4:
        return n in (2, 3)
    for p in (3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37):
        if n % p == 0:
            return n == p
    d, r = n - 1, 0
    while d % 2 == 0:
        d, r = d // 2, r + 1
    for _ in range(rounds):
        a = secrets.randbelow(n - 3) + 2
        x = pow(a, d, n)
        if x in (1, n - 1):
            continue
        for _ in range(r - 1):
            x = pow(x, 2, n)
            if x == n - 1:
                break
        else:
            return False
    return True


def prime(bits):
    while True:
        p = secrets.randbits(bits) | (3 << (bits - 2)) | 1   # top two bits set: p * q has the full width
        if probable_prime(p) and math.gcd(E, p - 1) == 1:
            return p


def new_key():
    bits = KEY_BYTES * 8
    while True:
        p, q = prime(bits // 2), prime(bits // 2)
        n = p * q
        if p != q and n.bit_length() == bits:
            d = pow(E, -1, (p - 1) * (q - 1))
            return {"n": n, "e": E, "d": d}


def padded(text, k=KEY_BYTES):
    data = text.encode("ascii")
    if len(data) > k - 11:
        raise ValueError("note too long")
    return int.from_bytes(b"\x00\x01" + b"\xff" * (k - 3 - len(data)) + b"\x00" + data, "big")


def sign(text, key):
    s = pow(padded(text), key["d"], key["n"])
    return base64.b64encode(s.to_bytes(KEY_BYTES, "big")).decode("ascii")


def verify(text, sig, n):
    s = int.from_bytes(base64.b64decode(sig), "big")
    return s < n and pow(s, E, n) == padded(text)


def note_text(version, day):
    return f"{name()}|{version}|{day}"


# --- Release.lua ------------------------------------------------------------
def public_line(n):
    limbs = math.ceil(KEY_BYTES * 8 / LIMB)
    r2 = pow(2, 2 * LIMB * limbs, n)
    ninv = (-pow(n, -1, 2 ** LIMB)) % 2 ** LIMB
    return (f'ns.RELEASE_KEY = {{ bytes = {KEY_BYTES}, n = "{n:0{KEY_BYTES * 2}x}", '
            f'r2 = "{r2:0{KEY_BYTES * 2}x}", ninv = {ninv} }}')


def note_line(version, day, sig):
    return f'ns.RELEASE_NOTE = {{ v = "{version}", d = "{day}", s = "{sig}" }}'


def replace(text, prefix, line):
    new, count = re.subn(r"^" + re.escape(prefix) + r".*$", lambda _: line, text, count=1, flags=re.M)
    if count != 1:
        sys.exit(f"Release.lua: no line starting with {prefix!r}")
    return new


def read_release(path=None):
    text = (path or RELEASE).read_text(encoding="utf-8")
    key = re.search(r'^ns\.RELEASE_KEY = \{ bytes = (\d+), n = "(\w*)"', text, re.M)
    note = re.search(r'^ns\.RELEASE_NOTE = \{ v = "([^"]+)", d = "([^"]+)", s = "([^"]+)" \}', text, re.M)
    n = int(key.group(2), 16) if key and key.group(2) else None
    return text, n, (note.groups() if note else None)


# --- The key as the addon reads it ------------------------------------------
# Signature.lua checks a note with n and the two helper numbers next to it,
# r2 = R^2 mod n and ninv = -1/n mod 2^24 (R = 2^(24 L)). Python's own check
# (verify) uses n alone, so a wrong helper number would pass it and still make
# every copy reject the note: these read and use them as the addon does.
KEY_LINE = re.compile(r'^ns\.RELEASE_KEY = \{ bytes = (\d+), n = "([^"]*)", r2 = "([^"]*)", ninv = (\d+) \}', re.M)
HEX = re.compile(r"^(?:[0-9a-fA-F]{2})+$")


def read_key(text):
    """{bytes, n, r2, ninv} from a Release.lua text, or None when the line is not there or not the addon's form."""
    m = KEY_LINE.search(text)
    if not m or not HEX.match(m.group(2)) or not HEX.match(m.group(3)):
        return None
    return {"bytes": int(m.group(1)), "n": int(m.group(2), 16), "nhex": m.group(2), "r2": int(m.group(3), 16),
            "r2hex": m.group(3), "ninv": int(m.group(4))}


def key_problems(key):
    """What would make the addon reject every note with this key: [] when none."""
    if not key:
        return ["no public key line in the addon's form"]
    problems = []
    k, n = key["bytes"], key["n"]
    limbs = math.ceil(k * 8 / LIMB)
    if k != KEY_BYTES:
        problems.append(f"bytes = {k}, not {KEY_BYTES}")
    if len(key["nhex"]) != 2 * k:
        problems.append(f"n is {len(key['nhex']) // 2} bytes, not {k}")
    if n < 3 or n % 2 == 0:
        problems.append("n is not an odd modulus")
        return problems
    if key["r2"] >= 2 ** (LIMB * limbs):
        problems.append("r2 does not fit the addon's limbs")
    if key["r2"] != pow(2, 2 * LIMB * limbs, n):
        problems.append("r2 does not match n (it must be R^2 mod n)")
    if key["ninv"] != (-pow(n, -1, 2 ** LIMB)) % 2 ** LIMB:
        problems.append("ninv does not match n (it must be -1/n mod 2^24)")
    return problems


def _mont_mul(a, b, n, ninv, limbs):
    """a * b / R mod n, limb by limb with the given ninv, as Signature.lua's MontMul."""
    base = 1 << LIMB
    t = 0
    for i in range(limbs):
        t += a * ((b >> (LIMB * i)) & (base - 1))
        m = ((t & (base - 1)) * ninv) % base
        t = (t + m * n) >> LIMB
    return t - n if t >= n else t


def verify_like_addon(text, sig, key):
    """Signature.Verify: the note checked with n, r2 and ninv as a copy of the addon checks it."""
    if not key:
        return False
    k = key["bytes"]
    limbs = math.ceil(k * 8 / LIMB)
    try:
        raw = base64.b64decode(sig, validate=True)
    except (ValueError, TypeError):
        return False
    if len(raw) != k or len(text) > k - 11 or key["r2"] >= 2 ** (LIMB * limbs):
        return False
    s, n, ninv = int.from_bytes(raw, "big"), key["n"], key["ninv"]
    if s >= n:
        return False
    x = _mont_mul(s, key["r2"], n, ninv, limbs)      # s R
    y = x
    for _ in range(16):
        y = _mont_mul(y, y, n, ninv, limbs)
    y = _mont_mul(y, x, n, ninv, limbs)               # s^65537 R
    y = _mont_mul(y, 1, n, ninv, limbs)               # s^65537
    return y == padded(text, k)


NOTE_LINE = re.compile(r'^ns\.RELEASE_NOTE = \{ v = "([^"]+)", d = "([^"]+)", s = "([^"]+)" \}', re.M)


def release_problems(text):
    """A signed Release.lua as a copy of the addon would read it: [] when its note checks out."""
    key = read_key(text)
    problems = key_problems(key)
    note = NOTE_LINE.search(text)
    if not note:
        return problems + ["no signed note"]
    v, d, sig = note.groups()
    if not re.match(r"^\d+\.\d+\.\d+$", v) or not re.match(r"^\d{4}-\d\d-\d\d$", d):
        problems.append(f"note version / date not in the addon's form: {v} {d}")
    if not key or not verify(note_text(v, d), sig, key["n"]):
        problems.append(f"the note {note_text(v, d)} does not check out")
    elif not verify_like_addon(note_text(v, d), sig, key):
        problems.append(f"the note {note_text(v, d)} does not check out with the key's helper numbers (as the addon reads it)")
    return problems


def verify_package(path, want_version=None):
    """A signed zip: its Release.lua note checks out as the addon reads it and names
    the zip's own version (its TOC), and want_version when given. [] when fine."""
    import zipfile
    pkg = name()
    try:
        with zipfile.ZipFile(path) as z:
            names = set(z.namelist())
            release, toc = f"{pkg}/Release.lua", f"{pkg}/{pkg}.toc"
            if release not in names or toc not in names:
                return [f"{pathlib.Path(path).name} has no {release} or {toc}"]
            text = z.read(release).decode("utf-8")
            toc_text = z.read(toc).decode("utf-8")
    except (OSError, zipfile.BadZipFile) as e:
        return [f"cannot read {path}: {e}"]
    problems = release_problems(text)
    note = NOTE_LINE.search(text)
    m = re.search(r"^## Version:\s*(\S+)", toc_text, re.M)
    toc_version = m.group(1) if m else None
    if note and note.group(1) != toc_version:
        problems.append(f"the note says {note.group(1)}, the package's TOC {toc_version}")
    if note and want_version and note.group(1) != want_version:
        problems.append(f"the note says {note.group(1)}, version.json {want_version}")
    return problems


def load_key():
    path = key_path()
    if not path.exists():
        sys.exit(f"no signing key at {path} (python tools/release_sign.py keygen, or set {name().upper()}_SIGNING_KEY)")
    key = json.loads(path.read_text(encoding="utf-8"))
    return {k: int(key[k]) for k in ("n", "e", "d")}


def key_json(key):
    return json.dumps({
        "marker": marker(),
        "WARNING": "PRIVATE SIGNING KEY. BACK IT UP OFFLINE NOW. NEVER COMMIT, UPLOAD, SHARE OR PASTE IT ANYWHERE.",
        **{k: str(key[k]) for k in ("n", "e", "d")},
    }, indent=1)


def current_version():
    return json.loads((ROOT / "version.json").read_text(encoding="utf-8"))["version"]


def keyboard():
    """True only when a person can type: a real console. On Windows the NUL device
    claims to be a terminal (isatty), so ask the console itself."""
    try:
        if not (sys.stdin and sys.stdin.isatty()):
            return False
        if os.name == "nt":
            import ctypes
            import msvcrt
            mode = ctypes.c_uint()
            handle = msvcrt.get_osfhandle(sys.stdin.fileno())
            return ctypes.windll.kernel32.GetConsoleMode(handle, ctypes.byref(mode)) != 0
        return True
    except (OSError, ValueError, AttributeError):
        return False


def sign_package():
    """dist/<NAME>-<version>.zip -> dist/<NAME>-<version>-signed.zip with the signed note in its Release.lua.

    Run by the developer, by hand, only for a version being uploaded now: copies
    that hear the note tell players the version is out. Never automatic: it
    needs a keyboard (refuses when input is not a terminal) and the version typed
    back. The repository's Release.lua is never signed (it is the live install)."""
    import zipfile
    if not keyboard():
        sys.exit("refused: signing is done by hand only (run SIGN_RELEASE.cmd and type the version)")
    pkg, version = name(), current_version()
    day = datetime.date.today().isoformat()
    src = ROOT / "dist" / f"{pkg}-{version}.zip"
    out = ROOT / "dist" / f"{pkg}-{version}-signed.zip"
    if not src.exists():
        sys.exit(f"no {src.name}: build it first (python tools/build_release.py --check)")
    entry = f"{pkg}/Release.lua"
    print(f"This signs \"{note_text(version, day)}\" into {out.name}.")
    print("Every copy that hears it will tell its player this version is out.")
    print("Only sign a version you are uploading now; never a test build.")
    typed = input(f"Type the version ({version}) to sign, anything else to stop: ").strip()
    if typed != version:
        sys.exit("stopped: nothing signed")
    key = load_key()
    with zipfile.ZipFile(src) as z:
        entries = [(info, z.read(info)) for info in z.infolist()]
    names = [info.filename for info, _ in entries]
    if entry not in names:
        sys.exit(f"{src.name} has no {entry}")
    tmp = ROOT / "dist" / "Release.lua.tmp"
    try:
        tmp.write_bytes(dict(zip(names, (d for _, d in entries)))[entry])
        text, n, _ = read_release(tmp)
        if n != key["n"]:
            sys.exit(f"the package's public key is not the one in {key_path()}")
        bad = key_problems(read_key(text))
        if bad:
            sys.exit("the package's public key line would reject every note: " + "; ".join(bad))
        sig = sign(note_text(version, day), key)
        signed = replace(text, "ns.RELEASE_NOTE =", note_line(version, day, sig)).encode("utf-8")
    finally:
        if tmp.exists():
            tmp.unlink()
    found, problems = needles(), []
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for info, data in entries:
            data = signed if info.filename == entry else data
            problems += scan(info.filename, data, found)
            z.writestr(info, data)
    if problems:
        out.unlink()
        sys.exit("signed zip removed, REFUSED: it carries the private signing key:\n  " + "\n  ".join(problems[:40]))
    # Read back what was written and check it as a copy of the addon would (n, r2, ninv).
    bad = verify_package(out, version)
    if bad:
        out.unlink()
        sys.exit("signed zip removed: " + "; ".join(bad))
    print(f"signed: {out}  <- upload this one")


def main(argv):
    cmd = argv[1] if len(argv) > 1 else ""
    if cmd == "keygen":
        path = key_path()
        if path.exists():
            sys.exit(f"{path} exists: a new key would make copies already installed distrust new releases")
        key = new_key()
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(key_json(key), encoding="utf-8")
        text, _, _ = read_release()
        text = replace(text, "ns.RELEASE_KEY =", public_line(key["n"]))
        text = replace(text, "ns.RELEASE_NOTE =", "ns.RELEASE_NOTE = nil")
        RELEASE.write_text(text, encoding="utf-8", newline="\n")
        print(f"private key: {path}  (back it up; never commit it)")
        print("public key written to Release.lua")
    elif cmd == "sign-package":
        sign_package()
    elif cmd == "verify":
        # Reads only public files: Release.lua and the signed zip. Never the private key.
        problems = ["Release.lua: " + x for x in key_problems(read_key(RELEASE.read_text(encoding="utf-8")))]
        if read_release()[2]:
            problems.append("Release.lua: carries a signed note (the repository's copy is never signed)")
        args = [a for a in argv[2:] if not a.startswith("-")]
        version = current_version()
        path = pathlib.Path(args[0]) if args else ROOT / "dist" / f"{name()}-{version}-signed.zip"
        if not path.exists():
            problems.append(f"no {path} (sign-package makes it)")
        else:
            problems += [f"{path.name}: {x}" for x in verify_package(path, None if args else version)]
        if problems:
            print("INVALID:", file=sys.stderr)
            for line in problems:
                print("  " + line, file=sys.stderr)
            sys.exit(1)
        note = NOTE_LINE.search(__import__("zipfile").ZipFile(path).read(f"{name()}/Release.lua").decode("utf-8"))
        print(f"{path.name}: {note_text(note.group(1), note.group(2))}: valid (as the addon reads its key)")
    elif cmd == "guard":
        if "--staged" in argv:
            problems = guard_staged()
        elif "--push" in argv:
            problems = guard_push(sys.stdin.read().splitlines())
        else:
            problems = guard_tree()
        if problems:
            print("REFUSED: the private signing key must never leave this machine:", file=sys.stderr)
            for line in problems[:40]:
                print("  " + line, file=sys.stderr)
            sys.exit(1)
        print("guard: no signing key found")
    elif cmd == "install-hooks":
        install_hooks()
    elif cmd == "migrate-key":
        # One time: the first key file (release_key.json) -> the named file with marker and warning.
        old = pathlib.Path.home() / ("." + name().lower()) / "release_key.json"
        new = key_path()
        if new.exists() or not old.exists():
            sys.exit("nothing to migrate")
        key = {k: int(v) for k, v in json.loads(old.read_text(encoding="utf-8")).items()}
        new.write_text(key_json(key), encoding="utf-8")
        assert load_key() == key
        old.unlink()
        print(f"key moved to {new}")
    else:
        print(__doc__)


if __name__ == "__main__":
    main(sys.argv)
