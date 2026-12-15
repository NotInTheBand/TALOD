"""Signs release notes so every copy of the addon can tell a real release from a fake.

A copy that hears "version X is out" on the version channel checks the note's
signature against the public key in Release.lua (Signature.lua). Only the
private key can make a signature, and it never leaves this machine.

    python tools/release_sign.py keygen    # once: new key pair; public half into Release.lua
    python tools/release_sign.py sign-package   # BY HAND ONLY (SIGN_RELEASE.cmd): sign the built zip for upload
    python tools/release_sign.py verify [zip]   # check a signed zip (default: this version's) as the addon would
    python tools/release_sign.py guard     # scan the repository for the private key; also that the hooks are installed
    python tools/release_sign.py guard --history [remote]   # every local commit the public remote (origin) lacks
    python tools/release_sign.py install-hooks   # git hooks: pre-commit, commit-msg, pre-push, pre-merge-commit, pre-applypatch

The private key: the file named by the environment variable <NAME>_SIGNING_KEY,
else ~/.<name>/<NAME>_PRIVATE_SIGNING_KEY.json. It must stay outside the game
folder (the tool refuses a path inside it) and never be committed, packed or
uploaded: .gitignore, .gitattributes and .pkgmeta name its patterns, the git
hooks refuse a commit or push that carries it, and build_release.py refuses a
package with it. The guard finds it by file name, by the marker inside it and
by its numbers, so a renamed copy is caught too, also re-encoded (UTF-16, base64, PEM / DER / JWK) or packed
(zip, gzip, bzip2, xz); what it can't open (an encrypted zip member, a 7z or RAR archive, a decompression bomb)
is refused. tests/run.py and build_release.py also refuse while the hooks are missing, out of date or bypassed
by core.hooksPath, and check every local commit the public remote does not have (guard --history), so a commit
or push made with --no-verify is still caught.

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


def _file_hash():
    import hashlib
    try:
        source = pathlib.Path(__file__).read_bytes().replace(b"\r\n", b"\n")
    except OSError:
        return None
    return hashlib.sha256(source).hexdigest()[:16]


_LOADED_HASH = _file_hash()      # the code that is running, hashed first thing at import (see guard_code_hash)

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
KEY_FIELD = re.compile(r"""["']?\b(d|p|q)\b["']?\s*[:=]\s*["']?(\d{120,}|[0-9a-fA-F]{120,})""", re.I)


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
# Separators also take ":", "-", ".", "/" and "|" (openssl's "00:c4:..." listing, dashed, dotted or slashed groups)
# and markup tags (<l>c4f1</l><l>9a..), which TOKEN reads whole so a tag's own letters are never digits.
MARKUP_TAG = rb"<(?:/?[A-Za-z][^<>\r\n]{0,40})>"
TOKEN = re.compile(MARKUP_TAG + rb"|([0-9A-Fa-f]+)")
SEPARATOR = re.compile(rb"(?:[\s\"'`,+&_:./|\-]|\\[nrt]|\\\r?\n|" + MARKUP_TAG + rb")++")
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


def is_binary(data):
    """Not plain UTF-8 text: raw integers may sit in it."""
    if b"\0" in data:
        return True
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        return True
    return False


MARK_GAP = rb"(?:[\s\"'`+,.\\]{0,8}[-_][\s\"'`+,.\\n\-_]{0,8})?"


def marker_pattern(raw):
    """A marker such as NAME-PRIVATE-SIGNING-KEY in any case, its words joined directly or by a dash or an
    underscore, also with spaces, quotes or a line break around it (split over lines or concatenated). Words
    joined by spaces alone (ordinary prose) are not the marker."""
    words = [w for w in re.split(rb"[-_]", raw) if w]
    return re.compile(MARK_GAP.join(re.escape(w) for w in words), re.I)


# --- Decoded views: what a file holds once its encoding or packing is undone ----------------------------------
# The matcher reads ASCII digits, so every common re-encoding of the key file is undone first and the result
# scanned as well: UTF-16 / UTF-32 text (NULs removed), base64 and base64url runs (PEM, JWK fields, a pasted
# blob; joined across line breaks, quotes and commas), and zip (every member, any offset), gzip, bzip2 and xz
# streams, recursively. Member and stream names are checked as file names. Never skipped: a stream larger than
# DECODE_STREAM_CAP, more than DECODE_TOTAL_CAP decoded from one file, nesting deeper than DECODE_DEPTH, an
# encrypted zip member, a zip method this can't read, or a 7z / RAR archive is refused as "can't check".
DECODE_DEPTH = 4
DECODE_STREAM_CAP = 32 << 20
DECODE_TOTAL_CAP = 128 << 20
DECODE_MEMBERS = 10000
B64_SEG = re.compile(rb"[A-Za-z0-9+/_-]{16,}={0,2}")
B64_GAP = re.compile(rb"(?:\\[nr]?|[\s\"',+.])*+")     # "\n" written out: its "n" may start the next piece; Lua ".."
# Short base64 lines (under 16 characters each), one token per line, at least 4 lines.
B64_BLOCK = re.compile(rb"(?:^[ \t\"']*[A-Za-z0-9+/_-]{4,}={0,2}[\"',+. \t]*\r?\n){4,}", re.M)
# UTF-16 text inside other data (little- and big-endian), at least 24 characters.
UTF16_LE = re.compile(rb"(?:[\t\n\r\x20-\x7e]\x00){24,}")
UTF16_BE = re.compile(rb"(?:\x00[\t\n\r\x20-\x7e]){24,}")
# Bytes written out as text: xxd / hexdump lines, plain hex lines (xxd -p), 0x.. or \x.. byte lists, decimal
# byte arrays (JSON, Node Buffer, C), Python bytes literals.
HEXDUMP_LINE = re.compile(rb"^[ \t]*[0-9a-fA-F]{4,8}:?[ \t]+((?:[0-9a-fA-F]{2,4}[ \t]){3,}[0-9a-fA-F]{0,4})", re.M)
HEX_LINES = re.compile(rb"(?:^[ \t]*[0-9a-fA-F]{16,}[ \t]*\r?\n?){2,}", re.M)
BYTE_LIST = re.compile(rb"(?:(?:0[xX]|\\x)[0-9a-fA-F]{2}[\s,;\[\]{}()]*){24,}")
BYTE_HEX = re.compile(rb"(?:0[xX]|\\x)([0-9a-fA-F]{2})")
# Each byte list's last number needs no separator after it.
DEC_BYTES = re.compile(rb"(?:(?<![\d.])(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(?![\d.])[ \t]*[,;][\s\[\]{}()]*){23,}"
                       rb"(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(?![\d.])")
# Two-digit hex bytes without a prefix, separated by ";" "," spaces or brackets: "c4;1f;..", "[c4][1f]..".
HEX_PAIRS = re.compile(rb"(?:(?<![0-9a-fA-F])[0-9a-fA-F]{2}(?![0-9a-fA-F])[\s,;\[\]{}()]+){23,}"
                       rb"[0-9a-fA-F]{2}(?![0-9a-fA-F])")
# Possessive and non-overlapping (an escape, or one plain character): linear, never backtracks.
PY_BYTES = re.compile(rb"\bb(['\"])((?:\\.|(?!\1)[^\\\r\n])++)\1")
# Integers written in limbs: 24-bit (Signature.lua's) or 32-bit words, decimal or 0x hex, 15 or more in a row.
LIMB_RUN = re.compile(rb"(?:(?<![\w.])(?:0[xX][0-9a-fA-F]{1,8}|\d{1,10})(?![\w.])[ \t]*[,;][\s\[\]{}()]*){14,}"
                      rb"(?:0[xX][0-9a-fA-F]{1,8}|\d{1,10})(?![\w.])")
LIMB_NUM = re.compile(rb"0[xX][0-9a-fA-F]{1,8}|\d{1,10}")
B64_MIN = 80
B64_DROP = re.compile(rb"[^A-Za-z0-9+/_-]")
UNREADABLE = ((b"7z\xbc\xaf\x27\x1c", "a 7z archive"), (b"Rar!\x1a\x07", "a RAR archive"),
              (b"\x28\xb5\x2f\xfd", "a zstd stream"), (b"\x04\x22\x4d\x18", "an LZ4 frame"),
              (b"\x02\x21\x4c\x18", "an LZ4 legacy frame"), (b"MSCF\x00\x00\x00\x00", "a CAB archive"))
ZIP_METHODS = {0: "stored", 8: "deflate", 9: "deflate64", 12: "bzip2", 14: "lzma", 93: "zstd", 95: "xz"}


class DecodeLimit(Exception):
    pass


def _inflate(make, data, budget, what):
    """Decompress with a size cap; a damaged stream gives what came out before the damage."""
    obj, out = make(), bytearray()
    try:
        chunk = obj.decompress(data, DECODE_STREAM_CAP + 1 - len(out))
        out += chunk
    except Exception:
        pass
    if len(out) > DECODE_STREAM_CAP:
        raise DecodeLimit(f"{what} decompresses to over {DECODE_STREAM_CAP >> 20} MB")
    budget[0] -= len(out)
    if budget[0] < 0:
        raise DecodeLimit(f"over {DECODE_TOTAL_CAP >> 20} MB decoded from one file")
    return bytes(out)


def _children(data, budget):
    """(how, bytes, names) one decoding step down."""
    import bz2
    import lzma
    import struct
    import zlib
    out = []
    zeros = data.count(b"\0")
    if zeros and (zeros * 10 >= len(data) or data[:2] in (b"\xff\xfe", b"\xfe\xff")):
        text = data.replace(b"\0", b"")
        printable = sum(1 for b in text[:4096] if 32 <= b < 127 or b in (9, 10, 13))
        if text and printable * 10 >= min(len(text), 4096) * 9 - 30:
            out.append(("UTF-16/32 text", text, []))
    if zeros:                                         # UTF-16 stretches inside other data
        for regex, start, how in ((UTF16_LE, 0, "UTF-16 text inside"), (UTF16_BE, 1, "UTF-16BE text inside")):
            runs = [m.group()[start::2] for m in regex.finditer(data)]
            if runs:
                out.append((how, b"\n".join(runs), []))
    out += _byte_views(data)
    chain, total = [], 0
    for m in B64_SEG.finditer(data):
        if chain and not B64_GAP.fullmatch(data, chain[-1][1], m.start()) or chain and m.start() - chain[-1][1] > 16:
            if total >= B64_MIN:
                out.append(_b64(data, chain))
            chain, total = [], 0
        chain.append(m.span())
        total += m.end() - m.start()
    if total >= B64_MIN:
        out.append(_b64(data, chain))
    for m in B64_BLOCK.finditer(data):
        if len(B64_DROP.sub(b"", m.group())) >= B64_MIN:
            out.append(_b64(data, [m.span()]))
    for magic, what in UNREADABLE:   # within the first 4 KB (a stub or header may come first); never in a .pyc
        at = data.find(magic, 0, 4096 + len(magic))
        if at >= 0 and not (at > 0 and data[2:4] == b"\r\n"):
            raise DecodeLimit(f"{what}, which can't be opened to check")
    if len(data) > 2 and data[0] == 0x78 and (data[0] * 256 + data[1]) % 31 == 0:
        got = _inflate(zlib.decompressobj, data, budget, "zlib stream")
        if got:
            out.append(("zlib", got, []))
    for m in re.finditer(rb"stream\r?\n", data):      # PDF streams (FlateDecode)
        got = _inflate(zlib.decompressobj, data[m.end():], budget, "PDF stream")
        if got:
            out.append(("PDF stream", got, []))
    if data[:1] == b"\x5d" and len(data) > 13:        # .lzma (LZMA alone)
        got = _inflate(lambda: lzma.LZMADecompressor(lzma.FORMAT_ALONE), data, budget, "lzma stream")
        if got:
            out.append(("lzma", got, []))
    members, at = 0, data.find(b"PK\x03\x04")
    while at >= 0 and at + 30 <= len(data):
        version, flags, method, csize, _, nlen, xlen = struct.unpack_from("<4xHHH8xIIHH", data, at)
        name_bytes = data[at + 30:at + 30 + nlen]
        body = at + 30 + nlen + xlen
        name_text = name_bytes.decode("utf-8", errors="replace")
        if (version & 0xFF) > 63 or not 0 < nlen <= 1024 or not name_text.isprintable():
            # Not a plausible member header (stray bytes in binary data): still inflated when it says deflate.
            if method == 8:
                got = _inflate(lambda: zlib.decompressobj(-15), data[body:body + csize if csize else None], budget,
                               "deflate")
                if got:
                    out.append(("deflate after PK", got, []))
            at = data.find(b"PK\x03\x04", at + 4)
            continue
        members += 1
        if members > DECODE_MEMBERS:
            raise DecodeLimit(f"a zip with over {DECODE_MEMBERS} members")
        if flags & 1:
            raise DecodeLimit(f"zip member {name_text}: encrypted, can't be checked")
        end = len(data) if flags & 8 or csize == 0xFFFFFFFF else min(len(data), body + csize)
        if method == 0:
            out.append((f"zip member {name_text}", data[body:end], [name_text]))
        elif method == 8:
            out.append((f"zip member {name_text}",
                        _inflate(lambda: zlib.decompressobj(-15), data[body:end], budget, f"zip member {name_text}"),
                        [name_text]))
        elif method == 12:
            out.append((f"zip member {name_text}", _inflate(bz2.BZ2Decompressor, data[body:end], budget, name_text),
                        [name_text]))
        elif method in (14, 95):
            raw = data[body:end]
            make = lzma.LZMADecompressor if method == 95 else (
                lambda: lzma.LZMADecompressor(lzma.FORMAT_RAW, filters=[_zip_lzma_filter(raw)]))
            try:
                payload = raw if method == 95 else raw[4 + int.from_bytes(raw[2:4], "little"):]
                out.append((f"zip member {name_text}", _inflate(make, payload, budget, name_text), [name_text]))
            except (ValueError, lzma.LZMAError, IndexError):
                raise DecodeLimit(f"zip member {name_text}: lzma data that can't be read") from None
        else:
            raise DecodeLimit(f"zip member {name_text}: compression method {method}, which can't be read")
        at = data.find(b"PK\x03\x04", at + 4)
    at = data.find(b"\x1f\x8b\x08")
    while at >= 0:
        flg, names = data[at + 3] if at + 3 < len(data) else 0, []
        if flg & 8:                                   # the original file name, NUL-terminated
            p = at + 10 + (2 + int.from_bytes(data[at + 10:at + 12], "little") if flg & 4 else 0)
            z = data.find(b"\0", p, p + 1024)
            names.append(data[p:z if z >= 0 else p + 255].decode("latin-1"))
        got = _inflate(lambda: zlib.decompressobj(31), data[at:], budget, "gzip stream")
        if got:
            out.append(("gzip", got, names))
        at = data.find(b"\x1f\x8b\x08", at + 3)
    for magic, make, what in ((re.compile(rb"BZh[1-9]1AY&SY"), bz2.BZ2Decompressor, "bzip2"),
                              (re.compile(rb"\xfd7zXZ\x00"), lzma.LZMADecompressor, "xz")):
        for m in magic.finditer(data):
            got = _inflate(make, data[m.start():], budget, f"{what} stream")
            if got:
                out.append((what, got, []))
    return out


def _byte_views(data):
    """Bytes written out as text: hex dumps, plain hex lines, 0x / \\x byte lists, decimal byte arrays, Python
    bytes literals. Each becomes the bytes it lists (then scanned as data, raw numbers included)."""
    import codecs
    import warnings
    out = []
    lines = [re.sub(rb"[ \t]", b"", m.group(1)) for m in HEXDUMP_LINE.finditer(data)]
    if len(lines) >= 2:
        joined = b"".join(x if len(x) % 2 == 0 else x[:-1] for x in lines)
        out.append(("hex dump", bytes.fromhex(joined.decode()), []))
    for m in HEX_LINES.finditer(data):
        digits = re.sub(rb"\s", b"", m.group())
        if len(digits) >= 64:
            out.append(("hex lines", bytes.fromhex(digits[:len(digits) // 2 * 2].decode()), []))
    for m in BYTE_LIST.finditer(data):
        out.append(("byte list", bytes(int(x, 16) for x in BYTE_HEX.findall(m.group())), []))
    for m in DEC_BYTES.finditer(data):
        out.append(("decimal byte array", bytes(int(x) for x in re.findall(rb"\d+", m.group())), []))
    for m in HEX_PAIRS.finditer(data):
        out.append(("hex byte pairs", bytes.fromhex(re.sub(rb"[^0-9a-fA-F]", b"", m.group()).decode()), []))
    for m in LIMB_RUN.finditer(data):
        limbs = [int(x, 0) if x[:2] in (b"0x", b"0X") else int(x) for x in LIMB_NUM.findall(m.group())]
        for width in (24, 32):
            if all(x < 1 << width for x in limbs):
                size = width // 8
                for order, seq in (("", limbs), (", reversed", limbs[::-1])):
                    out.append((f"{width}-bit limbs{order}", b"".join(x.to_bytes(size, "big") for x in seq), []))
    for m in PY_BYTES.finditer(data):
        if len(m.group(2)) < 24:
            continue
        try:
            with warnings.catch_warnings():           # an unknown escape is kept as it is, without a warning
                warnings.simplefilter("ignore")
                out.append(("bytes literal", codecs.escape_decode(m.group(2))[0], []))
        except (ValueError, UnicodeDecodeError):
            pass
    return out


def _zip_lzma_filter(raw):
    import lzma
    props = raw[4:4 + int.from_bytes(raw[2:4], "little")]
    return lzma._decode_filter_properties(lzma.FILTER_LZMA1, props)


def _b64(data, chain):
    import binascii
    text = B64_DROP.sub(b"", data[chain[0][0]:chain[-1][1]].replace(b"\\n", b"").replace(b"\\r", b""))
    text = text.replace(b"-", b"+").replace(b"_", b"/")
    text = text[:len(text) - len(text) % 4] if len(text) % 4 == 1 else text + b"=" * (-len(text) % 4)
    try:
        return ("base64", binascii.a2b_base64(text), [])
    except binascii.Error:
        return ("base64", b"", [])


def decoded_views(data):
    """([(where, bytes, names)], problems): every decoded form of data (not data itself), down to DECODE_DEPTH."""
    views, problems, budget = [], [], [DECODE_TOTAL_CAP]
    todo = [("", data, 0)]
    while todo:
        where, blob, depth = todo.pop()
        try:
            kids = _children(blob, budget)
        except DecodeLimit as e:
            problems.append(f"{(where + ': ') if where else ''}{e}")
            continue
        for how, kid, names in kids:
            label = f"{where} > {how}" if where else how
            if not kid and not names:
                continue
            if depth + 1 > DECODE_DEPTH:
                problems.append(f"{label}: nested deeper than {DECODE_DEPTH} encodings, can't be checked")
                continue
            views.append((label, kid, names))
            todo.append((label, kid, depth + 1))
    return views, problems


LEAD = 12                     # digits of d looked up before d is parsed whole


class KeyMatcher:
    """Recognizes the private key in a file's bytes: its marker, plus its numbers, from the public keys
    alone (nothing private is read)."""

    def __init__(self, raw=(), ns=(), e=E):
        self.raw = [r for r in raw if r]
        # The key file's marker (the first needle) in any case or spacing; the others (the withdrawn fingerprint
        # file's marker) exactly as written, as before.
        self.marks = [marker_pattern(self.raw[0])] if self.raw else []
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
            nb = (n.bit_length() + 7) // 8
            # As raw bytes (DER, PKCS#8, a JWK or PEM once decoded, a dump): d is 2-0 bytes shorter than n, p and
            # q half of n with the top bit set (prime() sets the top two).
            k["d_bytes"], k["f_bytes"] = [nb - 2, nb - 1, nb], nb // 2
            for kind in ("d_hex", "d_dec", "f_hex", "f_dec"):
                k[kind + "s"] = sorted(k[kind], reverse=True)
            self.keys.append(k)
            sizes |= k["d_hex"] | k["d_dec"] | k["f_hex"] | k["f_dec"]
        self.n = self.keys[0]["n"] if self.keys else None
        self.sizes = sorted(sizes)
        if sizes:
            self.lo, self.hi = min(sizes), max(sizes)

    def window_hits(self, w, suffix=False):
        """True when the window w starts (suffix: ends) with p, q or d of a key behind one of the public keys,
        at any of the sizes they can have. p and q: the largest size is parsed once and the smaller ones made by
        dropping digits; d: tested whole only when its first LEAD digits are one d can have (_leads)."""
        size = len(w)
        run10 = size - len(w.rstrip(b"0123456789") if suffix else w.lstrip(b"0123456789"))
        for k in self.keys:
            n, leads = k["n"], self._leads(k)
            for base, fs, ds, run in ((16, k["f_hexs"], k["d_hexs"], size), (10, k["f_decs"], k["d_decs"], run10)):
                fit = [s for s in fs if s <= run]
                if fit:
                    top = fit[0]
                    x = int(w[size - top:] if suffix else w[:top], base)
                    for s in fit:
                        xs = x % base ** s if suffix else x // base ** (top - s)
                        if 1 < xs < n and n % xs == 0:
                            return True
                for s in ds:
                    if s > run:
                        continue
                    t = w[size - s:] if suffix else w[:s]
                    if int(t[:LEAD], base) in leads.get((base, s), ()) and self.is_d(k, int(t, base)):
                        return True
        return False

    def _leads(self, k):
        """{(base, digits): first LEAD digits} of every d this key's n and e allow: d e = m n + (tiny) for one
        m < e, so d's first digits are those of m n / e, give or take one (built once, about 0.5 s)."""
        if "leads" not in k:
            n, e, leads = k["n"], self.e, {}
            for m in range(1, e):
                v = m * n // e
                for base, text, sizes in ((16, format(v, "x"), k["d_hex"]), (10, str(v), k["d_dec"])):
                    if len(text) in sizes:
                        lead = int(text[:LEAD], base)
                        leads.setdefault((base, len(text)), set()).update((lead - 1, lead, lead + 1))
            k["leads"] = leads
        return k["leads"]

    def candidates(self, data):
        """(window, suffix) pairs worth testing, from the text as it is and again with line prefixes dropped: a
        window at every position inside one run, and every stretch of joined pieces (wrapped / padded / spaced /
        quoted / prefixed / split lines) that starts where a piece starts (suffix False) or ends where one ends
        (suffix True); window_hits tries every size in it. Linear in the data, with bounded memory."""
        yield from self._candidates(data)
        stripped = strip_prefixes(data)
        if stripped is not None:
            yield from self._candidates(stripped)

    def _candidates(self, data):
        chain, total, inside_done = [], 0, 0
        for m in TOKEN.finditer(data):
            s, e = m.span()
            if data[s] == 60:                              # "<": a markup tag, part of a separator, never digits
                continue
            if chain and not SEPARATOR.fullmatch(data, chain[-1][1], s):
                if total >= self.lo:                       # (most chains are a short word or number)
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
                for i in range(len(seg) - self.lo + 1):
                    yield seg[i:i + self.hi], False
        if len(chain) < 2:
            return
        segs = [data[s:e] for s, e in chain]
        whole, starts, at = b"".join(segs), [], 0
        for seg in segs:
            starts.append(at)
            at += len(seg)
        ends = starts[1:] + [len(whole)]
        for x in starts:
            if x + self.lo <= len(whole):
                yield whole[x:x + self.hi], False
        for x in ends:
            if x >= self.lo:
                yield whole[max(0, x - self.hi):x], True

    def marked(self, data):
        """The marker, in any case, spaced or split with dashes / underscores, quotes or line breaks."""
        return any(r in data for r in self.raw) or any(m.search(data) for m in self.marks)

    def hits(self, data):
        if self.marked(data):
            return True
        if not self.keys:
            return False
        if any(self.window_hits(w, suffix) for w, suffix in self.candidates(data)):
            return True
        return is_binary(data) and self.binary_hits(data)

    def binary_hits(self, data):
        """d, p or q written as raw bytes, big- or little-endian, at any offset (DER / PKCS#1 / PKCS#8, a JWK or
        PEM once decoded, a CryptoAPI blob, a plain dump). Linear in the data, in C: d's first 8 bytes must be
        one of the few values floor(m n / (e 256^(size-8))) +-1 (m < e: d e - m n is tiny next to n), so every
        8-byte word of the data is looked up in that set at once; p and q are tried only where the top two bits
        are set (prime() sets them) and the end is odd."""
        import struct
        for buf in (data, data[::-1]):
            size = len(buf)
            for k in self.keys:
                n, fb = k["n"], k["f_bytes"]
                if size >= fb:
                    if "f_re" not in k:
                        odd = b"".join(re.escape(bytes([b])) for b in range(1, 256, 2))
                        # prime() sets a prime's top two bits: its first byte is 0xc0 or more
                        k["f_re"] = re.compile(rb"(?=[\xc0-\xff][\x00-\xff]{%d}[%s])" % (fb - 2, odd), re.S)
                    for m in k["f_re"].finditer(buf):
                        i = m.start()
                        if n % int.from_bytes(buf[i:i + fb], "big") == 0:
                            return True
                if size < min(k["d_bytes"]):
                    continue
                tops = self._d_tops(k)
                for phase in range(8):
                    count = (size - phase) // 8
                    if count <= 0:
                        continue
                    words = struct.unpack_from(f">{count}Q", buf, phase)
                    for top in set(words) & tops.keys():
                        for j in [j for j, w in enumerate(words) if w == top]:
                            i = phase + 8 * j
                            for db in tops[top]:
                                if i + db <= size and self.is_d(k, int.from_bytes(buf[i:i + db], "big")):
                                    return True
        return False

    def _d_tops(self, k):
        """{first 8 bytes as a number: [byte sizes]} for every d this key's e and n allow (built once)."""
        if "d_tops" not in k:
            n, e, tops = k["n"], self.e, {}
            for db in k["d_bytes"]:
                unit = e << (8 * (db - 8))
                for m in range(1, e):
                    v = m * n // unit
                    for t in (v - 1, v, v + 1):
                        if 0 <= t < 1 << 64:
                            tops.setdefault(t, []).append(db)
            k["d_tops"] = tops
        return k["d_tops"]

    def is_d(self, k, x):
        n = k["n"]
        if not 1 < x < n:
            return False
        m = (x * self.e + n // 2) // n
        if not 1 <= m < self.e or abs(x * self.e - m * n) > m * k["slack"]:
            return False
        self.exact_tests += 1
        return all(pow(c, x, n) == b for b, c in k["probes"])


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
    found = found if found is not None else needles()
    return list(dict.fromkeys(_name_problems(label, label, found) + scan_content(label, data, found)))


def scan_content(label, data, found):
    """scan() without the file's own name: what its bytes carry, in every decoded view."""
    problems = []
    if found.unusable:
        return [f"{label}: can't check for the signing key: {found.unusable}"]
    views, limits = decoded_views(data)
    problems += [f"{label}: can't check for the signing key: {x}" for x in limits]
    for where, blob, names in [("", data, [])] + views:
        here = f"{label} ({where})" if where else label
        for member in names:
            problems += _name_problems(f"{label} ({where})", member, found)
        if found.hits(blob):
            problems.append(f"{here}: contains the private signing key")
        elif KEY_FIELD.search(blob.decode("utf-8", errors="replace")):
            problems.append(f"{here}: contains what looks like a private key number")
    return list(dict.fromkeys(problems))


def _name_problems(label, path, found):
    base = path.replace("\\", "/").rsplit("/", 1)[-1]
    if KEY_NAME.search(base) or found.marked(base.encode("utf-8", errors="replace")):
        return [f"{label}: file name looks like a signing key" + ("" if path == label else f" ({base!r} inside)")]
    return []


GIT_ENV = {"GIT_NO_REPLACE_OBJECTS": "1"}     # git replace can't show the guard another commit's content


def git(*args):
    import subprocess
    return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, check=True,
                          env=dict(os.environ, **GIT_ENV)).stdout


