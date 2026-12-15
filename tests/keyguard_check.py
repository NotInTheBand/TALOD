"""The key guard recognizes the private key's numbers from the public key alone, with throwaway keys made
here (never the real one), and never opens the private key.

In process: it catches d, p and q whole in decimal and hex (any case), padded, quoted, inside a longer
number, wrapped over lines (LF / CRLF, 50-119 wide), lines padded with spaces far past the number, spaced in
groups, prefixed lines, in a JSON or Lua list of lines; the key file itself, renamed or without its marker.
It flags nothing that isn't the key (n, n's neighbours, d +- 1, random numbers, checksum files) and a flood
of checksums never reaches the exact test. With no public key at all, every scan is refused.

In a scratch repository, as the git hooks run it: the public key is pinned in .git on the first run; a key
line that is not pinned, or one that goes away, is refused unless allowed (then the new key is pinned and
the old one kept); a key swapped in a commit that bypassed the hooks, an orphan root and a tag pointing at
a blob can't carry the old key's d out; merges and commit messages are scanned; a clean push passes.

The installed hooks (hook_checks): with an empty .git/info/exclude, agent and tool files are refused by name
at commit (even after git add -f) and in a push; a plain commit and its push pass.

    python tests/keyguard_check.py      (tests/run.py runs it too: KEYGUARD FAIL)
"""
import builtins
import hashlib
import importlib.util
import io
import math
import os
import pathlib
import secrets
import sys
import tempfile
import time

TOOLS = pathlib.Path(__file__).resolve().parent.parent / "tools"


class Opened(Exception):
    pass


def cheapest(fn, limit, runs=3):
    """CPU seconds of the cheapest of up to `runs` calls of fn; it stops at the first call under `limit`.

    Timing checks judge the scan's own CPU time, not the wall clock, and the cheapest of a few runs, so a busy
    machine does not fail them: a scan that is really slow is slow on every run. The limits are never raised.
    """
    best = None
    for _ in range(runs):
        c = time.process_time()
        fn()
        took = time.process_time() - c
        best = took if best is None else min(best, took)
        if best <= limit:
            break
    return best


def spin(seconds):
    c = time.process_time()
    while time.process_time() - c < seconds:
        pass


def crafted_checks(scan, limit=2.0, only=None, rels=("Crafted.lua", "Crafted.xml")):
    """C5-5: crafted text finishes fast (the scan is linear). `scan` is rs.code_problems, or a mutant."""
    out = []
    crafted = {
        "100,000 ] after the name": "x = ns.RELEASE_KEY" + "]" * 100_000 + "x",
        "100,000 spaces before a bracketed name": "x =" + " " * 100_000 + "(ns.RELEASE_KEY)",
        "50,000 names in a chain": "ns.RELEASE_KEY" + ".RELEASE_KEY" * 50_000,
        "50,000 names on one line": "f(ns.RELEASE_KEY) " * 50_000,
        "50,000 rawset( openings": "rawset(" * 50_000 + "RELEASE_KEY",
        "100,000 [= without a second [": "RELEASE_KEY " + "[" + "=" * 100_000,
        "50,000 unclosed long brackets": "RELEASE_KEY " + "[[" * 50_000,
        "50,000 unclosed quotes": "RELEASE_KEY " + "\"\\" * 50_000,
        "100,000 . without a name": "ns.RELEASE_KEY" + " ." * 100_000,
    }
    for label, text in crafted.items():
        if only and label not in only:
            continue
        data = text.encode()
        for rel in rels:
            took = cheapest(lambda: scan(rel, data), limit)
            if took > limit:
                out.append(f"{rel} with {label}: {took:.2f} s (want under {limit:g} s)")
    if not only:
        data = ("<!--" * 50_000 + "RELEASE_KEY").encode()
        if cheapest(lambda: scan("Crafted.xml", data), limit) > limit:
            out.append(f"XML with 50,000 unclosed comments: over {limit:g} s")
    return out


def timing_mutants(rs):
    """Tests of the timing test (R31-2): a scan just over the limit, and a quadratic scan, are still caught,
    and a fast scan passes. Run at a small limit so they stay cheap; the judging is the real check's own code.
    """
    out = []
    limit = 0.2  # well over the CPU clock's 15.6 ms tick on Windows, so 1.2x is a clear miss
    chain = ["50,000 names in a chain"]

    def near_miss(rel, data):
        c = time.process_time()
        rs.code_problems(rel, data[:100])
        spin(1.2 * limit - (time.process_time() - c))

    def quadratic(rel, data):
        # Each name rescans everything before it (a guard made quadratic), stopped at 2x the limit.
        c, at = time.process_time(), 0
        while True:
            at = data.find(b".RELEASE_KEY", at + 1)
            if at < 0 or time.process_time() - c > 2 * limit:
                return
            rs.code_problems(rel, data[:at])

    for name, scan in (("1.2x the limit", near_miss), ("quadratic", quadratic)):
        got = crafted_checks(scan, limit, chain, ("Crafted.lua",))
        if len(got) != 1:
            out.append(f"the timing check passed a mutant scan ({name}): {got}")
    if crafted_checks(lambda rel, data: rs.code_problems(rel, data[:100]), limit, chain, ("Crafted.lua",)):
        out.append("the timing check failed a fast scan")
    return out


def wrap(text, width, newline="\n"):
    return newline.join(text[i:i + width] for i in range(0, len(text), width))


def factors(key):
    """p and q from n, e, d (test only; the guard never sees d)."""
    n, d = key["n"], key["d"]
    for f in range(2, 1000):
        k, t = d * key["e"] - 1, 0
        while k % 2 == 0:
            k, t = k // 2, t + 1
        x = pow(f, k, n)
        for _ in range(t):
            y = pow(x, 2, n)
            if y == 1 and x not in (1, n - 1):
                p = math.gcd(x - 1, n)
                return p, n // p
            x = y
    return None, None


def shapes(label, x, full_hex):
    """Ways a number gets written down."""
    dec, hx = str(x), f"{x:x}"
    out = [
        (f"{label} decimal", f'local x = "{dec}"'), (f"{label} hex", f"x = 0x{hx};"),
        (f"{label} HEX", f"{label}: {hx.upper()}"), (f"{label} padded hex", f"{x:0{full_hex}x}"),
        (f"{label} inside a longer number", "12345" + dec + "678"),
        (f"{label} hex inside other hex", "deadbeef" + hx + "cafe"),
        (f"{label} spaced by 4", " ".join(hx[i:i + 4] for i in range(0, len(hx), 4))),
        (f"{label} spaced by 8", " ".join(dec[i:i + 8] for i in range(0, len(dec), 8))),
        (f"{label} JSON lines", "[\n" + ",\n".join('  "%s"' % dec[i:i + 64] for i in range(0, len(dec), 64)) + "\n]"),
        (f"{label} Lua concatenation", " ..\n".join('"%s"' % hx[i:i + 50] for i in range(0, len(hx), 50))),
        (f"{label} digits stuck to the first line", "x=99" + wrap(dec, 70)),
        (f"{label} 0x prefix", "0x" + hx), (f"{label} leading zeros", "000" + dec),
        (f"{label} digits on both sides", "98765" + hx.upper() + "4321"),
        (f"{label} Python literal with underscores", "x = " + "_".join(dec[max(0, i - 3):i] for i in range(len(dec) % 3 or 3, len(dec) + 1, 3))),
        (f"{label} hex literal with underscores", "x = 0x" + "_".join(hx[i:i + 4] for i in range(0, len(hx), 4))),
    ]
    for prefix in ("-- ", "# ", "// ", "> ", "  - ", "; ", " * "):
        out += [(f"{label} dec lines prefixed {prefix.strip()}", prefix + wrap(dec, 64, "\n" + prefix)),
                (f"{label} hex lines prefixed {prefix.strip()}", prefix + wrap(hx, 72, "\r\n" + prefix))]
    out.append((f"{label} numbered listing", "\n".join("%4d: %s" % (i + 1, dec[j:j + 64])
                                                       for i, j in enumerate(range(0, len(dec), 64)))))
    for width in (76, 77, 50):
        for end in (".", ")", "]", ":", "|"):     # a short last line followed by punctuation, not a line number
            out.append((f"{label} dec wrapped {width} ending in {end}", wrap(dec, width) + end))
    for width in (60, 64, 76, 100, 119):
        for nl, nl_label in (("\n", "LF"), ("\r\n", "CRLF")):
            out += [(f"{label} dec wrapped {width} {nl_label}", wrap(dec, width, nl)),
                    (f"{label} hex wrapped {width} {nl_label}", wrap(hx, width, nl)),
                    (f"{label} HEX wrapped {width} {nl_label}", "    " + wrap(hx.upper(), width, nl + "    "))]
    # Padded lines: each line filled with spaces (or a tab run) far past the number, as fixed-width text.
    for width, pad in ((64, 80), (64, 200), (50, 1000)):
        for nl, nl_label in (("\n", "LF"), ("\r\n", "CRLF")):
            lines = [dec[i:i + width] for i in range(0, len(dec), width)]
            out.append((f"{label} dec lines padded to {pad} {nl_label}", nl.join(line.ljust(pad) for line in lines)))
            lines = [hx[i:i + width] for i in range(0, len(hx), width)]
            out.append((f"{label} hex lines padded to {pad} {nl_label}", nl.join(line.ljust(pad) for line in lines)))
    # Line continuations: a backslash before the line break (shell, .ini, C), Python's ' + \, VB's " _".
    for nl, nl_label in (("\n", "LF"), ("\r\n", "CRLF")):
        out += [(f"{label} dec backslash continuation {nl_label}", wrap(dec, 64, "\\" + nl)),
                (f"{label} hex backslash continuation indented {nl_label}", "key = " + wrap(hx, 60, "\\" + nl + "    ")),
                (f"{label} python string + backslash {nl_label}",
                 "x = (" + (" + \\" + nl + "     ").join("'%s'" % dec[i:i + 50] for i in range(0, len(dec), 50)) + ")"),
                (f"{label} VB underscore continuation {nl_label}",
                 "x = " + (" & _" + nl + "    ").join('"%s"' % hx[i:i + 60] for i in range(0, len(hx), 60)))]
    out.append((f"{label} hex lines padded with tabs", "\n".join(hx[i:i + 64] + "\t" * 40 for i in range(0, len(hx), 64))))
    out.append((f"{label} padded lines prefixed --", "\n".join("-- " + dec[i:i + 64].ljust(150)
                                                              for i in range(0, len(dec), 64))))
    return out


