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

    python tests/keyguard_check.py      (tests/run.py runs it too: KEYGUARD FAIL)
"""
import builtins
import hashlib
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
        for hook in ("pre-commit", "commit-msg", "pre-push"):
            (repo / ".git" / "hooks" / hook).unlink(missing_ok=True)   # the scratch steps run the guard directly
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
        if r.returncode == 0 or "message: contains the private signing key" not in r.stderr:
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


if __name__ == "__main__":
    bad = problems() + archive_checks()
    for line in bad:
        print("KEYGUARD FAIL", line)
    print("key guard: " + ("FAIL" if bad else "ok"))
    sys.exit(1 if bad else 0)