def split0(out):
    return [x for x in out.decode("utf-8").split("\0") if x]


def guard_tree():
    """Every file git could commit or a package could take: tracked plus untracked-not-ignored; and the hooks
    that run the guard on every commit and push are installed, current and not bypassed by core.hooksPath."""
    pinned = pins()
    problems = pin_problems() + hooks_problems()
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


# Asking a remote never opens a window or waits for a password: no prompts, no credential helper UI, ssh in batch mode.
QUIET_REMOTE_ENV = {"GIT_TERMINAL_PROMPT": "0", "GCM_INTERACTIVE": "never", "GIT_ASKPASS": "",
                    "SSH_ASKPASS": "", "GIT_SSH_COMMAND": "ssh -o BatchMode=yes"}


def rewritten_by_insteadof(url):
    """True when a url.<x>.insteadOf rule would make git ls-remote ask somewhere other than url."""
    import subprocess
    r = subprocess.run(["git", "-C", str(ROOT), "config", "--get-regexp", r"^url\..*\.insteadof$"], capture_output=True,
                       env=dict(os.environ, **GIT_ENV))
    for line in r.stdout.decode("utf-8", "replace").splitlines():
        parts = line.split(" ", 1)
        if len(parts) == 2 and parts[1] and url.startswith(parts[1]):
            return True
    return False