def key_assign_checks(rs, n):
    """The RELEASE_KEY tripwire (C4-1, C5-2, C5-4, C5-5): the plain ways of setting the key outside Release.lua's
    generated line are flagged; reads, comments and strings are not; crafted text finishes fast."""
    out = []
    gen, head = rs.public_line(n), "local ADDON_NAME, ns = ...\n"
    for label, text in (("its generated key line", head + gen + "\nns.RELEASE_NOTE = nil\n"),
                        ("a comment after the key line", head + gen + " -- note\n")):
        if rs.key_assign_problems("Release.lua", text):
            out.append(f"Release.lua with {label} refused")
    in_release = {
        "a second key on the same line": head + gen + "; " + gen + "\n",
        "a second key line": head + gen + "\n" + gen + "\n",
        ".n assigned later": head + gen + '\nns.RELEASE_KEY.n = "ff"\n',
        ".r2 assigned later, spaced": head + gen + '\nns . RELEASE_KEY . r2 = "ff"\n',
        ".ninv on the next line": head + gen + "\nns.RELEASE_KEY\n  .ninv = 3\n",
        "a bracketed field": head + gen + '\nns.RELEASE_KEY["n"] = "ff"\n',
        "a string key": head + gen + '\nns["RELEASE_KEY"] = {}\n',
        "a long-string key": head + gen + "\nns[ [[RELEASE_KEY]] ] = {}\n",
        "rawset": head + gen + '\nrawset(ns, "RELEASE_KEY", {})\n',
        "a hand-written key line": head + 'ns.RELEASE_KEY = { bytes = 128, n = "ff" }\n',
        # C6-1: Lua ends a line comment at a lone CR too.
        "a comment, a lone CR, then .n on the generated line": head + gen + ' -- x\rns.RELEASE_KEY.n = "ff"\n',
        "a comment, a lone CR, then a second key line": head + gen + " -- x\r" + gen + "\n",
    }
    for label, text in in_release.items():
        if not rs.key_assign_problems("Release.lua", text):
            out.append(f"Release.lua with {label} not flagged")
    for label, text, line in (("a lone CR", 'local x = 1 -- x\rns.RELEASE_KEY.n = "ff"\n', 2),
                              ("CRLF", 'local x = 1 -- x\r\nns.RELEASE_KEY.n = "ff"\r\n', 2),
                              ("lone CRs before it", 'local a = 1\rlocal b = 2\r-- c\rns.RELEASE_KEY.n = "ff"\r', 4),
                              ("a string ended by a lone CR", 'local s = "x\rns.RELEASE_KEY.n = "ff"\n', 2)):
        got = rs.code_problems("Late.lua", text.encode())
        if not any(f"line {line}:" in g for g in got):
            out.append(f"a key write after a line comment ended by {label} not flagged on line {line}: {got}")
    if rs.key_assign_problems("Release.lua", (head + gen + "\nns.RELEASE_NOTE = nil\n").replace("\n", "\r\n")):
        out.append("Release.lua with CRLF line ends refused")
    elsewhere = {
        "a key table": 'ns.RELEASE_KEY = { bytes = 128, n = "ff" }\n',
        ".n": 'ns.RELEASE_KEY.n = "ff"\n',
        "rawset": 'rawset(ns, "RELEASE_KEY", t)\n',
        "a table field": "local t = { RELEASE_KEY = 1 }\n",
    }
    for label, text in elsewhere.items():
        for rel in ("Core.lua", "TALOD_Archive/Archive.lua", "Frames.xml"):
            if not rs.code_problems(rel, text.encode()):
                out.append(f"{rel} with {label} not flagged")
    # C5-4: ordinary reads, comments and strings pass.
    reads = {
        "if not / ~= nil / == / an argument": 'if not ns.RELEASE_KEY then return end\nY(ns.RELEASE_KEY ~= nil)\n'
                                              'if a == ns.RELEASE_KEY then end\nreturn V(m, s, ns.RELEASE_KEY, step) == true\n',
        "local has = ... ~= nil": "local has = ns.RELEASE_KEY ~= nil\n",
        "local key = ns.RELEASE_KEY": "local key = ns.RELEASE_KEY\n",
        "and / or": "local n = ns.RELEASE_KEY and ns.RELEASE_KEY.n or nil\n",
        "a local named RELEASE_KEY": "local RELEASE_KEY = ns.RELEASE_KEY\n",
        "a line comment": "-- ns.RELEASE_KEY = set in Release.lua\nlocal x = 1\n",
        "a long comment": "--[==[\nns.RELEASE_KEY = x\nns.RELEASE_KEY.n = 1\n]==]\nlocal x = 1\n",
        "a string with =": 'print("RELEASE_KEY = " .. tostring(x))\n',
        "a string naming it": "local s = 'RELEASE_KEY'\n",
        "a long string": "local help = [[\nns.RELEASE_KEY = { ... }\n]]\n",
        "an escaped quote": 'local s = "say \\"RELEASE_KEY = x\\" here"\n',
    }
    for label, text in reads.items():
        got = rs.code_problems("Read.lua", text.encode())
        if got:
            out.append(f"an ordinary read flagged ({label}): {got}")
    if rs.code_problems("Frames.xml", b"<Ui><!-- ns.RELEASE_KEY = x --><Frame/></Ui>\n"):
        out.append("an XML comment naming RELEASE_KEY flagged")
    if not rs.code_problems("Late.lua", b'-- a comment\nlocal x = "RELEASE_KEY ="\nns.RELEASE_KEY.n = "ff"\n'):
        out.append("a write after a comment and a string not flagged")
    got = rs.code_problems("Late.lua", b'--[[ one\ntwo ]]\nlocal s = [[\n]]\nns.RELEASE_KEY.n = "ff"\n')
    if not any("line 5:" in g for g in got):
        out.append(f"line numbers wrong after multi-line comments and strings: {got}")
    # C5-2: tests/ is skipped only when no TOC or XML loads the file.
    if rs.code_problems("tests/scenarios_version.lua", b"ns.RELEASE_KEY = KEY\n"):
        out.append("a test file no TOC loads flagged for setting RELEASE_KEY")
    files = {"TALOD.toc": "## Title: x\n# tests\\skip.lua\nCore.lua\ntests\\Evil.lua\n",
             "TALOD_Archive/TALOD_Archive.toc": "..\\tests\\up.lua\n",
             "Frames.xml": '<Ui><Script file="tests/viaxml.lua"/></Ui>\n'}
    loaded = rs.toc_loaded(files.get, list(files) + ["tests/evil.lua"])
    if loaded != {"tests/evil.lua", "tests/up.lua", "tests/viaxml.lua"}:
        out.append(f"the tests/ files a TOC or XML loads are read wrong: {sorted(loaded)}")
    if not rs.code_problems("tests/Evil.lua", b"ns.RELEASE_KEY = KEY\n", loaded):
        out.append("a tests/ file the TOC loads not flagged for setting RELEASE_KEY")
    if rs.code_problems("notes.txt", b"ns.RELEASE_KEY.n = 1\n"):
        out.append("a file the game never runs flagged for naming RELEASE_KEY")
    out += crafted_checks(rs.code_problems)
    out += timing_mutants(rs)
    return out