def remote_tips(dest):
    """The commits the push destination really has at its refs (git ls-remote <the URL being pushed to>), as far
    as this repository has them too; None when there is no destination or it can't be asked quietly (then the
    push is refused). The URL is asked as given: an insteadOf rule that would send ls-remote elsewhere counts as
    can't be asked. Never prompts, never opens a window, gives up after 60 s."""
    import subprocess
    if not dest or rewritten_by_insteadof(dest):
        return None
    try:
        r = subprocess.run(["git", "-C", str(ROOT), "-c", "credential.interactive=false", "ls-remote", dest],
                           capture_output=True, timeout=60, stdin=subprocess.DEVNULL,
                           env=dict(os.environ, **GIT_ENV, **QUIET_REMOTE_ENV))
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    shas = list(dict.fromkeys(line.split()[0] for line in r.stdout.decode("utf-8", "replace").splitlines() if line.strip()))
    return _local_commits(shas)


def _local_commits(shas):
    """The commits these ids name (tags peeled), for those this repository has."""
    import subprocess
    if not shas:
        return []
    check = subprocess.run(["git", "-C", str(ROOT), "cat-file", "--batch-check"], capture_output=True,
                           input="".join(x + "^{commit}\n" for x in shas).encode(), env=dict(os.environ, **GIT_ENV))
    return [line.split()[0] for line in check.stdout.decode().splitlines() if line.split()[1:2] == ["commit"]]


def _rev_list(include, exclude=()):
    """git rev-list with the commits on stdin (any number of refs, no command-line limit)."""
    import subprocess
    lines = list(include) + ["^" + x for x in exclude]
    r = subprocess.run(["git", "-C", str(ROOT), "rev-list", "--stdin"], input=("\n".join(lines) + "\n").encode(),
                       capture_output=True, check=True, env=dict(os.environ, **GIT_ENV))
    return r.stdout.decode().split()


def guard_push(lines, remote_name=None, url=None):
    """pre-push: every file added or changed in the commits about to leave (a merge: against its first
    parent), their messages, any pushed tag's message and any pushed blob or tree; checked against the
    pinned public keys and those of every pushed commit; a commit whose key line is not pinned, or that drops
    the key line its parent had, is refused. A new branch is checked back to what the remote being pushed to
    really has (asked with git ls-remote, never taken from local remote-tracking refs, which can be stale,
    fetched from elsewhere or made by hand); when the remote can't be asked, the push is refused (with no
    remote name at all, an old hook: back to the root). The destination asked is the URL git is pushing to ($2
    of pre-push), never the remote's fetch URL. Each commit is
    scanned whole (message, author, every header)."""
    problems, zero, commits, tags, objects = [], "0" * 40, [], [], []
    if remote_name and not url:                      # a pre-push hook older than version 4: never guess the URL
        return [f"guard --push was given the remote {remote_name} but not the URL being pushed to (a pre-push hook "
                f"older than version {HOOKS_VERSION}), so what it already has can't be asked: run "
                "python tools/release_sign.py install-hooks"]
    dest = url
    tips = remote_tips(dest)
    if dest and tips is None:                        # fail closed: never fall back to local refs
        return [f"can't ask {dest} (git ls-remote) what it already has, so nothing can be checked against it"]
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
        if remote == zero or not _local_commits([remote]):   # new, or forced over a tip this repository lacks
            commits += _rev_list([obj], tips or [])
        else:
            commits += _rev_list([obj], [remote])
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
        problems += [f"{commit[:8]} {p}" for p in scan("commit object", git("cat-file", "commit", commit), found)]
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