def _der(tag, body):
    size = len(body)
    head = bytes([size]) if size < 128 else bytes([0x80 | ((size.bit_length() + 7) // 8)]) + size.to_bytes((size.bit_length() + 7) // 8, "big")
    return bytes([tag]) + head + body


def _der_int(x):
    body = x.to_bytes(max(1, (x.bit_length() + 7) // 8), "big")
    return _der(2, (b"\0" + body) if body[0] & 0x80 else body)


def _b64url(x):
    import base64
    return base64.urlsafe_b64encode(x.to_bytes((x.bit_length() + 7) // 8, "big")).rstrip(b"=").decode()


def _local_zip(name, payload, flags=0, method=0):
    """A zip local member header by hand (for the shapes zipfile won't write)."""
    import struct
    import zlib
    raw = name.encode()
    return (struct.pack("<4sHHHHHIIIHH", b"PK\x03\x04", 20, flags, method, 0, 0, zlib.crc32(payload) & 0xFFFFFFFF,
                        len(payload), len(payload), len(raw), 0) + raw + payload)


def format_checks(rs, found, key, p, q):
    """KG-1, KG-2, KG-3, KG-7: the key file and its numbers re-encoded, packed or split are caught by scan() (as
    every guard runs it), public data and ordinary files are not, and what can't be opened is refused."""
    import base64
    import bz2
    import gzip
    import json
    import lzma
    import zipfile
    out = []
    n, d, e = key["n"], key["d"], key["e"]
    key_text = rs.key_json(key)
    no_marker = "\n".join(line for line in key_text.splitlines() if rs.marker() not in line)
    kb = no_marker.encode()
    pkcs1 = _der(0x30, b"".join(_der_int(x) for x in (0, n, e, d, p, q, d % (p - 1), d % (q - 1), pow(q, -1, p))))
    alg = _der(0x30, _der(6, bytes.fromhex("2a864886f70d010101")) + b"\x05\x00")
    pkcs8 = _der(0x30, _der_int(0) + alg + _der(4, pkcs1))
    public = _der(0x30, _der_int(n) + _der_int(e))

    def pem(kind, der):
        return f"-----BEGIN {kind}-----\n" + wrap(base64.b64encode(der).decode(), 64) + f"\n-----END {kind}-----\n"

    def zipped(name, data, how=zipfile.ZIP_DEFLATED):
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w", how) as z:
            z.writestr(name, data)
        return buf.getvalue()

    def colon_hex(x, lead=True):
        raw = (b"\0" if lead else b"") + x.to_bytes((x.bit_length() + 7) // 8, "big")
        pairs = [f"{b:02x}" for b in raw]
        return "\n".join("    " + ":".join(pairs[i:i + 15]) + ":" for i in range(0, len(pairs), 15))

    dh, dd = f"{d:x}", str(d)
    noise = secrets.token_bytes(3000)
    must_hit = [
        ("UTF-16-LE key file", no_marker.encode("utf-16-le")), ("UTF-16 key file with BOM", no_marker.encode("utf-16")),
        ("UTF-16-BE key file", no_marker.encode("utf-16-be")), ("UTF-32 key file", no_marker.encode("utf-32")),
        ("base64 key file", base64.b64encode(kb)), ("base64 key file wrapped 76", wrap(base64.b64encode(kb).decode(), 76).encode()),
        ("base64url key file", base64.urlsafe_b64encode(kb)),
        ("base64 in a JSON string with \\n", json.dumps({"blob": wrap(base64.b64encode(kb).decode(), 64)}).encode()),
        ("gzip key file", gzip.compress(kb)), ("bzip2 key file", bz2.compress(kb)), ("xz key file", lzma.compress(kb)),
        ("deflate zip, neutral name", zipped("notes/backup.txt", kb)), ("stored zip, neutral name", zipped("a.txt", kb, zipfile.ZIP_STORED)),
        ("bzip2 zip", zipped("a.txt", kb, zipfile.ZIP_BZIP2)), ("lzma zip", zipped("a.txt", kb, zipfile.ZIP_LZMA)),
        ("zip inside a zip", zipped("outer.zip", zipped("inner.txt", kb))),
        ("base64 of a gzip", base64.b64encode(gzip.compress(kb))),
        ("UTF-16 base64", base64.b64encode(kb).decode().encode("utf-16")),
        ("zip glued after binary data", noise + zipped("x.bin", kb) + noise),
        ("gzip inside binary data", noise + gzip.compress(kb) + noise),
        ("PEM PKCS#1", pem("RSA PRIVATE KEY", pkcs1).encode()), ("PEM PKCS#8", pem("PRIVATE KEY", pkcs8).encode()),
        ("DER PKCS#1", pkcs1), ("DER PKCS#8", pkcs8), ("DER inside binary data", noise + pkcs1 + noise),
        ("d little-endian in binary data", noise + d.to_bytes(128, "little") + noise),
        ("p little-endian in binary data", noise + p.to_bytes(64, "little") + noise),
        ("q raw big-endian alone", q.to_bytes(64, "big")), ("d raw big-endian alone", d.to_bytes(128, "big")),
        ("JWK", json.dumps({"kty": "RSA", "n": _b64url(n), "e": "AQAB", "d": _b64url(d)}).encode()),
        ("JWK, p only", json.dumps({"kty": "RSA", "p": _b64url(p)}).encode()),
        ("openssl -text d", ("privateExponent:\n" + colon_hex(d) + "\nprime1:\n").encode()),
        ("openssl -text p", ("prime1:\n" + colon_hex(p) + "\nprime2:\n").encode()),
        ("openssl -text q, no leading 00", ("prime2:\n" + colon_hex(q, False) + "\nexponent1:\n").encode()),
        ("d hex split by -", "-".join(dh[i:i + 8] for i in range(0, len(dh), 8)).encode()),
        ("d hex split by :", ":".join(dh[i:i + 2] for i in range(0, len(dh), 2)).encode()),
        ("d decimal split by .", ".".join(dd[i:i + 3] for i in range(0, len(dd), 3)).encode()),
        ("d decimal split by /", "/".join(dd[i:i + 10] for i in range(0, len(dd), 10)).encode()),
        ("d hex split by |", "|".join(dh[i:i + 16] for i in range(0, len(dh), 16)).encode()),
        ("d hex across XML tags", "".join(f"<l>{dh[i:i + 32]}</l>\n" for i in range(0, len(dh), 32)).encode()),
        ("p hex across tags named in hex letters", "".join(f"<d>{f'{p:x}'[i:i + 16]}</d>" for i in range(0, 128, 16)).encode()),
        ("marker in lower case", rs.marker().lower().encode()),
        ("marker with underscores", rs.marker().replace("-", "_").encode()),
        ("marker split over lines", rs.marker().replace("SIGNING-", "SIGNING-\n    ").encode()),
        ("marker concatenated in Lua", ('"' + rs.marker().replace("SIGNING-", 'SIGNING-" ..\n "') + '"').encode()),
        ("marker spaced around dashes", rs.marker().replace("-", " - ").encode()),
        ("marker in UTF-16", rs.marker().encode("utf-16-le")),
        ("D field in upper case", ('{"D": "%s"}' % dd).encode()),
        # Audit round 2 (KH-2 .. KH-5)
        ("xxd of the key file", _xxd(kb).encode()), ("xxd -p of the key file", wrap(kb.hex(), 60).encode()),
        ("0x byte list of DER", ", ".join(f"0x{b:02x}" for b in pkcs1).encode()),
        ("\\x string of DER", "".join(f"\\x{b:02x}" for b in pkcs1).encode()),
        ("JSON byte array of DER", json.dumps(list(pkcs1)).encode()),
        ("Node Buffer JSON of DER", json.dumps({"type": "Buffer", "data": list(pkcs1)}).encode()),
        ("Python repr of DER bytes", repr(pkcs1).encode()),
        ("C array with ; and braces", ("{" + "; ".join(str(b) for b in pkcs1) + "}").encode()),
        ("base64 wrapped at 12", wrap(base64.b64encode(kb).decode(), 12).encode()),
        ("base64 split by Lua ..", " .. ".join('"%s"' % base64.b64encode(kb).decode()[i:i + 40]
                                               for i in range(0, len(base64.b64encode(kb)), 40)).encode()),
        ("zlib key file", __import__("zlib").compress(kb)),
        ("PDF FlateDecode stream", b"%PDF-1.4\n1 0 obj<</Filter/FlateDecode>>stream\n" + __import__("zlib").compress(kb)
         + b"\nendstream"),
        (".lzma key file", lzma.compress(kb, format=lzma.FORMAT_ALONE)),
        ("UTF-16 key inside a larger ASCII file", ("x" * 100000).encode() + no_marker.encode("utf-16-le") + b"y" * 100000),
        ("UTF-16 key inside binary data", noise + no_marker.encode("utf-16-le") + noise),
        # Audit round 2 (KH2-3, limbs)
        ("d's raw bytes as a JSON array, no separator after the last", json.dumps(list(d.to_bytes(128, "big"))).encode()),
        ("d's bytes as hex pairs split by ;", ";".join(f"{b:02x}" for b in d.to_bytes(128, "big")).encode()),
        ("d's bytes as [..] hex pairs", "".join(f"[{b:02x}]" for b in d.to_bytes(128, "big")).encode()),
        ("d in 24-bit limbs, little-endian Lua table", ("{" + ", ".join(str(x) for x in _limbs(d, 24)) + "}").encode()),
        ("d in 24-bit limbs, big-endian", ", ".join(str(x) for x in _limbs(d, 24)[::-1]).encode()),
        ("p in 32-bit hex words", ", ".join(f"0x{x:08x}" for x in _limbs(p, 32)).encode()),
    ]
    for label, data in must_hit:
        got = rs.scan("x.dat", data, found)
        if not any("contains the private signing key" in x or "private key number" in x for x in got):
            out.append(f"missed: {label}: {got[:2]}")
    gz = io.BytesIO()
    with gzip.GzipFile(filename=rs.key_file_name(), mode="wb", fileobj=gz, mtime=0) as g:
        g.write(b"{}")
    names = [("zip member named like the key", zipped(rs.key_file_name(), b"{}")),
             ("zip member named with the marker", zipped("backup/" + rs.marker().lower() + ".txt", b"{}")),
             ("gzip named like the key", gz.getvalue())]
    for label, data in names:
        got = rs.scan("backup.bin", data, found)
        if not any("file name looks like a signing key" in x for x in got):
            out.append(f"missed: {label}: {got[:2]}")
    must_miss = [
        ("PEM public key", pem("PUBLIC KEY", public).encode()), ("DER public key", public),
        ("gzip of random text", gzip.compress(secrets.token_hex(4000).encode())),
        ("zip of ordinary files", zipped("Core.lua", b"local x = 1\n" * 500)),
        ("base64 of random bytes", base64.b64encode(secrets.token_bytes(6000))),
        ("random binary", secrets.token_bytes(300_000)),
        ("UTF-16 ordinary text", ("local guild loot = 1\n" * 2000).encode("utf-16")),
        ("the marker's words as prose", f"the {rs.name()} private signing key stays on this PC".encode()),
        ("another key's DER", _der(0x30, b"".join(_der_int(x) for x in (0, rs.new_key()["d"])))),
        ("dashed UUIDs", "\n".join(f"{secrets.token_hex(4)}-{secrets.token_hex(2)}-{secrets.token_hex(2)}-"
                                   f"{secrets.token_hex(2)}-{secrets.token_hex(6)}" for _ in range(3000)).encode()),
        ("dotted version numbers", " ".join(f"{secrets.randbelow(99)}.{secrets.randbelow(99)}.{secrets.randbelow(999)}"
                                           for _ in range(5000)).encode()),
        ("colon-separated MACs", "\n".join(":".join(secrets.token_hex(1) for _ in range(6)) for _ in range(5000)).encode()),
        ("7z magic deep inside other data", secrets.token_bytes(5000) + b"7z\xbc\xaf\x27\x1c" + secrets.token_bytes(500)),
        ("the guard's own .pyc", _pyc(TOOLS / "release_sign.py")),
        ("a .pyc with the 7z magic early", b"\xf3\r\r\n" + secrets.token_bytes(12) + b"7z\xbc\xaf\x27\x1c" + secrets.token_bytes(500)),
        ("xxd of ordinary text", _xxd(("local guild loot = 1\n" * 300).encode()).encode()),
        ("byte list of random bytes", ", ".join(f"0x{b:02x}" for b in secrets.token_bytes(400)).encode()),
    ]
    for label, data in must_miss:
        got = rs.scan("x.dat", data, found)
        if got:
            out.append(f"flagged what is not the key: {label}: {got[:2]}")
    # What can't be opened is refused, never skipped.
    refuse = [
        ("an encrypted zip member", _local_zip("a.txt", secrets.token_bytes(400), flags=1, method=8)),
        ("a zip method it can't read", _local_zip("a.txt", secrets.token_bytes(400), method=99)),
        ("a zip method it can't read, non-ASCII name", _local_zip("schlüssel.txt", secrets.token_bytes(400), method=99)),
        ("a 7z archive", b"7z\xbc\xaf\x27\x1c" + secrets.token_bytes(500)),
        ("a RAR archive", b"Rar!\x1a\x07\x01\x00" + secrets.token_bytes(500)),
        ("a zstd stream (a .tar.zst backup)", b"\x28\xb5\x2f\xfd" + secrets.token_bytes(500)),
        ("an LZ4 frame", b"\x04\x22\x4d\x18" + secrets.token_bytes(500)),
        ("an LZ4 legacy frame", b"\x02\x21\x4c\x18" + secrets.token_bytes(500)),
        ("a CAB archive", b"MSCF\x00\x00\x00\x00" + secrets.token_bytes(500)),
        ("a 7z archive behind a 1 KB stub", secrets.token_bytes(1000) + b"7z\xbc\xaf\x27\x1c" + secrets.token_bytes(500)),
        ("a gzip bomb (over the stream cap)", gzip.compress(b"\0" * (rs.DECODE_STREAM_CAP + 4096))),
        ("nesting deeper than the cap", _nest(kb, rs.DECODE_DEPTH + 2)),
    ]
    for label, data in refuse:
        got = rs.scan("x.dat", data, found)
        if not any("can't check" in x for x in got):
            out.append(f"not refused: {label}: {got[:2]}")
    # KH2-5: an unterminated bytes literal full of escapes is linear (it backtracked exponentially).
    # Run apart with a time limit, so a regression fails here instead of hanging the whole run.
    import subprocess
    with tempfile.TemporaryDirectory() as tmp:
        sample = pathlib.Path(tmp) / "x.py"
        sample.write_bytes(b"x = b'" + b"\\x41" * 40 + b"\n" + b"y = 1\n" * 10)
        probe = (f"import sys, time; sys.path.insert(0, {str(pathlib.Path(rs.__file__).parent)!r}); import release_sign as rs\n"
                 f"found = rs.KeyMatcher([rs.marker().encode()], [{key['n']}])\n"
                 f"data = open({str(sample)!r}, 'rb').read(); t = time.perf_counter(); rs.scan('x.py', data, found)\n"
                 "print(time.perf_counter() - t)\n")
        try:
            r = subprocess.run([sys.executable, "-I", "-c", probe], capture_output=True, text=True, timeout=20,
                               creationflags=0x08000000 if os.name == "nt" else 0)
            took = float(r.stdout.strip() or "inf")
            if took > 1.0:
                out.append(f"an unterminated bytes literal took {took:.1f} s to scan (want under 1 s): {r.stderr[-300:]}")
        except subprocess.TimeoutExpired:
            out.append("an unterminated bytes literal did not finish scanning in 20 s (backtracking)")
    # A key hidden past the size caps of an archive (a big decoy member first) is still caught.
    big = zipped("big.bin", secrets.token_bytes(2_000_000), zipfile.ZIP_STORED)
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("big.bin", secrets.token_bytes(3_000_000))
        z.writestr("small.txt", kb)
    for label, data in (("key after a 3 MB member", buf.getvalue()), ("key after 2 MB of stored data", big + gzip.compress(kb))):
        if not any("contains the private signing key" in x for x in rs.scan("x.zip", data, found)):
            out.append(f"missed: {label}")
    return out


def _limbs(x, width):
    """x as little-endian limbs of `width` bits (Signature.lua keeps its numbers in 24-bit limbs)."""
    out = []
    while x:
        out.append(x & ((1 << width) - 1))
        x >>= width
    return out


def _pyc(path):
    import py_compile
    with tempfile.TemporaryDirectory() as tmp:
        out = pathlib.Path(tmp) / "x.pyc"
        py_compile.compile(str(path), cfile=str(out), doraise=True)
        return out.read_bytes()


def _xxd(data):
    """xxd's default dump: offset, eight groups of two bytes, the text column."""
    lines = []
    for i in range(0, len(data), 16):
        row = data[i:i + 16]
        groups = " ".join(row[j:j + 2].hex() for j in range(0, len(row), 2))
        text = "".join(chr(b) if 32 <= b < 127 else "." for b in row)
        lines.append(f"{i:08x}: {groups:<40}  {text}")
    return "\n".join(lines) + "\n"


def _nest(data, depth):
    import gzip
    for _ in range(depth):
        data = gzip.compress(data)
    return data


def problems():
    sys.path.insert(0, str(TOOLS))
    import release_sign as rs
    out = []
    env = rs.name().upper() + "_SIGNING_KEY"
    saved = {"env": os.environ.get(env), "pins": rs.pins, "git_text": rs._git_text, "release": rs.RELEASE}
    real_open, real_io_open = builtins.open, io.open
    with tempfile.TemporaryDirectory() as tmp:
        key_file = pathlib.Path(tmp) / rs.key_file_name()
        os.environ[env] = str(key_file)
        try:
            key = rs.new_key()
            key_file.write_text(rs.key_json(key), encoding="utf-8")
            before = sorted(os.listdir(tmp))
            n, d = key["n"], key["d"]
            p, q = factors(key)
            if not p or p * q != n:
                return ["bad throwaway key"]
            # Only the throwaway key is in sight: pinned, and no Release.lua or git text.
            pinned = [n]
            rs.pins = lambda: pinned
            rs._git_text = lambda spec: None
            rs.RELEASE = pathlib.Path(tmp) / "no-Release.lua"
            target = os.path.normcase(str(key_file.resolve()))

            def guarded(opener):
                def open_(file, *args, **kwargs):
                    if isinstance(file, (str, bytes, os.PathLike)):
                        if os.path.normcase(os.path.abspath(os.fsdecode(file))) == target:
                            raise Opened(file)
                    return opener(file, *args, **kwargs)
                return open_

            builtins.open, io.open = guarded(real_open), guarded(real_io_open)
            try:
                found = rs.needles()
                if not (isinstance(found, rs.KeyMatcher) and found.n == n and not found.unusable):
                    return out + ["the guard did not use the pinned public key"] + repo_checks(rs)
                hx_len, dc_len = len(f"{n:x}"), len(str(n))
                k0 = found.keys[0]
                if not (set(range(dc_len - 5, dc_len + 1)) <= k0["d_dec"] and set(range(hx_len - 4, hx_len + 1)) <= k0["d_hex"]):
                    out.append("the size window for d is narrower than d can be (5 decimal / 4 hex digits under n)")
                words = " ".join(secrets.choice(["the", "guild", "loot", "fish", "sell", "junk"]) for _ in range(250000))
                big = (words + "\n" + str(d) + "\n").encode()
                if len(big) < 1_000_000 or not found.hits(big):
                    out.append("d at the end of a file over 1 MB not caught")
                both = ('ns.RELEASE_KEY = { bytes = 128, n = "%x" }\nns.RELEASE_KEY = { bytes = 128, n = "%x" }\n'
                        % (n, d))
                if rs.release_ns(both) != [n, d]:
                    out.append("two key lines in Release.lua: not both read")
                for bad_n in ("f", "zz", "1" * 300):
                    line = 'ns.RELEASE_KEY = { bytes = 128, n = "%s" }' % bad_n
                    if any(rs.usable_n(x) for x in rs.release_ns(line)):
                        out.append(f"a key line with n = {bad_n[:8]}... counted as a usable public key")
                out += key_assign_checks(rs, n)
                spaced = " ".join(secrets.token_hex(2) for _ in range(25_000)).encode()
                if found.hits(spaced):
                    out.append("flagged what is not the key: 125 KB of spaced hex")
                took = cheapest(lambda: found.hits(spaced), 5)
                if took > 5:
                    out.append(f"125 KB of spaced hex took {took:.1f} s (want under 5 s)")
                padded = ("\n".join(secrets.token_hex(32).ljust(400) for _ in range(1000))).encode()
                if found.hits(padded):
                    out.append("flagged what is not the key: 400 KB of padded hex lines")
                took = cheapest(lambda: found.hits(padded), 5)
                if took > 5:
                    out.append(f"400 KB of padded hex lines took {took:.1f} s (want under 5 s)")
                # Memory stays bounded on long blank runs: spaces between two digits, blank lines, short lines.
                import tracemalloc
                for label, blob in (("2 MB of spaces between two digits", b"1" + b" " * 2_000_000 + b"2"),
                                    ("2 MB of blank lines", b"\n" * 2_000_000),
                                    ("2 MB of CRLF blank lines", b"\r\n" * 1_000_000),
                                    ("2 MB of indented blank lines", b"  \n" * 700_000),
                                    ("2 MB of short lines", b"zz\n" * 700_000),
                                    ("2 MB of prefixed short lines", b"-- x\n" * 400_000),
                                    ("2 MB of numbered short lines", b"12: y\n" * 350_000)):
                    tracemalloc.start()
                    try:
                        if found.hits(blob):
                            out.append(f"flagged what is not the key: {label}")
                        peak = tracemalloc.get_traced_memory()[1]
                    finally:
                        tracemalloc.stop()
                    if peak > 64 * 2 ** 20:
                        out.append(f"{label}: {peak / 2 ** 20:.0f} MB peak (want under 64 MB)")
                binary = secrets.token_bytes(200_000) + f"{d:x}".encode() + secrets.token_bytes(200_000)
                if not found.hits(binary):
                    out.append("d inside binary data not caught")
                copied = rs.key_json(key)
                no_marker = "\n".join(line for line in copied.splitlines() if rs.marker() not in line)
                must_hit = [("copied key file", copied), ("key file without its marker", no_marker)]
                must_hit += shapes("d", d, 256) + shapes("p", p, 128) + shapes("q", q, 128)
                must_miss = [
                    ("public n decimal", str(n)), ("public n hex", f"{n:x}"), ("Release.lua key line", rs.public_line(n)),
                    ("d + 1", str(d + 1)), ("d - 1 hex", f"{d - 1:x}"), ("p + 2", str(p + 2)), ("q hex - 2", f"{q - 2:x}"),
                    ("n - 1", str(n - 1)), ("random hex", secrets.token_hex(300)),
                    ("random decimal", str(secrets.randbits(2048))), ("random wrapped", wrap(secrets.token_hex(400), 64)),
                    ("another key's d", str(rs.new_key()["d"])),
                    ("d padded, one digit changed", wrap(str(d)[:-1] + str((int(str(d)[-1]) + 1) % 10), 64)),
                ]
                for label, text in must_hit:
                    if not found.hits(text.encode("utf-8")):
                        out.append(f"missed: {label}")
                for label, text in must_miss:
                    if found.hits(text.encode("utf-8")):
                        out.append(f"flagged what is not the key: {label}")
                out += format_checks(rs, found, key, p, q)

                # Checksum floods: sha256 and sha512 lists (bare, with names, two per line, padded), which
                # hit the p / q and d sizes, must be cheap and never reach the exact test.
                h256 = lambda: hashlib.sha256(secrets.token_bytes(8)).hexdigest()
                h512 = lambda: hashlib.sha512(secrets.token_bytes(8)).hexdigest()
                floods = [
                    ("5,000 sha256 with names", "\n".join(h256() + "  f%d.lua" % i for i in range(5000))),
                    ("5,000 bare sha256", "\n".join(h256() for _ in range(5000))),
                    ("5,000 bare sha512", "\n".join(h512() for _ in range(5000))),
                    ("2,500 sha512 pairs per line", "\n".join(h512() + " " + h512() for _ in range(2500))),
                    ("2,000 sha512 padded lines", "\n".join(h512().ljust(300) for _ in range(2000))),
                    ("3,000 sha512 in a JSON list", "[" + ",\n".join('"%s"' % h512() for _ in range(3000)) + "]"),
                ]
                for label, text in floods:
                    found.exact_tests = 0
                    data = text.encode("utf-8")
                    if found.hits(data):
                        out.append(f"flagged what is not the key: {label}")
                    exact = found.exact_tests
                    took = cheapest(lambda: found.hits(data), 3.0)
                    found.exact_tests = exact
                    if took > 3.0:
                        out.append(f"{label}: {took:.2f} s (want under 3 s)")
                    if found.exact_tests:
                        out.append(f"{label} reached the exact test {found.exact_tests} times (want 0)")

                # The largest tracked files (data tables a generator writes) stay well under the time a commit
                # can wait: each under 10 s. Nothing is ever skipped, so a slow file would only slow commits.
                import subprocess
                listed = subprocess.run(["git", "-C", str(TOOLS.parent), "ls-files", "-z"], capture_output=True)
                if listed.returncode == 0:
                    files = [TOOLS.parent / f for f in listed.stdout.decode("utf-8").split("\0") if f]
                    files = sorted((f for f in files if f.is_file()), key=lambda f: f.stat().st_size, reverse=True)[:6]
                    for f in files:
                        data = f.read_bytes()
                        took = cheapest(lambda: found.hits(data), 10)
                        if took > 10:
                            out.append(f"{f.name} ({f.stat().st_size // 1024} KB) took {took:.1f} s to scan (want under 10 s)")

                if not rs.scan("backup/TALOD_KEY_FINGERPRINT.json", b"{}", found):
                    out.append("an old fingerprint file's name not caught")
                if not rs.scan("notes.json", ('{"marker": "%s"}' % rs.old_fingerprint_marker()).encode(), found):
                    out.append("an old fingerprint file's marker not caught")
                renamed = rs.scan("notes/backup.txt", no_marker.encode("utf-8"), found)
                if not any("contains the private signing key" in x for x in renamed):
                    out.append(f"renamed copy not caught: {renamed}")
                if not rs.scan("x/" + rs.key_file_name(), b"{}", found):
                    out.append("key file name not caught")
                if rs.scan("Release.lua", rs.public_line(n).encode("utf-8"), found):
                    out.append("Release.lua's public key line flagged")

                # No public key at all: every scan is refused, and the private key is still not opened.
                pinned.clear()
                found = rs.needles()
                refused = rs.scan("Core.lua", b"local x = 1", found)
                if not found.unusable or not any("can't check" in x for x in refused):
                    out.append(f"with no public key the guard does not refuse: {refused}")
            except Opened:
                out.append("the guard opened the private key")
            finally:
                builtins.open, io.open = real_open, real_io_open
            if sorted(os.listdir(tmp)) != before:
                out.append(f"something was written next to the key: {sorted(set(os.listdir(tmp)) - set(before))}")
        finally:
            builtins.open, io.open = real_open, real_io_open
            rs.pins, rs._git_text, rs.RELEASE = saved["pins"], saved["git_text"], saved["release"]
            if saved["env"] is None:
                os.environ.pop(env, None)
            else:
                os.environ[env] = saved["env"]
    return out + repo_checks(rs)


def repo_checks(rs):
    """The guard as the git hooks run it, in a scratch repository with throwaway keys."""
    import shutil
    import subprocess
    out = []
    tools = TOOLS
    var = rs.name().upper() + "_ALLOW_KEY_CHANGE"
    with tempfile.TemporaryDirectory() as tmp:
        repo = pathlib.Path(tmp) / "repo"
        (repo / "tools").mkdir(parents=True)
        shutil.copy(tools / "release_sign.py", repo / "tools" / "release_sign.py")
        shutil.copy(tools.parent / "Brand.lua", repo / "Brand.lua")
        key, other, third = rs.new_key(), rs.new_key(), rs.new_key()
        release = lambda k: "local ADDON_NAME, ns = ...\n" + rs.public_line(k["n"]) + "\nns.RELEASE_NOTE = nil\n"
        # The signing-key path points at a real throwaway key file: the guard must never open it (checked by
        # its access time and by it being the only file there).
        keydir = pathlib.Path(tmp) / "keys"
        keydir.mkdir()
        key_file = keydir / rs.key_file_name()
        key_file.write_text(rs.key_json(key), encoding="utf-8")
        os.utime(key_file, (1_000_000_000, 1_000_000_000))
        env = dict(os.environ, **{rs.name().upper() + "_SIGNING_KEY": str(key_file)})
        env.pop(var, None)
        allow = dict(env, **{var: "1"})

        def run(*args, **kw):
            if args[:2] == ("git", "commit"):           # the guard is run by hand here, not by the hooks
                args = args[:2] + ("--no-verify",) + args[2:]
            return subprocess.run(args, cwd=repo, env=kw.get("env", env), capture_output=True, text=True,
                                  input=kw.get("input"))

        def text(r):
            return (r.stderr or r.stdout)[-400:]

        pin_file = repo / ".git" / f"{rs.name().lower()}-public-keys.txt"

        def pinned():
            """The pinned keys as plain UTF-8 hex lines (what the guard writes); None when it is anything else."""
            try:
                return [int(w, 16) for w in pin_file.read_bytes().decode("ascii").split()]
            except FileNotFoundError:
                return []
            except (OSError, ValueError):
                return None

        run("git", "init", "-q")
        run("git", "config", "user.email", "t@example.invalid")
        run("git", "config", "user.name", "t")
        (repo / "Release.lua").write_text(release(key), encoding="utf-8")
        run("git", "add", "-A")
        run("git", "commit", "-q", "-m", "base")
        run(sys.executable, "tools/release_sign.py", "install-hooks")   # the tree guard refuses without them
        branch = run("git", "symbolic-ref", "--short", "HEAD").stdout.strip()
        guard = [sys.executable, "tools/release_sign.py", "guard", "--staged"]

        # 0. The first run pins HEAD's public key in .git.
        r = run(sys.executable, "tools/release_sign.py", "guard")
        if r.returncode != 0:
            out.append("clean scratch repository refused: " + text(r))
        if pinned() != [key["n"]]:
            out.append(f"the first run did not pin HEAD's public key ({len(pinned())} pinned)")

        # 0b. The pin file saved with a byte-order mark (UTF-8, UTF-16) still pins its first key; a line it can't
        #     read refuses every check (never silently skipped, never seeded over).
        pin_text = pin_file.read_bytes() if pin_file.exists() else b"%x\n" % key["n"]
        (repo / "notes.txt").write_text(wrap(str(key["d"]), 64), encoding="utf-8")
        run("git", "add", "notes.txt")
        for label, data in (("UTF-8 BOM", b"\xef\xbb\xbf" + pin_text),
                            ("UTF-16 BOM", pin_text.decode("ascii").encode("utf-16")),
                            ("CRLF", pin_text.replace(b"\n", b"\r\n"))):
            pin_file.write_bytes(data)
            (repo / "Release.lua").write_text(release(third), encoding="utf-8")   # HEAD keeps the key
            r = run(*guard)
            if r.returncode == 0 or "contains the private signing key" not in r.stderr:
                out.append(f"a pin file with a {label} lost its key: " + text(r))
            if "public-keys.txt" in r.stderr:
                out.append(f"a pin file with a {label} was not read cleanly: " + text(r))
            (repo / "Release.lua").write_text(release(key), encoding="utf-8")
        bad_pins = (("a line that is not a key", pin_text + b"not-a-key\n", "line 2 ('not-a-key') is not a hex number"),
                    ("a short n", b"ff\n" + pin_text, "line 1 ('ff') is a 8-bit number"),
                    ("only a bad line", b"zz\n", "line 1 ('zz') is not a hex number"),
                    ("bytes that are not text", b"\xff\xff\xfe\x00\x81\n", "is not UTF-8 or UTF-16 text"))
        for label, data, says in bad_pins:
            pin_file.write_bytes(data)
            r = run(*guard)
            if r.returncode == 0 or says not in r.stderr or "Correct or delete that line by hand" not in r.stderr:
                out.append(f"a pin file with {label} is not refused with what is wrong and how to fix it: " + text(r))
            if var + "=1 if" in r.stderr:
                out.append(f"a pin file with {label}: the refusal suggests the override variable")
            if pin_file.read_bytes() != data:
                out.append(f"a pin file with {label} was changed by the guard")
        # The override never writes to a pin file the guard can't read: refused, file untouched.
        for label, data, says in bad_pins[:3]:
            pin_file.write_bytes(data)
            (repo / "Release.lua").write_text(release(third), encoding="utf-8")
            run("git", "add", "Release.lua")
            r = run(*guard, env=allow)
            if r.returncode == 0 or "fix the pin file first" not in r.stderr:
                out.append(f"an allowed key change with a pin file with {label} is not refused: " + text(r))
            if pin_file.read_bytes() != data:
                out.append(f"an allowed key change wrote to a pin file with {label}")
            run("git", "reset", "-q", "--", "Release.lua")
            (repo / "Release.lua").write_text(release(key), encoding="utf-8")
        # A pin write that fails says why and how to fix it (here: a folder where the temporary file goes).
        pin_file.write_bytes(pin_text)
        (repo / "Release.lua").write_text(release(third), encoding="utf-8")
        run("git", "add", "Release.lua")
        tmp_dir = pin_file.with_name(pin_file.name + ".tmp")
        tmp_dir.mkdir()
        (tmp_dir / "x").write_text("x", encoding="utf-8")
        r = run(*guard, env=allow)
        if (r.returncode == 0 or "could not be pinned: the pin file" not in r.stderr or "can't be written" not in r.stderr
                or "then try again" not in r.stderr):
            out.append("a failed pin write does not say why and how to fix it: " + text(r))
        if pin_file.read_bytes() != pin_text:
            out.append("a failed pin write changed the pin file")
        shutil.rmtree(tmp_dir)
        run("git", "reset", "-q", "--", "Release.lua")
        (repo / "Release.lua").write_text(release(key), encoding="utf-8")
        # install-hooks fails on a pin file it can't read.
        pin_file.write_bytes(bad_pins[0][1])
        r = run(sys.executable, "tools/release_sign.py", "install-hooks")
        if r.returncode == 0 or "pin file can't be used" not in r.stderr:
            out.append("install-hooks does not fail on a bad pin file: " + text(r))
        # The hooks stay installed (the tree guard refuses without them); the scratch commits pass --no-verify
        # and the steps run the guard directly.
        pin_file.write_bytes(pin_text)
        run("git", "reset", "-q")
        (repo / "notes.txt").unlink()
        r = run(sys.executable, "tools/release_sign.py", "guard")
        if r.returncode != 0 or pinned() != [key["n"]]:
            out.append("restoring the pin file did not give a clean guard: " + text(r))

        # 1. Staged: Release.lua swapped to another key, and the real key's d in a file.
        (repo / "Release.lua").write_text(release(other), encoding="utf-8")
        (repo / "notes.txt").write_text(wrap(str(key["d"]), 64), encoding="utf-8")
        run("git", "add", "-A")
        r = run(*guard)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr or "changes Release.lua's public key" not in r.stderr:
            out.append("staged change of Release.lua's key let the key through: " + text(r))
        if pinned() != [key["n"]]:
            out.append("a refused key change was pinned")
        # The pin file as UTF-16 without a final newline: an allowed change writes it again as UTF-8 lines.
        pin_file.write_bytes(("%x" % key["n"]).encode("utf-16"))
        r = run(*guard, env=allow)
        if pin_file.read_bytes() != b"%x\n%x\n" % (key["n"], other["n"]):
            out.append("an allowed key change did not write the pin file again as UTF-8 lines with a final newline")
            pin_file.write_bytes(b"%x\n%x\n" % (key["n"], other["n"]))     # so the later steps still mean something
        if list(pin_file.parent.glob(pin_file.name + ".*")):
            out.append("an allowed key change left a temporary pin file behind")
        if r.returncode == 0 or "Release.lua's public key" in r.stderr or "contains the private signing key" not in r.stderr:
            out.append("with the key change allowed, the key copy must still be refused and the change not: " + text(r))
        if pinned() != [key["n"], other["n"]]:
            out.append("an allowed key change did not pin the new key next to the old one")
        if var not in r.stderr:
            out.append("an allowed key change says nothing")
        run("git", "reset", "-q")
        run("git", "checkout", "-q", "--", "Release.lua")

        # 2. Unstaged edit of Release.lua; the staged file carries d.
        (repo / "Release.lua").write_text(release(third), encoding="utf-8")
        run("git", "add", "notes.txt")
        r = run(*guard)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("an unstaged edit of Release.lua let the key through: " + text(r))

        # 3. guard_tree sees the working-tree change of the key (third is not pinned).
        r = run(sys.executable, "tools/release_sign.py", "guard")
        if r.returncode == 0 or "changes Release.lua's public key" not in r.stderr:
            out.append("guard (tree) does not refuse an unpinned public key in the working tree: " + text(r))
        run("git", "checkout", "-q", "--", "Release.lua")
        run("git", "reset", "-q")
        (repo / "notes.txt").unlink()

        # 4. Staged removal of Release.lua, and a key line that is not a key, are refused, not a crash.
        run("git", "rm", "-q", "Release.lua")
        r = run(*guard)
        if r.returncode == 0 or "removes Release.lua's public key" not in r.stderr:
            out.append("a staged removal of Release.lua is not refused: " + text(r))
        run("git", "reset", "-q")
        run("git", "checkout", "-q", "--", "Release.lua")
        for bad_n in ("f", "zz"):
            (repo / "Release.lua").write_text('ns.RELEASE_KEY = { bytes = 128, n = "%s" }\n' % bad_n, encoding="utf-8")
            run("git", "add", "Release.lua")
            r = run(*guard, env=allow)
            if r.returncode == 0 or "Traceback" in r.stderr or "is not a 1024-bit public key" not in r.stderr:
                out.append(f"a key line with n = {bad_n} is not refused cleanly: " + text(r))
            run("git", "reset", "-q")
            run("git", "checkout", "-q", "--", "Release.lua")

        # 5. A key swapped in a commit that bypassed the guard (no hooks here: as a shallow clone, an amended
        #    base or --no-verify would leave it): the pinned key still recognizes the old key's d.
        base = run("git", "rev-parse", "HEAD").stdout.strip()

        def commit(msg):
            run("git", "add", "-A")
            run("git", "commit", "-q", "-m", msg)
            return run("git", "rev-parse", "HEAD").stdout.strip()

        (repo / "Release.lua").write_text(release(third), encoding="utf-8")
        commit("swap the key, guard bypassed")
        (repo / "leak.txt").write_text(wrap(f"{key['d']:x}", 72), encoding="utf-8")
        run("git", "add", "leak.txt")
        r = run(*guard)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("after a bypassed key swap the old key's d got through: " + text(r))
        r = run(sys.executable, "tools/release_sign.py", "guard")
        if r.returncode == 0 or "HEAD: changes Release.lua's public key" not in r.stderr:
            out.append("guard (tree) does not refuse an unpinned key in HEAD: " + text(r))
        run("git", "reset", "-q", "--hard", base)
        if len(pinned() or []) == 3:
            out.append("a refused key change was pinned (third key)")

        # The push path (pre-push input on stdin; this repository has no remote).
        def push(tip, ref="refs/heads/x", remote=None):
            line = f"{ref} {tip} {ref} {remote or base}\n"
            return run(sys.executable, "tools/release_sign.py", "guard", "--push", input=line)

        # 6. Delete Release.lua, then re-add it with another key plus the old key's d.
        (repo / "Release.lua").unlink()
        commit("drop release file")
        (repo / "Release.lua").write_text(release(third), encoding="utf-8")
        (repo / "data.txt").write_text(wrap(f"{key['d']:x}", 40), encoding="utf-8")
        tip = commit("data")
        r = push(tip)
        if (r.returncode == 0 or "removes Release.lua's public key" not in r.stderr
                or "changes Release.lua's public key" not in r.stderr or "contains the private signing key" not in r.stderr):
            out.append("push: delete then re-add Release.lua let the key through: " + text(r))
        run("git", "reset", "-q", "--hard", base)

        # 7. An orphan root (no history at all) with another key and the old key's d, pushed as a new branch.
        run("git", "checkout", "-q", "--orphan", "fresh")
        (repo / "Release.lua").write_text(release(third), encoding="utf-8")
        (repo / "data.txt").write_text(wrap(str(key["d"]), 80, "\r\n"), encoding="utf-8")
        tip = commit("fresh start")
        r = push(tip, "refs/heads/fresh", "0" * 40)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("push: an orphan root with another key let the old key's d through: " + text(r))
        run("git", "checkout", "-q", "-f", branch)
        run("git", "reset", "-q", "--hard", base)
        run("git", "clean", "-qfd")

        # 8. A tag pointing at a blob (and an annotated tag of it) carrying d.
        blob_src = pathlib.Path(tmp) / "blob.txt"
        blob_src.write_text(wrap(str(key["d"]), 64), encoding="utf-8")
        blob = run("git", "hash-object", "-w", str(blob_src)).stdout.strip()
        r = push(blob, "refs/tags/b", "0" * 40)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("push: a tag pointing at a blob with d not caught: " + text(r))
        run("git", "tag", "-a", "-m", "data", "tb", blob)
        tag = run("git", "rev-parse", "tb").stdout.strip()
        r = push(tag, "refs/tags/tb", "0" * 40)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("push: an annotated tag of a blob with d not caught: " + text(r))
        msg_file = pathlib.Path(tmp) / "tagmsg.txt"
        msg_file.write_text("release notes\n\n" + wrap(f"{key['d']:x}", 64) + "\n", encoding="utf-8")
        run("git", "tag", "-a", "-F", str(msg_file), "tm", base)
        tag = run("git", "rev-parse", "tm").stdout.strip()
        r = push(tag, "refs/tags/tm", "0" * 40)
        if r.returncode == 0 or "message: contains the private signing key" not in r.stderr:
            out.append("push: d in an annotated tag's message not caught: " + text(r))

        # 9. A key copy brought in only by a merge commit, and one in a commit message.
        run("git", "checkout", "-q", "-b", "side")
        (repo / "side.txt").write_text("side", encoding="utf-8")
        commit("side")
        run("git", "checkout", "-q", "-")
        (repo / "main.txt").write_text("main", encoding="utf-8")
        commit("main")
        run("git", "merge", "-q", "--no-ff", "--no-commit", "side")
        (repo / "merged.txt").write_text(str(key["d"]), encoding="utf-8")
        tip = commit("merge side")
        r = push(tip)
        if r.returncode == 0 or "merged.txt: contains the private signing key" not in r.stderr:
            out.append("push: a key copy only in a merge commit not caught: " + text(r))
        run("git", "reset", "-q", "--hard", base)
        (repo / "plain.txt").write_text("plain", encoding="utf-8")
        tip = commit("notes\n\n" + wrap(f"{key['d']:x}", 64))
        r = push(tip)
        if r.returncode == 0 or "commit object: contains the private signing key" not in r.stderr:
            out.append("push: a key number in a commit message not caught: " + text(r))
        run("git", "reset", "-q", "--hard", base)

        # 10. A clean push of new commits (a real range, with an allowed and pinned key change in it) passes.
        (repo / "plain.txt").write_text("plain", encoding="utf-8")
        commit("plain")
        (repo / "Release.lua").write_text(release(other), encoding="utf-8")     # pinned in step 1
        tip = commit("other key, pinned")
        r = push(tip)
        if r.returncode != 0:
            out.append("push of clean commits refused: " + text(r))
        if run("git", "rev-list", "--count", f"{base}..{tip}").stdout.strip() != "2":
            out.append("the clean push test did not push two commits")
        run("git", "reset", "-q", "--hard", base)

        # 11. C4-1 through the hooks' entry points: a second key line in Release.lua, and .n set in another Lua
        #     file, are refused at commit, at push and by the tree guard, and the override does not let them pass.
        (repo / "Release.lua").write_text(release(key) + rs.public_line(other["n"]) + "\n", encoding="utf-8")
        (repo / "Late.lua").write_text('local _, ns = ...\nns.RELEASE_KEY.n = "%x"\n' % other["n"], encoding="utf-8")
        run("git", "add", "-A")
        for label, env_ in (("", env), (" with the override set", allow)):
            r = run(*guard, env=env_)
            if (r.returncode == 0 or "Release.lua, line 4: a second release key line" not in r.stderr
                    or "Late.lua, line 2: sets RELEASE_KEY" not in r.stderr):
                out.append(f"commit: a second key line or a later .n is not refused{label}: " + text(r))
        r = run(sys.executable, "tools/release_sign.py", "guard")
        if r.returncode == 0 or "Late.lua, line 2: sets RELEASE_KEY" not in r.stderr:
            out.append("guard (tree) does not refuse .n set in another Lua file: " + text(r))
        tip = commit("second key, bypassed")
        r = push(tip)
        if (r.returncode == 0 or "a second release key line" not in r.stderr
                or "Late.lua, line 2: sets RELEASE_KEY" not in r.stderr):
            out.append("push: a second key line or a later .n is not refused: " + text(r))
        run("git", "reset", "-q", "--hard", base)
        run("git", "clean", "-qfd")

        # 12. C4-2: a type change (a symlink replaced by a regular file holding d) is scanned at commit and push.
        target = run("git", "hash-object", "-w", "--stdin", input="Release.lua").stdout.strip()
        run("git", "update-index", "--add", "--cacheinfo", f"120000,{target},link.txt")
        run("git", "commit", "-q", "-m", "a link")
        link_base = run("git", "rev-parse", "HEAD").stdout.strip()
        run("git", "rm", "-q", "--cached", "link.txt")
        (repo / "link.txt").unlink(missing_ok=True)
        (repo / "link.txt").write_text(wrap(str(key["d"]), 64), encoding="utf-8")
        run("git", "add", "link.txt")
        if run("git", "diff", "--cached", "--name-status").stdout.split()[:1] != ["T"]:
            out.append("the type-change test did not stage a type change")
        r = run(*guard)
        if r.returncode == 0 or "link.txt: contains the private signing key" not in r.stderr:
            out.append("commit: a type change carrying d not caught: " + text(r))
        tip = commit("link becomes a file")
        r = push(tip, remote=link_base)
        if r.returncode == 0 or "link.txt: contains the private signing key" not in r.stderr:
            out.append("push: a type change carrying d not caught: " + text(r))
        run("git", "reset", "-q", "--hard", base)
        run("git", "clean", "-qfd")

        # 13. C5-2: a tests/ file that sets the key passes while no TOC loads it, and is flagged at commit, at push
        #     and by the tree guard once the TOC lists it, also when only the TOC changes.
        (repo / "tests").mkdir(exist_ok=True)
        (repo / "tests" / "evil.lua").write_text('local _, ns = ...\nns.RELEASE_KEY.n = "ff"\n', encoding="utf-8")
        (repo / "TALOD.toc").write_text("## Title: t\nRelease.lua\n", encoding="utf-8")
        run("git", "add", "-A")
        r = run(*guard)
        if r.returncode != 0:
            out.append("commit: a tests/ file no TOC loads is refused: " + text(r))
        toc_base = commit("tests file, not loaded")
        (repo / "TALOD.toc").write_text("## Title: t\nRelease.lua\ntests\\evil.lua\n", encoding="utf-8")
        run("git", "add", "TALOD.toc")
        r = run(*guard)
        if r.returncode == 0 or "tests/evil.lua, line 2: sets RELEASE_KEY" not in r.stderr:
            out.append("commit: a TOC edit that loads a tests/ file setting the key is not refused: " + text(r))
        r = run(sys.executable, "tools/release_sign.py", "guard")
        if r.returncode == 0 or "tests/evil.lua, line 2: sets RELEASE_KEY" not in r.stderr:
            out.append("guard (tree) does not refuse a loaded tests/ file setting the key: " + text(r))
        tip = commit("load it")
        r = push(tip, remote=toc_base)
        if r.returncode == 0 or "tests/evil.lua, line 2: sets RELEASE_KEY" not in r.stderr:
            out.append("push: a TOC edit that loads a tests/ file setting the key is not refused: " + text(r))
        if "tripwire" not in r.stderr:
            out.append("the RELEASE_KEY message does not say it is a tripwire: " + text(r))
        run("git", "reset", "-q", "--hard", base)
        run("git", "clean", "-qfd")

        if key_file.stat().st_atime != 1_000_000_000 or os.listdir(keydir) != [key_file.name]:
            out.append("the guard touched the private key file or wrote next to it")
    return out


def archive_checks():
    """The build never makes a package without the archive addon: in a checkout with no
    <name>_Archive/<name>_Archive.toc it stops before anything else, naming the missing file
    (it used to skip the folder without a word). With the TOC there, that refusal is not given."""
    import shutil
    import subprocess
    out = []
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp) / "TALOD"
        (root / "tools").mkdir(parents=True)
        shutil.copy(TOOLS / "build_release.py", root / "tools" / "build_release.py")
        (root / "TALOD.toc").write_text("## Interface: 11200\n## Version: 9.9.9\nCore.lua\n", encoding="utf-8")

        def build():
            return subprocess.run([sys.executable, "-I", str(root / "tools" / "build_release.py")], cwd=root,
                                  capture_output=True, text=True, timeout=120,
                                  creationflags=0x08000000 if os.name == "nt" else 0)
        r = build()
        said = (r.stdout + r.stderr).strip()
        if r.returncode == 0 or "TALOD_Archive/TALOD_Archive.toc is missing" not in said:
            out.append(f"archive: a checkout without TALOD_Archive/TALOD_Archive.toc is not refused by name "
                       f"(exit {r.returncode}): {said[-300:]}")
        if (root / "dist").exists():
            out.append("archive: the build without the archive TOC got as far as making dist/")
        (root / "TALOD_Archive").mkdir()
        (root / "TALOD_Archive" / "TALOD_Archive.toc").mkdir()  # a folder of that name is not the TOC
        r = build()
        if "TALOD_Archive.toc is missing" not in r.stdout + r.stderr:
            out.append("archive: a folder named like the TOC passes for the TOC: " + (r.stdout + r.stderr).strip()[-300:])
        (root / "TALOD_Archive" / "TALOD_Archive.toc").rmdir()
        (root / "TALOD_Archive" / "TALOD_Archive.toc").write_text("## Interface: 11200\nHolder.lua\n", encoding="utf-8")
        r = build()
        if "TALOD_Archive.toc is missing" in r.stdout + r.stderr:
            out.append("archive: refused as missing although TALOD_Archive/TALOD_Archive.toc is there")
    return out


def hook_checks():
    """The installed hooks refuse agent and tool files by name, with an empty .git/info/exclude (a fresh clone,
    or a tool folder nobody has excluded yet): at commit (even with git add -f) and in a push."""
    import shutil
    import subprocess
    out = []
    spec = importlib.util.spec_from_file_location("release_sign_hooks", TOOLS / "release_sign.py")
    rs = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(rs)
    j = "".join
    tool_files = [j([".play", "wright-mcp/page-1.log"]), j([".cur", "sor/rules/a.mdc"]),
                  j([".ai", "der.chat.history.md"]), j(["docs/.co", "dex/x.json"]), j([".contin", "ue/config.json"])]
    with tempfile.TemporaryDirectory() as tmp:
        repo = pathlib.Path(tmp) / "repo"
        (repo / "tools").mkdir(parents=True)
        shutil.copy(TOOLS / "release_sign.py", repo / "tools" / "release_sign.py")
        shutil.copy(TOOLS.parent / "Brand.lua", repo / "Brand.lua")
        key = rs.new_key()
        (repo / "Release.lua").write_text("local ADDON_NAME, ns = ...\n" + rs.public_line(key["n"])
                                          + "\nns.RELEASE_NOTE = nil\n", encoding="utf-8")
        env = dict(os.environ, **{rs.name().upper() + "_SIGNING_KEY": str(pathlib.Path(tmp) / "no-key.json")})
        env.pop(rs.name().upper() + "_ALLOW_KEY_CHANGE", None)

        def run(*args, input=None):
            return subprocess.run(args, cwd=repo, env=env, capture_output=True, text=True, input=input)

        def text(r):
            return (r.stderr or r.stdout)[-400:]

        def head():
            return run("git", "rev-parse", "HEAD").stdout.strip()

        run("git", "init", "-q")
        run("git", "config", "user.email", "t@example.invalid")
        run("git", "config", "user.name", "t")
        run("git", "config", "core.autocrlf", "false")
        run("git", "add", "-A")
        run("git", "commit", "-q", "-m", "base")
        run("git", "init", "-q", "--bare", str(pathlib.Path(tmp) / "origin.git"))   # pre-push asks it (ls-remote)
        run("git", "remote", "add", "origin", str(pathlib.Path(tmp) / "origin.git"))
        r = run(sys.executable, "tools/release_sign.py", "install-hooks")
        if r.returncode != 0:
            return [f"hooks: install-hooks failed: {text(r)}"]
        exclude = repo / ".git" / "info" / "exclude"
        exclude.parent.mkdir(exist_ok=True)
        exclude.write_text("", encoding="utf-8")
        base = head()

        # A plain file commits, with a message that has ".continue" as code ("x.continue" is not a tool folder).
        (repo / "notes.txt").write_text("notes\n", encoding="utf-8")
        run("git", "add", "notes.txt")
        r = run("git", "commit", "-q", "-m", "Notes: state.continue kept")
        if r.returncode != 0 or head() == base:
            out.append("hooks: a plain commit was refused: " + text(r))
        plain = head()

        # Each tool file, forced into the index, is refused at commit.
        for name in tool_files:
            path = repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("log\n", encoding="utf-8")
            run("git", "add", "-f", name)
            r = run("git", "commit", "-q", "-m", "x")
            if r.returncode == 0 or head() != plain or "local-only names" not in r.stderr or name not in r.stderr:
                out.append(f"hooks: a commit of {name} with an empty exclude file was not refused: " + text(r))
                run("git", "reset", "-q", "--soft", plain)
            run("git", "rm", "-q", "--cached", name)

        # Committed past the hooks, a tool file is refused in a push; the plain commit's push passes. The hook
        # runs in git's own sh (on Windows the one beside git.exe, never another bash on the PATH).
        zero = "0" * 40
        git = pathlib.Path(shutil.which("git") or "git").resolve()
        sh = next((str(p) for p in (git.parent.parent / "bin" / "sh.exe", git.parent.parent / "usr" / "bin" / "sh.exe")
                   if os.name == "nt" and p.exists()), "sh")
        url = str(pathlib.Path(tmp) / "origin.git")    # git passes the push URL as $2; pre-push asks that one
        r = run(sh, ".git/hooks/pre-push", "origin", url,
                input=f"refs/heads/x {plain} refs/heads/x {base}\n")
        if r.returncode != 0:
            out.append("hooks: the push of a plain commit was refused: " + text(r))
        name = tool_files[0]
        run("git", "add", "-f", name)
        run("git", "commit", "-q", "--no-verify", "-m", "past the hooks")
        bad = head()
        for remote in (plain, zero):
            r = run(sh, ".git/hooks/pre-push", "origin", url,
                    input=f"refs/heads/x {bad} refs/heads/x {remote}\n")
            if r.returncode == 0 or name not in r.stderr:
                out.append(f"hooks: a push carrying {name} (remote at {remote[:7]}) was not refused: " + text(r))
    return out + wall_checks()


def wall_checks():
    """The walls around a commit that got past pre-commit, in a scratch repository with throwaway keys and two
    local bare remotes: KG-4 a push is checked against the remote being pushed to; KG-5 core.hooksPath, a
    missing or older hook make the tree guard (run.py, build) refuse, and install-hooks refuses hooksPath;
    KG-6 guard --history finds a --no-verify commit; KG-8 a merge commit and git am are refused at once;
    git replace can't hide a commit's content from push or history."""
    import shutil
    import subprocess
    out = []
    spec = importlib.util.spec_from_file_location("release_sign_walls", TOOLS / "release_sign.py")
    rs = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(rs)
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        repo = tmp / "repo"
        (repo / "tools").mkdir(parents=True)
        shutil.copy(TOOLS / "release_sign.py", repo / "tools" / "release_sign.py")
        shutil.copy(TOOLS.parent / "Brand.lua", repo / "Brand.lua")
        key = rs.new_key()
        (repo / "Release.lua").write_text("local ADDON_NAME, ns = ...\n" + rs.public_line(key["n"])
                                          + "\nns.RELEASE_NOTE = nil\n", encoding="utf-8")
        home = tmp / "home"
        home.mkdir()
        (home / "gitconfig").write_text("", encoding="utf-8")
        env = dict(os.environ, HOME=str(home), USERPROFILE=str(home), GIT_CONFIG_GLOBAL=str(home / "gitconfig"),
                   GIT_CONFIG_NOSYSTEM="1", **{rs.name().upper() + "_SIGNING_KEY": str(tmp / "no-key.json")})
        env.pop(rs.name().upper() + "_ALLOW_KEY_CHANGE", None)
        env.pop("GIT_NO_REPLACE_OBJECTS", None)

        def run(*args, input=None, cwd=repo):
            return subprocess.run(args, cwd=cwd, env=env, capture_output=True, text=True, input=input)

        def text(r):
            return (r.stderr or r.stdout)[-500:]

        def head():
            return run("git", "rev-parse", "HEAD").stdout.strip()

        def guard(*args, input=None):
            return run(sys.executable, "tools/release_sign.py", "guard", *args, input=input)

        leak = wrap(str(key["d"]), 64) + "\n"
        run("git", "init", "-q", "-b", "main")
        for k, v in (("user.email", "t@example.invalid"), ("user.name", "t"), ("core.autocrlf", "false")):
            run("git", "config", k, v)
        run("git", "add", "-A")
        run("git", "commit", "-q", "-m", "base")
        r = run(sys.executable, "tools/release_sign.py", "install-hooks")
        if r.returncode != 0:
            return [f"walls: install-hooks failed: {text(r)}"]
        for remote in ("origin", "backup"):
            run("git", "init", "-q", "--bare", str(tmp / f"{remote}.git"))
            run("git", "remote", "add", remote, str(tmp / f"{remote}.git"))
        run("git", "push", "-q", "origin", "main")
        base = head()
        git_exe = pathlib.Path(shutil.which("git") or "git").resolve()
        sh = next((str(p) for p in (git_exe.parent.parent / "bin" / "sh.exe", git_exe.parent.parent / "usr" / "bin" / "sh.exe")
                   if os.name == "nt" and p.exists()), "sh")

        # A clean tree with current hooks passes; so does history with nothing unpublished.
        r = guard()
        if r.returncode != 0:
            out.append("walls: a clean tree with current hooks is refused: " + text(r))
        r = guard("--history")
        if r.returncode != 0:
            out.append("walls: history with nothing unpublished is refused: " + text(r))

        # KG-6: a --no-verify commit carrying d, the file then deleted: the tree is clean, history is not.
        run("git", "switch", "-q", "-c", "x")
        (repo / "notes.txt").write_text(leak, encoding="utf-8")
        run("git", "add", "notes.txt")
        run("git", "commit", "-q", "--no-verify", "-m", "past the hooks")
        bad = head()
        run("git", "rm", "-q", "notes.txt")
        run("git", "commit", "-q", "-m", "gone again")
        tip = head()
        r = guard()
        if r.returncode != 0:
            out.append("walls: the tree after the file was removed is refused (test setup): " + text(r))
        for attempt in ("first", "second (cached)"):
            r = guard("--history")
            if r.returncode == 0 or f"{bad[:8]} notes.txt: contains the private signing key" not in r.stderr:
                out.append(f"walls: guard --history ({attempt} run) misses a --no-verify commit carrying d: " + text(r))

        # History also peels local tags: an annotated tag of a tag of a blob carrying d.
        blob = run("git", "hash-object", "-w", "--stdin", input=leak).stdout.strip()
        run("git", "tag", "-a", "-m", "inner", "inner-tag", blob)
        run("git", "tag", "-a", "-m", "outer", "outer-tag", "inner-tag")
        r = guard("--history")
        if r.returncode == 0 or "refs/tags/outer-tag: contains the private signing key" not in r.stderr:
            out.append("walls: guard --history misses a blob carrying d behind two annotated tags: " + text(r))
        run("git", "tag", "-d", "inner-tag", "outer-tag")

        # KG-4: pushed with --no-verify to a backup remote, the commit is still checked on its way to origin.
        r = run("git", "push", "-q", "--no-verify", "backup", "x")
        if r.returncode != 0:
            out.append("walls: test setup: push to the backup remote failed: " + text(r))
        zero = "0" * 40
        line = f"refs/heads/x {tip} refs/heads/x {zero}\n"
        r = run(sh, ".git/hooks/pre-push", "origin", str(tmp / "origin.git"), input=line)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("walls: a commit already on another remote went to origin unchecked (pre-push): " + text(r))
        r = guard("--push", "origin", str(tmp / "origin.git"), input=line)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("walls: a commit already on another remote went to origin unchecked (guard --push): " + text(r))
        r = run(sh, ".git/hooks/pre-push", "backup", str(tmp / "backup.git"), input=line)
        if r.returncode != 0:
            out.append("walls: a push of what the remote already has is refused: " + text(r))
        r = guard("--push", input=line)
        if r.returncode == 0:
            out.append("walls: guard --push with no remote name does not check back to the root: " + text(r))

        # KH-1: a remote-tracking ref made by hand (or stale, or fetched from elsewhere) is not proof the remote has
        # a commit: pre-push asks the remote (ls-remote), and history mode never excludes anything.
        run("git", "update-ref", "refs/remotes/origin/leak", tip)
        line = f"refs/heads/leak1 {tip} refs/heads/leak1 {zero}\n"
        r = run(sh, ".git/hooks/pre-push", "origin", str(tmp / "origin.git"), input=line)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("walls: a hand-made origin tracking ref let d through pre-push (KH-1): " + text(r))
        r = guard("--push", "origin", str(tmp / "origin.git"), input=line)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("walls: a hand-made origin tracking ref let d through guard --push (KH-1): " + text(r))
        r = guard("--history")
        if r.returncode == 0 or f"{bad[:8]} notes.txt: contains the private signing key" not in r.stderr:
            out.append("walls: a hand-made origin tracking ref hid d from guard --history (KH-1): " + text(r))
        run("git", "update-ref", "-d", "refs/remotes/origin/leak")
        # A remote that can't be asked refuses the push (fail closed), even for a clean commit.
        run("git", "remote", "add", "gone", str(tmp / "no-such-remote.git"))
        clean_line = f"refs/heads/main {base} refs/heads/main {zero}\n"
        r = run(sh, ".git/hooks/pre-push", "gone", str(tmp / "no-such-remote.git"), input=clean_line)
        if r.returncode == 0 or "can't ask" not in r.stderr:
            out.append("walls: pre-push to a remote it can't ask was not refused (fail closed): " + text(r))
        r = guard("--push", "gone", str(tmp / "no-such-remote.git"), input=clean_line)
        if r.returncode == 0 or "can't ask" not in r.stderr:
            out.append("walls: guard --push to a remote it can't ask was not refused (fail closed): " + text(r))
        run("git", "remote", "remove", "gone")
        # KH3-1: a remote name with no push URL (a pre-push hook older than version 4) is refused, never guessed
        # from the remote's fetch URL.
        r = guard("--push", "origin", input=clean_line)
        if r.returncode == 0 or "not the URL being pushed to" not in r.stderr:
            out.append("walls: guard --push with a remote and no push URL was not refused (KH3-1): " + text(r))

        # KH2-1: the URL being pushed to ($2) is what is asked, never the remote's fetch URL: a remote that fetches
        # from the backup (which holds the leak) and pushes to origin (pushurl, pushInsteadOf or a second url).
        run("git", "remote", "add", "mixed", str(tmp / "backup.git"))
        run("git", "config", "remote.mixed.pushurl", str(tmp / "origin.git"))
        line = f"refs/heads/leak2 {tip} refs/heads/leak2 {zero}\n"
        r = run(sh, ".git/hooks/pre-push", "mixed", str(tmp / "origin.git"), input=line)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("walls: pre-push asked the fetch URL, not the push URL (KH2-1): " + text(r))
        r = guard("--push", "mixed", str(tmp / "origin.git"), input=line)
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("walls: guard --push asked the fetch URL, not the push URL (KH2-1): " + text(r))
        run("git", "remote", "remove", "mixed")
        # ... and an insteadOf rule that would send ls-remote of the push URL elsewhere refuses the push.
        rule = f"url.{tmp / 'backup.git'}"
        run("git", "config", f"{rule}.insteadOf", str(tmp / "origin.git"))
        r = run(sh, ".git/hooks/pre-push", "origin", str(tmp / "origin.git"), input=clean_line)
        if r.returncode == 0 or "insteadOf" not in r.stderr:
            out.append("walls: pre-push asked a URL an insteadOf rule rewrites (KH2-1): " + text(r))
        r = guard("--push", "origin", str(tmp / "origin.git"), input=clean_line)
        if r.returncode == 0 or "can't ask" not in r.stderr or "REFUSED by the key guard" not in r.stderr:
            out.append("walls: guard --push asked a URL an insteadOf rule rewrites (KH2-1, KH2-9): " + text(r))
        run("git", "config", "--remove-section", rule)

        # KH2-7: a forced push over a remote tip this repository lacks is checked, without a crash.
        r = guard("--push", "origin", str(tmp / "origin.git"), input=f"refs/heads/main {base} refs/heads/main {'1' * 40}\n")
        if r.returncode != 0 or "Traceback" in r.stderr:
            out.append("walls: a clean forced push over an unknown remote tip crashed or was refused (KH2-7): " + text(r))

        # KH-6: once pushed past the hooks, history still reports it on every run, marked as probably published.
        run("git", "push", "-q", "--no-verify", "origin", "x")
        r = guard("--history")
        if r.returncode == 0 or "probably published" not in r.stderr:
            out.append("walls: guard --history forgets a leak once origin has it (KH-6): " + text(r))
        # KH2-2: the same once the local branch is gone (only refs/remotes/origin/... still holds it).
        run("git", "switch", "-q", "main")
        run("git", "branch", "-q", "-D", "x")
        local = run("git", "for-each-ref", "--contains", bad, "refs/heads", "refs/tags", "refs/stash").stdout.strip()
        if local:
            out.append("walls: KH2-2 setup: a local ref still holds the leak: " + local)
        r = guard("--history")
        if r.returncode == 0 or "probably published" not in r.stderr or f"{bad[:8]} notes.txt" not in r.stderr:
            out.append("walls: guard --history misses a leak only a remote-tracking ref holds (KH2-2): " + text(r))
        run("git", "branch", "-q", "x", "refs/remotes/origin/x")

        # D-1627: what only an archive ref (refs/import/*) reaches is a warning, not a refusal; a push of it
        # is still refused.
        blob = run("git", "hash-object", "-w", "--stdin", input=leak).stdout.strip()
        tree = run("git", "mktree", input=f"100644 blob {blob}\tarchived.txt\n").stdout.strip()
        imp = run("git", "commit-tree", tree, "-m", "old import").stdout.strip()
        run("git", "update-ref", "refs/import/old", imp)
        r = guard("--history")
        warned = r.stderr.split("WARNING (key guard)", 1)
        if len(warned) != 2 or f"{imp[:8]} archived.txt" not in warned[1]:
            out.append("walls: a leak only refs/import holds is not warned about (D-1627): " + text(r))
        elif f"{imp[:8]} archived.txt" in warned[0]:
            out.append("walls: a leak only refs/import holds is refused, not warned about (D-1627): " + text(r))
        r = run("git", "push", "-q", "origin", "refs/import/old:refs/heads/imported")
        if r.returncode == 0:
            out.append("walls: a push of an archive ref carrying d got through (D-1627): " + text(r))
        run("git", "update-ref", "-d", "refs/import/old")

        # KH-7: d in the author name (or any commit header) is refused by pre-push.
        run("git", "switch", "-q", "-c", "auth", base)
        (repo / "plain.txt").write_text("plain\n", encoding="utf-8")
        run("git", "add", "plain.txt")
        run("git", "commit", "-q", "--no-verify", "--author", f"{key['d']} <a@example.invalid>", "-m", "plain")
        line = f"refs/heads/auth {head()} refs/heads/auth {zero}\n"
        r = run(sh, ".git/hooks/pre-push", "origin", str(tmp / "origin.git"), input=line)
        if r.returncode == 0 or "commit object: contains the private signing key" not in r.stderr:
            out.append("walls: d in a commit's author name went through pre-push (KH-7): " + text(r))

        # The stash is checked too.
        run("git", "switch", "-q", "main")
        run("git", "branch", "-q", "-D", "auth")
        (repo / "Brand.lua").write_text((repo / "Brand.lua").read_text(encoding="utf-8") + "-- " + leak, encoding="utf-8")
        run("git", "stash", "push", "-q", "-m", "wip")
        (repo / "plain.txt").write_text("later\n", encoding="utf-8")
        run("git", "add", "plain.txt")
        run("git", "stash", "push", "-q", "-m", "later")      # the leak is now stash@{1} (KH2-10)
        r = guard("--history")
        if r.returncode == 0 or "Brand.lua: contains the private signing key" not in r.stderr:
            out.append("walls: guard --history does not check older stash entries (KH2-10): " + text(r))
        run("git", "stash", "clear")

        # KH-8 / KH2-4: one cache per matcher version (a better matcher reads everything again; worktrees on other
        # versions keep their own), holding clean commits and clean file contents by blob id.
        pattern = f"{rs.name().lower()}-guard-history-h{rs.HISTORY_VERSION}-m{rs.MATCHER_VERSION}-*.txt"
        caches = list((repo / ".git").glob(pattern))
        lines = caches[0].read_text(encoding="utf-8").splitlines() if len(caches) == 1 else []
        if not lines or not lines[0].startswith("keys ") or not any(x.startswith("b ") for x in lines):
            out.append("walls: the history cache is not per matcher version with clean blobs (KH-8, KH2-4)")
        elif f"py {sys.version.split()[0]} " not in lines[0] or " zlib " not in lines[0]:
            out.append("walls: the history cache header does not name the interpreter and zlib (KH4-3): " + lines[0])
        # KH3-2: a weakened copy of the guard at the same version numbers (a half-finished matcher edit in some
        # worktree) runs once; the real guard must still report the leak, never trust what the weak one cached.
        r = guard("--history")
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("walls: KH3-2 setup: the leak is not in history here: " + text(r))
        weak = (repo / "tools" / "release_sign.py").read_text(encoding="utf-8")
        anchor = "def scan_content(label, data, found):\n"
        if weak.count(anchor) != 1:
            out.append("walls: KH3-2 setup: scan_content not found to weaken")
        (repo / "tools" / "weak_sign.py").write_text(weak.replace(anchor, anchor + "    return []\n"), encoding="utf-8")
        run(sys.executable, "tools/weak_sign.py", "guard", "--history")
        (repo / "tools" / "weak_sign.py").unlink()
        r = guard("--history")
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("walls: a weakened guard's history cache hid a leak from the real guard (KH3-2): " + text(r))
        # KH4-1: weak code is loaded, then the file reverts on disk mid-run (a checkout, stash or editor undo);
        # what the weak run found must never land in the real guard's cache.
        real = repo / "tools" / "release_sign.py"
        real_text = real.read_bytes()
        saved = tmp / "real_sign.py"
        saved.write_bytes(real_text)
        real.write_text(weak.replace(anchor, anchor + "    return []\n"), encoding="utf-8")
        probe = ("import sys, shutil; sys.path.insert(0, 'tools'); import release_sign as rs\n"
                 f"shutil.copyfile({str(saved)!r}, 'tools/release_sign.py')\n"
                 "rs.guard_history()\n")
        run(sys.executable, "-c", probe)
        if real.read_bytes() != real_text:
            out.append("walls: KH4-1 setup: the guard was not restored")
            real.write_bytes(real_text)
        r = guard("--history")
        if r.returncode == 0 or "contains the private signing key" not in r.stderr:
            out.append("walls: weak code whose file reverted mid-run wrote the real guard's cache (KH4-1): " + text(r))

        # git replace: the commit's own content is what is checked, never its replacement.
        run("git", "switch", "-q", "main")
        run("git", "switch", "-q", "-c", "y")
        (repo / "data.txt").write_text(leak, encoding="utf-8")
        run("git", "add", "data.txt")
        run("git", "commit", "-q", "--no-verify", "-m", "hidden")
        hidden = head()
        (repo / "data.txt").write_text("nothing\n", encoding="utf-8")
        run("git", "add", "data.txt")
        run("git", "commit", "-q", "--no-verify", "--amend", "-m", "hidden")
        decoy = head()
        run("git", "reset", "-q", "--hard", hidden)
        run("git", "replace", hidden, decoy)
        if run("git", "show", "HEAD:data.txt").stdout != "nothing\n":
            out.append("walls: test setup: git replace did not take effect")
        r = guard("--push", "origin", str(tmp / "origin.git"), input=f"refs/heads/y {hidden} refs/heads/y {zero}\n")
        if r.returncode == 0 or "data.txt: contains the private signing key" not in r.stderr:
            out.append("walls: git replace hides a commit's content from guard --push: " + text(r))
        r = run(sh, ".git/hooks/pre-push", "origin", str(tmp / "origin.git"), input=f"refs/heads/y {hidden} refs/heads/y {zero}\n")
        if r.returncode == 0:
            out.append("walls: git replace hides a commit's content from the pre-push hook: " + text(r))
        r = guard("--history")
        if r.returncode == 0 or f"{hidden[:8]} data.txt: contains the private signing key" not in r.stderr:
            out.append("walls: git replace hides a commit's content from guard --history: " + text(r))
        run("git", "replace", "-d", hidden)
        run("git", "switch", "-q", "main")

        # KG-8: a merge commit and git am bringing d in are refused at once.
        run("git", "merge", "-q", "--no-ff", "--no-edit", "x~1")
        if head() != base:
            out.append("walls: a merge commit bringing d in was not refused (pre-merge-commit)")
            run("git", "reset", "-q", "--hard", base)
        run("git", "merge", "--abort")
        patch = run("git", "format-patch", "-1", "--stdout", bad).stdout
        r = run("git", "am", "-q", input=patch)
        if head() != base or r.returncode == 0:
            out.append("walls: git am of a patch carrying d was not refused (pre-applypatch): " + text(r))
            run("git", "reset", "-q", "--hard", base)
        run("git", "am", "--abort")
        run("git", "reset", "-q", "--hard", base)

        # KG-5: core.hooksPath (here in the repository's config), a missing hook, an older hook.
        run("git", "config", "core.hooksPath", str(tmp / "elsewhere"))
        r = guard()
        if r.returncode == 0 or "core.hooksPath is set" not in r.stderr:
            out.append("walls: the tree guard does not refuse core.hooksPath: " + text(r))
        r = run(sys.executable, "tools/release_sign.py", "install-hooks")
        if r.returncode == 0 or "core.hooksPath is set" not in r.stderr:
            out.append("walls: install-hooks does not refuse core.hooksPath: " + text(r))
        run("git", "config", "--unset", "core.hooksPath")
        hooks = repo / ".git" / "hooks"
        saved = (hooks / "pre-push").read_text(encoding="utf-8")
        (hooks / "pre-push").unlink()
        r = guard()
        if r.returncode == 0 or "pre-push is not installed" not in r.stderr:
            out.append("walls: the tree guard does not refuse a missing pre-push hook: " + text(r))
        older = saved.replace(f"(hooks version {rs.HOOKS_VERSION})", f"(hooks version {rs.HOOKS_VERSION - 1})")
        (hooks / "pre-push").write_text(older, encoding="utf-8", newline="\n")
        r = guard()
        if r.returncode == 0 or "pre-push is older" not in r.stderr:
            out.append("walls: the tree guard does not refuse an older pre-push hook: " + text(r))
        (hooks / "pre-push").write_text(saved.replace("exit 1", "exit 0"), encoding="utf-8", newline="\n")
        r = guard()
        if r.returncode == 0 or "pre-push is changed by hand" not in r.stderr:
            out.append("walls: the tree guard does not refuse a hook changed by hand: " + text(r))
        newer = saved.replace(f"(hooks version {rs.HOOKS_VERSION})", f"(hooks version {rs.HOOKS_VERSION + 1})")
        (hooks / "pre-push").write_text(newer, encoding="utf-8", newline="\n")
        r = guard()
        if r.returncode != 0:
            out.append("walls: a hook from a newer checkout is refused: " + text(r))
        # KH-9: a "newer" hook that no longer runs the key guard is refused.
        forged = "\n".join(l for l in newer.splitlines() if "release_sign.py\" guard" not in l) + "\nexit 0\n"
        (hooks / "pre-push").write_text(forged, encoding="utf-8", newline="\n")
        r = guard()
        if r.returncode == 0 or "pre-push is changed by hand" not in r.stderr:
            out.append("walls: a forged newer hook without the key guard is accepted (KH-9): " + text(r))
        (hooks / "pre-push").write_text(saved, encoding="utf-8", newline="\n")
        # KH-10: core.hooksPath set only in another worktree's own config.
        wt = tmp / "wt"
        run("git", "worktree", "add", "-q", str(wt), "x")
        run("git", "config", "extensions.worktreeConfig", "true")
        run("git", "config", "--worktree", "core.hooksPath", str(tmp / "elsewhere"), cwd=wt)
        r = guard()
        if r.returncode == 0 or "core.hooksPath is set" not in r.stderr:
            out.append("walls: core.hooksPath set in another worktree's config is not refused (KH-10): " + text(r))
        run("git", "config", "--worktree", "--unset", "core.hooksPath", cwd=wt)
    return out


if __name__ == "__main__":
    bad = problems() + archive_checks() + hook_checks()
    for line in bad:
        print("KEYGUARD FAIL", line)
    print("key guard: " + ("FAIL" if bad else "ok"))
    sys.exit(1 if bad else 0)