class _Batch:
    """One `git cat-file --batch` for many reads (history mode reads thousands of objects)."""

    def __init__(self):
        import subprocess
        self.proc = subprocess.Popen(["git", "-C", str(ROOT), "cat-file", "--batch"], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, env=dict(os.environ, **GIT_ENV))

    def read(self, spec):
        """The object's bytes, or None when there is none."""
        self.proc.stdin.write(spec.encode("utf-8") + b"\n")
        self.proc.stdin.flush()
        head = self.proc.stdout.readline().split()
        if len(head) != 3 or head[1] not in (b"blob", b"tree", b"commit", b"tag"):
            return None
        data = self.proc.stdout.read(int(head[2]))
        self.proc.stdout.read(1)
        return data

    def close(self):
        self.proc.stdin.close()
        self.proc.wait()


HISTORY_VERSION = "3"      # bump when what history mode reads changes
MATCHER_VERSION = "3"      # bump whenever scan() can find something it could not before: everything is read again


HISTORY_CACHES_KEPT = 4


def guard_code_hash():
    """A hash of this file (line endings aside) as it was when this code was loaded: any edit to the guard,
    bumped versions or not, gets a cache of its own, so a weakened or half-finished matcher in one worktree can
    never mark a leak clean for the others. The file on disk is hashed again before a cache is written; if it
    changed while this ran (a checkout, stash or undo), nothing is written."""
    return _LOADED_HASH or "unknown"


def _runtime_tag():
    """The interpreter and the decoders it brings (lzma and bz2 have no version of their own here; they come
    with the Python build): a cache is only trusted by the same ones."""
    import importlib.util
    import zlib
    have = " ".join(m for m in ("lzma", "bz2") if importlib.util.find_spec(m))
    return f"py {sys.version.split()[0]} {sys.implementation.name} zlib {zlib.ZLIB_RUNTIME_VERSION} with {have}"


def history_cache_path():
    """One cache per guard version and guard code, so worktrees on different code never share or evict one."""
    return pin_path().with_name(
        f"{name().lower()}-guard-history-h{HISTORY_VERSION}-m{MATCHER_VERSION}-{guard_code_hash()}.txt")


def _prune_history_caches(keep):
    """Only the newest few caches stay (any code version); the one in use is never removed."""
    try:
        caches = sorted(keep.parent.glob(f"{name().lower()}-guard-history*.txt"), key=lambda p: p.stat().st_mtime,
                        reverse=True)
        for old in [p for p in caches if p != keep][HISTORY_CACHES_KEPT - 1:]:
            old.unlink()
    except OSError:
        pass


# Archive refs (old imports kept for reference, never pushed): what they reach
# is reported as a warning, never a refusal. The pre-push guard still refuses a
# push of anything they hold. Coordinator decision 2026-12-13 (D-1627).
ARCHIVE_REFS = ("refs/import/",)


def guard_history(public="origin", warn=None):
    """guard_history_scan over every ref but the archive ones (ARCHIVE_REFS); what only archive refs reach is
    reported through warn (default: printed to stderr as a WARNING), never as a problem."""
    problems = guard_history_scan(public, skip=ARCHIVE_REFS)
    archived = [r for r in git("for-each-ref", "--format=%(refname)").decode("utf-8").splitlines()
                if r.startswith(ARCHIVE_REFS)]
    if archived:
        seen = set(problems)
        notes = [p for p in guard_history_scan(public, only=ARCHIVE_REFS) if p not in seen]
        if notes:
            say = warn or (lambda line: print(line, file=sys.stderr))
            say(f"WARNING (key guard): {len(notes)} finding(s) only in archive refs ({', '.join(ARCHIVE_REFS)}*), "
                "which are never published; a push of them is still refused:")
            for line in notes[:40]:
                say("  " + line)
    return problems


def guard_history_scan(public="origin", skip=(), only=None):
    """Every commit, tag and tagged object reachable from any ref: branches, tags, notes, replace refs, every
    stash entry (the stash reflog), and remote-tracking refs too (never taken as proof of anything, only as
    more to read), as pre-push would check it: files added or changed (a merge: against its first parent), the
    whole commit object (message, author, every header), tag objects, and Release.lua's key line. Nothing is
    skipped for being on a remote, so a commit made or pushed with --no-verify, or from a clone without hooks,
    is reported by tests/run.py and build_release.py on every run until it is gone; a hit reachable from a
    remote-tracking ref of the public remote is marked as probably published. Never contacts a remote.
    Clean commits and clean file contents (by blob id) are remembered in .git, in one file per HISTORY_VERSION
    and MATCHER_VERSION under a header naming the public keys; a commit with a problem is never remembered."""
    import hashlib
    import subprocess
    pinned = pins()
    problems = pin_problems()
    refs, published_tips = [], []
    for line in git("for-each-ref", "--format=%(objectname) %(objecttype) %(refname)").decode("utf-8").splitlines():
        sha, kind, ref = line.split(" ", 2)
        if (skip and ref.startswith(tuple(skip))) or (only and not ref.startswith(tuple(only))):
            continue
        refs.append((sha, kind.encode(), ref))
        if ref.startswith(f"refs/remotes/{public}/"):
            published_tips.append(sha)
    stash = subprocess.run(["git", "-C", str(ROOT), "log", "-g", "--format=%H", "refs/stash"], capture_output=True,
                           env=dict(os.environ, **GIT_ENV))
    for sha in stash.stdout.decode().split() if stash.returncode == 0 and not only else []:
        refs.append((sha, b"commit", "refs/stash (an older entry)"))
    batch = _Batch()
    try:
        tips, tags, objects = [], [], []
        for sha, kind, ref in refs:
            obj = sha
            for _ in range(64):                            # peel tags; every tag object is scanned
                if kind != b"tag":
                    break
                tags.append(obj)
                head = dict(x.split(b" ", 1) for x in (batch.read(obj) or b"").split(b"\n\n", 1)[0].split(b"\n")
                            if b" " in x)
                obj, kind = head[b"object"].decode(), head[b"type"]
            if kind == b"commit":
                tips.append(obj)
            else:
                objects.append((ref, obj))
        commits = _rev_list(dict.fromkeys(tips)) if tips else []
        texts = {c: _text_or_none(batch.read(f"{c}:Release.lua")) for c in commits}
        parents = {c: _text_or_none(batch.read(f"{c}^:Release.lua")) for c in commits}
        ns = sorted({n for t in list(texts.values()) + list(parents.values()) for n in release_ns(t) if usable_n(n)}
                    | set(pinned))
        header = ("keys " + hashlib.sha256(" ".join(f"{n:x}" for n in ns).encode()).hexdigest() + " "
                  + _runtime_tag())
        cache = history_cache_path()
        done, blobs_done = set(), set()
        try:
            lines = cache.read_text(encoding="utf-8").splitlines()
            if lines[:1] == [header]:
                for line in lines[1:]:
                    kind, _, sha = line.partition(" ")
                    if kind == "c":
                        done.add(sha)
                    elif kind == "b":
                        blobs_done.add(sha)
        except (OSError, UnicodeDecodeError):
            pass
        todo = [c for c in commits if c not in done]
        for commit in todo:
            problems += key_line_check(texts[commit], commit[:8], pinned, had_key=bool(release_ns(parents[commit])))
        found = needles(ns, pinned)
        for tag in dict.fromkeys(tags):
            problems += [f"tag {tag[:8]} {p}" for p in scan("tag object", batch.read(tag) or b"", found)]
        for ref, obj in objects:
            problems += _scan_object(ref, obj, found)
        feed = []
        for commit in todo:
            raw = batch.read(commit) or b""
            parent_lines = [x.split()[1].decode() for x in raw.split(b"\n\n", 1)[0].split(b"\n") if x.startswith(b"parent ")]
            feed.append(f"{commit} {parent_lines[0]}" if len(parent_lines) > 1 else commit)
        out = subprocess.run(["git", "-C", str(ROOT), "diff-tree", "--stdin", "-r", "-z", "--root", "--raw", "--no-renames",
                              "--diff-filter=ACMRT"], input=("\n".join(feed) + "\n").encode(), capture_output=True,
                             check=True, env=dict(os.environ, **GIT_ENV)).stdout if feed else b""
        changed, queue, current, tokens = {c: [] for c in todo}, list(todo), None, split0(out)
        i = 0
        while i < len(tokens):
            token = tokens[i]
            if token.startswith(":") and i + 1 < len(tokens) and current is not None:
                changed[current].append((tokens[i + 1], token.split()[3]))     # (path, new blob id)
                i += 2
                continue
            if queue and token in queue:
                while queue and queue[0] != token:
                    queue.pop(0)
                current = queue.pop(0) if queue else token
            i += 1
        clean, clean_blobs = [], set()
        for commit in todo:
            here = [f"{commit[:8]} {p}" for p in scan("commit object", batch.read(commit) or b"", found)]
            for rel, blob in changed[commit]:
                here += [f"{commit[:8]} {p}" for p in _name_problems(rel, rel, found)]
                if blob in blobs_done or blob in clean_blobs:
                    continue
                data = batch.read(blob)
                if data is None:
                    continue
                got = scan_content(rel, data, found)
                if got:
                    here += [f"{commit[:8]} {p}" for p in got]
                else:
                    clean_blobs.add(blob)
            problems += here
            if not here and not any(p.startswith(commit[:8]) for p in problems):
                clean.append(commit)
    finally:
        batch.close()
    keep_commits = (done & set(commits)) | set(clean)
    if (clean or clean_blobs or not cache.exists()) and _LOADED_HASH and _file_hash() == _LOADED_HASH:
        tmp = cache.with_name(cache.name + ".tmp")
        try:
            tmp.write_text(header + "\n" + "".join(f"c {c}\n" for c in sorted(keep_commits))
                           + "".join(f"b {b}\n" for b in sorted(blobs_done | clean_blobs)), encoding="utf-8", newline="\n")
            os.replace(tmp, cache)
            _prune_history_caches(cache)
        except OSError:
            pass
    if problems and published_tips:
        out_there = {c[:8] for c in _rev_list(published_tips)}
        problems = [p + (f"  [reachable from a refs/remotes/{public} ref: probably published, treat the key as leaked "
                         "and rotate it]" if p[:8] in out_there else "") for p in problems]
    return problems


def _text_or_none(data):
    if data is None:
        return None
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return None


# The git hooks, as install-hooks writes them. Every check lives in the hook itself (shell), so a worktree
# holding an older copy of this file still gets all of them; only the key guard calls back into this file.
#   pre-commit: no file matching .git/info/exclude and no local-only name (HOOK_LOCAL) in the index; then the
#               key guard on staged files.
#   commit-msg: no attribution trailer naming a tool (local merges and messages are otherwise free).
#   pre-push:   in what is about to leave (a new branch: back to what the remote being pushed to really has,
#               asked with git ls-remote, never local remote-tracking refs): no local-only file (by .git/info/exclude or by name), no commit message or
#               remote branch name naming a tool or a local-only file; then the key guard on every pushed file.
#   pre-merge-commit, pre-applypatch: the key guard on what a merge or git am is about to commit.
# Every hook names HOOKS_VERSION; tests/run.py and build_release.py refuse while one is missing or older.
# The name check does not depend on .git/info/exclude, so a fresh clone (or a tool folder nobody has excluded
# yet) is covered too. Tool names are assembled from pieces so this file does not contain them itself.
_P = "".join
# Folders and files that coding tools write into a checkout (their logs, settings and chat history).
HOOK_TOOL_DIRS = [_P(["cla", "ude"]), _P(["ser", "ena"]), _P(["play", "wright"]), _P(["cur", "sor"]),
                  _P(["ai", "der"]), _P(["co", "dex"]), _P(["gem", "ini"]), _P(["wind", "surf"]),
                  _P(["contin", "ue/"])]   # with its slash: "x.continue" is ordinary prose and code
HOOK_TOOLS = "|".join([
    _P(["cla", "ude"]), _P(["anthr", "opic"]), _P(["open", "ai"]), _P(["chat", "gpt"]), _P(["cop", "ilot"]),
    _P(["gem", "ini"]), _P(["wind", "surf"]), _P([r"\bLL", r"Ms?\b"]), _P(["language mo", "del"]),
])
HOOK_LOCAL = "|".join([
    _P(["CLA", r"UDE\.md"]), _P(["AGE", r"NTS?\.md"]), _P(["AGENT", "_Map"]), _P(["GEM", r"INI\.md"]),
    _P(["docs/PL", r"AN\.md"]), _P(["con", r"cept\.md"]), "mockups/", "HOW_TO_SIGN", "side-session-notes",
] + [r"\." + d for d in HOOK_TOOL_DIRS])
HOOKS_VERSION = 4        # in every hook's second line; bump whenever a hook's text changes
HOOK_HEAD = """#!/bin/sh
# Installed by tools/release_sign.py install-hooks (hooks version @VERSION@).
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
    "pre-commit": HOOK_HEAD + """# Refuses a commit that carries a file matching .git/info/exclude or with a local-only name (agent and
# tool files), then a commit that would carry the release signing key (tools/release_sign.py guard).
""" + HOOK_EXCLUDE + """if [ -f "$excl" ]; then
    bad="$(git ls-files --cached -i --exclude-from="$excl")"
    if [ -n "$bad" ]; then
        echo "refused: these files are local-only (.git/info/exclude) and must never be committed:" >&2
        echo "$bad" | sed 's/^/  /' >&2
        echo "unstage them with: git rm --cached <file>" >&2
        exit 1
    fi
fi
bad="$(git ls-files --cached | grep -iE '@LOCAL@')"
if [ -n "$bad" ]; then
    echo "refused: these files have local-only names (agent and tool files) and must never be committed:" >&2
    echo "$bad" | sed 's/^/  /' >&2
    echo "unstage them with: git rm --cached <file>, and add their folder to .git/info/exclude" >&2
    exit 1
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
remote="$1"
dest="${2:-$1}"                                   # the URL being pushed to (pushurl, pushInsteadOf already applied)
export GIT_NO_REPLACE_OBJECTS=1
# What the destination really has (never local remote-tracking refs, never the fetch URL): its tips that exist
# here, as ^<commit>. Asked quietly (no prompt, no sign-in window); one that can't be asked, or that an insteadOf
# rule would send elsewhere, refuses the push (fail closed).
if git config --get-regexp '^url[.].*[.]insteadof$' 2>/dev/null | while read -r k v; do
       case "$dest" in "$v"*) echo hit ;; esac; done | grep -q hit; then
    echo "refused: an insteadOf rule rewrites $dest, so what it already has can't be asked" >&2
    exit 1
fi
if ! listed="$(GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never GIT_ASKPASS= SSH_ASKPASS= \
        GIT_SSH_COMMAND="ssh -o BatchMode=yes" git -c credential.interactive=false ls-remote "$dest" </dev/null 2>/dev/null)"; then
    echo "refused: can't ask $dest (git ls-remote) what it already has, so nothing can be checked against it" >&2
    exit 1
fi
tips="$(echo "$listed" | while read -r s r; do
    [ -n "$s" ] || continue
    c="$(git rev-parse -q --verify "$s^{commit}" 2>/dev/null)" && echo "^$c"
done | sort -u)"
zero=0000000000000000000000000000000000000000
words='@TOOLS@|@LOCAL@'
tmp="$(mktemp)"
echo "$input" | while read -r lref lsha rref rsha; do
    [ -z "$lsha" ] && continue
    [ "$lsha" = "$zero" ] && continue
    echo "${rref#refs/heads/}" | grep -iqE "$words" && echo "branch name $rref" >> "$tmp.msg"
    if [ "$rsha" = "$zero" ] || ! git cat-file -e "$rsha^{commit}" 2>/dev/null; then
        # new, or forced over a tip this repository lacks: back to what the destination really has, else the root
        commits="$(printf '%s\n%s\n' "$lsha" "$tips" | git rev-list --stdin)"
    else
        commits="$(git rev-list "$rsha..$lsha")"
    fi
    for c in $commits; do
        if [ -f "$excl" ]; then
            GIT_INDEX_FILE="$tmp.idx" git read-tree "$c" &&
            GIT_INDEX_FILE="$tmp.idx" git ls-files --cached -i --exclude-from="$excl" | sed "s|^|$c: |" >> "$tmp"
        fi
        git ls-tree -r --name-only "$c" | grep -iE '@LOCAL@' | sed "s|^|$c: |" >> "$tmp"
        git log -1 --format=%B "$c" | grep -inE "$words" | sed "s|^|commit $c message line |" >> "$tmp.msg"
    done
done
rm -f "$tmp.idx"
status=0
if [ -s "$tmp" ]; then
    echo "refused: commits in this push carry local-only files (.git/info/exclude, or agent and tool files by name):" >&2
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
""" + HOOK_GUARD.replace("@RUN@", 'echo "$input" | "$py" "$root/tools/release_sign.py" guard --push "$1" "$dest"; exit $?'),

    # A merge commit and git am skip pre-commit: the same key check on what they are about to commit, as an
    # early warning (pre-push refuses them anyway).
    "pre-merge-commit": HOOK_HEAD + """# Refuses a merge commit that would carry the release signing key (tools/release_sign.py guard).
""" + HOOK_EXCLUDE + HOOK_GUARD.replace("@RUN@", 'exec "$py" "$root/tools/release_sign.py" guard --staged'),

    "pre-applypatch": HOOK_HEAD + """# Refuses a patch (git am) that would carry the release signing key (tools/release_sign.py guard).
""" + HOOK_EXCLUDE + HOOK_GUARD.replace("@RUN@", 'exec "$py" "$root/tools/release_sign.py" guard --staged'),
}


def hook_text(hook):
    return (HOOKS[hook].replace("@TOOLS@", HOOK_TOOLS).replace("@LOCAL@", HOOK_LOCAL)
            .replace("@VERSION@", str(HOOKS_VERSION)))


HOOK_VERSION_LINE = re.compile(r"^# Installed by tools/release_sign\.py install-hooks \(hooks version (\d+)\)\.$", re.M)


def hooks_dir():
    common = pathlib.Path(git("rev-parse", "--git-common-dir").decode().strip())
    return ((common if common.is_absolute() else ROOT / common) / "hooks").resolve()


def hooks_path_setting(where=None):
    """The last core.hooksPath git would use in the checkout `where` (default this one): every config level,
    includeIf, per-worktree config, -c and GIT_CONFIG_* in this process; None when unset. When set, git runs
    the hooks from there instead."""
    values = hooks_path_settings(where)
    return values[-1] if values else None


def hooks_path_settings(where=None):
    import subprocess
    r = subprocess.run(["git", "-C", str(where or ROOT), "config", "--get-all", "core.hooksPath"], capture_output=True,
                       env=dict(os.environ, **GIT_ENV))
    return [v for v in r.stdout.decode("utf-8", errors="replace").splitlines() if v.strip()]


def worktree_roots():
    """Every checkout of this repository (git worktree list), this one first."""
    out = [ROOT]
    for line in git("worktree", "list", "--porcelain").decode("utf-8", errors="replace").splitlines():
        if line.startswith("worktree "):
            path = pathlib.Path(line[9:])
            if path.is_dir() and path.resolve() != ROOT.resolve():
                out.append(path)
    return out


def hooks_problems():
    """Why the key guard's hooks would not run: core.hooksPath sends git elsewhere, or a hook is missing or older
    than this checkout's. A hook from a newer checkout (higher hooks version) is accepted."""
    problems, fix = [], "run: python tools/release_sign.py install-hooks"
    for tree in worktree_roots():                      # each checkout can have its own (worktree config, includeIf)
        for setting in hooks_path_settings(tree):
            where = pathlib.Path(os.path.expanduser(setting))
            where = (where if where.is_absolute() else tree / where).resolve()
            if where != hooks_dir():
                problems.append(f"git hooks: core.hooksPath is set to {setting!r} (in {tree}), so git runs hooks "
                                f"from there and the key guard's hooks in {hooks_dir()} never run; remove it "
                                f"(git -C \"{tree}\" config --show-origin --get-all core.hooksPath shows where), "
                                f"then {fix}")
    for hook in HOOKS:
        path = hooks_dir() / hook
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            problems.append(f"git hooks: {hook} is not installed in {hooks_dir()}; {fix}")
            continue
        if text == hook_text(hook):
            continue
        m = HOOK_VERSION_LINE.search(text)
        # A newer checkout's hook is accepted only while it still runs the key guard as this one's does (every
        # line of ours that calls release_sign.py is in it). A hook can still be forged: this is a tripwire.
        ours = [line for line in hook_text(hook).splitlines() if "release_sign.py" in line and "Installed by" not in line]
        if m and int(m.group(1)) > HOOKS_VERSION and all(line in text.splitlines() for line in ours):
            continue
        problems.append(f"git hooks: {hook} is " + ("older than this checkout's" if not m or int(m.group(1)) < HOOKS_VERSION
                                                    else "changed by hand") + f"; {fix}")
    return problems


def install_hooks():
    """Writes every hook into the repository's shared hooks folder (worktrees use it too); refuses while
    core.hooksPath sends git somewhere else.
    A hook that differs is kept first as <hook>.bak-<date>; a hook that is not ours is left alone."""
    setting = hooks_path_setting()
    if setting is not None:
        where = pathlib.Path(os.path.expanduser(setting))
        if (where if where.is_absolute() else ROOT / where).resolve() != hooks_dir():
            sys.exit(f"core.hooksPath is set to {setting!r}: git would run hooks from there, never these. Remove it "
                     "(git config --show-origin --get core.hooksPath shows where it is set), then run install-hooks again")
    hooks = hooks_dir()
    hooks.mkdir(exist_ok=True)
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
            rest = argv[argv.index("--push") + 1:]
            problems = guard_push(sys.stdin.read().splitlines(), rest[0] if rest else None,
                                  rest[1] if len(rest) > 1 else None)
        elif "--history" in argv:
            rest = argv[argv.index("--history") + 1:]
            problems = guard_history(rest[0] if rest else "origin")
        else:
            problems = guard_tree()
        if problems:
            print("REFUSED by the key guard (the private signing key must never leave this machine):", file=sys.stderr)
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
