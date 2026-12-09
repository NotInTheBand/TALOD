"""Hidden (secret) values in the shipped Lua, checked from the source (tests/run.py).

A raw value comes only from S.CallRaw (its second result) and lives only in a
name ending in Raw. Such a value may meet type(), assignment, a table value and
pcall'd widget setters; anything that reads it (a truth test, a comparison,
arithmetic, '..', '#', tostring(), indexing, a table key) raises on Forever.

Rule A (fails): every identifier ending in a capital Raw that is used as a value
and meets one of those reads. A trailing "-- raw-ok: <reason>" on the line lets
one through. On "= S.CallRaw(" the second name on the left must end in Raw.
Rule B (advisory, printed only): a name handed to a secret guard (S.Value,
S.IsSecret, S.IsReadable, ns.Hidden, Hidden, issecretvalue) that is compared
with nil or truth-tested within 6 lines, unless it was reassigned from a guard
first or an earlier line returns early on that guard.
"""
import re

KEYWORDS = {"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "if", "in",
            "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"}
RAW_NAME = re.compile(r"^[A-Za-z_]\w*Raw$")
ALLOW = re.compile(r"--\s*raw-ok:\s*\S")
# The token before a Raw that reads it, and the token after.
PREV_READS = {"not", "if", "elseif", "while", "until", "#", "==", "~=", "<", ">", "<=", ">=", "..",
              "+", "-", "*", "/", "%", "^"}
NEXT_READS = {"and", "or", "then", "do", "==", "~=", "<", ">", "<=", ">=", "..", "+", "-", "*", "/",
              "%", "^", "[", ".", ":"}
OPS = ("...", "..", "==", "~=", "<=", ">=")
NUMBER = re.compile(r"0[xX][0-9A-Fa-f]+|(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?")
NAME = re.compile(r"[A-Za-z_]\w*")
LONG_OPEN = re.compile(r"\[(=*)\[")
DIGITS = set("0123456789")
NAME_START = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_")


class Tok:
    __slots__ = ("kind", "v", "line")

    def __init__(self, kind, v, line):
        self.kind, self.v, self.line = kind, v, line

    def __repr__(self):
        return f"{self.v}@{self.line}"


def tokenize(src):
    """(tokens, comments): strings become one 'str' token, comments are dropped
    from the stream and kept as {line: text} (the line a comment starts on)."""
    toks, comments = [], {}
    i, line, n = 0, 1, len(src)
    while i < n:
        c = src[i]
        if c == "\n":
            line += 1
            i += 1
        elif c in " \t\r\f\v":
            i += 1
        elif src.startswith("--", i):
            m = LONG_OPEN.match(src, i + 2)
            if m:
                close = "]" + m.group(1) + "]"
                j = src.find(close, m.end())
                j = n if j < 0 else j + len(close)
            else:
                j = src.find("\n", i)
                j = n if j < 0 else j
            comments[line] = comments.get(line, "") + src[i:j]
            line += src.count("\n", i, j)
            i = j
        elif c == "[" and LONG_OPEN.match(src, i):
            m = LONG_OPEN.match(src, i)
            close = "]" + m.group(1) + "]"
            j = src.find(close, m.end())
            j = n if j < 0 else j + len(close)
            toks.append(Tok("str", "<str>", line))
            line += src.count("\n", i, j)
            i = j
        elif c in "\"'":
            j = i + 1
            while j < n and src[j] != c:
                if src[j] == "\\":
                    j += 1
                elif src[j] == "\n":
                    break
                j += 1
            toks.append(Tok("str", "<str>", line))
            line += src.count("\n", i, min(j + 1, n))
            i = j + 1
        elif c in DIGITS or (c == "." and i + 1 < n and src[i + 1] in DIGITS):
            m = NUMBER.match(src, i)
            toks.append(Tok("num", m.group(0), line))
            i = m.end()
        elif c in NAME_START:
            m = NAME.match(src, i)
            w = m.group(0)
            toks.append(Tok("kw" if w in KEYWORDS else "name", w, line))
            i = m.end()
        else:
            op = next((o for o in OPS if src.startswith(o, i)), c)
            toks.append(Tok("op", op, line))
            i += len(op)
    return toks, comments


def _match_back(toks, k, open_, close):
    """Index of the bracket that opens the one closing at k."""
    depth = 0
    for j in range(k, -1, -1):
        if toks[j].v == close and toks[j].kind == "op":
            depth += 1
        elif toks[j].v == open_ and toks[j].kind == "op":
            depth -= 1
            if depth == 0:
                return j
    return -1


def _match_fwd(toks, j, open_, close):
    depth = 0
    for k in range(j, len(toks)):
        if toks[k].v == open_ and toks[k].kind == "op":
            depth += 1
        elif toks[k].v == close and toks[k].kind == "op":
            depth -= 1
            if depth == 0:
                return k
    return len(toks) - 1


def _v(toks, i):
    return toks[i].v if 0 <= i < len(toks) and toks[i].kind != "str" else None


def _is_call_paren(toks, j):
    """True when the '(' at j opens a call's arguments (or a function's parameters)."""
    p = toks[j - 1] if j > 0 else None
    if p is None:
        return False
    if p.kind == "kw":
        return p.v == "function"
    return p.kind in ("name", "str") or p.v in (")", "]")


def raw_reads(toks):
    """(index, why) for every Raw value read in the token stream."""
    out = []
    for i, t in enumerate(toks):
        if t.kind != "name" or not RAW_NAME.match(t.v):
            continue
        prev, nxt = _v(toks, i - 1), _v(toks, i + 1)
        if prev == "function":
            continue
        if nxt == "(" or (i + 1 < len(toks) and (toks[i + 1].kind == "str" or nxt == "{")):
            continue   # a call
        if prev in PREV_READS:
            out.append((i, f"after '{prev}'"))
            continue
        if nxt in NEXT_READS:
            out.append((i, "indexed" if nxt in ("[", ".", ":") else f"before '{nxt}'"))
            continue
        if nxt == "]":
            out.append((i, "a table key [...]"))
            continue
        # The last operand of a parenthesised group: the group stands for it.
        k = i + 1
        while _v(toks, k) == ")":
            j = _match_back(toks, k, "(", ")")
            if j < 0:
                break
            if _is_call_paren(toks, j):
                if _v(toks, j - 1) == "tostring":
                    out.append((i, "inside tostring()"))
                break
            before, after = _v(toks, j - 1), _v(toks, k + 1)
            if before in PREV_READS:
                out.append((i, f"a group (...) after '{before}'"))
                break
            if after in NEXT_READS:
                out.append((i, f"a group (...) before '{after}'"))
                break
            if after == "]":
                out.append((i, "a table key [(...)]"))
                break
            k += 1
    return out


def _lhs_targets(toks, e):
    """Left-hand targets of the '=' at e, left to right, each as its token list."""
    targets, i = [], e - 1
    while i >= 0:
        end = i
        while i >= 0:
            v = _v(toks, i)
            if toks[i].kind == "name":
                i -= 1
                if _v(toks, i) in (".", ":"):
                    i -= 1
                    continue
                break
            if v == "]":
                i = _match_back(toks, i, "[", "]") - 1
                continue
            break
        if i == end:
            break
        targets.append(toks[i + 1:end + 1])
        if _v(toks, i) == ",":
            i -= 1
            continue
        break
    return list(reversed(targets))


def _target_name(target):
    depth, last = 0, None
    for t in target:
        if t.v == "[" and t.kind == "op":
            depth += 1
        elif t.v == "]" and t.kind == "op":
            depth -= 1
        elif depth == 0 and t.kind == "name":
            last = t.v
    return last


def callraw_names(toks):
    """(index, text) for '= S.CallRaw(' whose second name on the left does not end in Raw."""
    out = []
    for i in range(len(toks) - 3):
        if (_v(toks, i) == "=" and _v(toks, i + 1) == "S" and _v(toks, i + 2) == "."
                and _v(toks, i + 3) == "CallRaw" and _v(toks, i + 4) == "("):
            targets = _lhs_targets(toks, i)
            if len(targets) >= 2:
                name = _target_name(targets[1])
                if not (name and RAW_NAME.match(name)):
                    out.append((i, " ".join(t.v for t in targets[1])))
    return out


def rule_a(src, label):
    toks, comments = tokenize(src)
    lines = src.splitlines()

    def allowed(line):
        return bool(ALLOW.search(comments.get(line, "")))

    def text(line):
        return lines[line - 1].strip() if 0 < line <= len(lines) else ""

    problems = []
    for i, why in raw_reads(toks):
        ln = toks[i].line
        if not allowed(ln):
            problems.append(f"{label}:{ln} reads the hidden value {toks[i].v} ({why}): {text(ln)}")
    for i, name in callraw_names(toks):
        ln = toks[i].line
        if not allowed(ln):
            problems.append(f"{label}:{ln} stores S.CallRaw's hidden result in {name} (not a name ending in Raw): {text(ln)}")
    return problems


GUARDS = {("S", "Value"), ("S", "IsSecret"), ("S", "IsReadable"), ("ns", "Hidden"), (None, "Hidden"),
          (None, "issecretvalue")}
BIN_OPS = {"==", "~=", "<", ">", "<=", ">=", "..", "+", "-", "*", "/", "%", "^", "#"}
TRUTH_NEXT = {"and", "or", "then", "do"}


def _guard_at(toks, i):
    """The guard call whose name token is at i: (open paren index) or None."""
    if toks[i].kind != "name" or _v(toks, i + 1) != "(":
        return None
    if _v(toks, i - 1) in (".", ":"):
        base = _v(toks, i - 2)
        if _v(toks, i - 1) == "." and (base, toks[i].v) in GUARDS and _v(toks, i - 3) not in (".", ":"):
            return i + 1
        return None
    return i + 1 if (None, toks[i].v) in GUARDS else None


def rule_b(src, label, window=6):
    toks, _ = tokenize(src)
    lines = src.splitlines()
    guarded = {}      # name -> [(guard token index, line)]
    inside = set()    # token indexes of guard arguments
    fresh = {}        # name -> [token index where it is (re)assigned from a guard]
    early = {}        # name -> [line of an early-return guard]
    for i in range(len(toks)):
        p = _guard_at(toks, i)
        if p is None:
            continue
        close = _match_fwd(toks, p, "(", ")")
        inside.update(range(p, close + 1))
        arg = toks[p + 1] if p + 1 < len(toks) else None
        if not (arg and arg.kind == "name" and _v(toks, p + 2) in (")", ",")):
            continue
        name = arg.v
        line = toks[i].line
        guarded.setdefault(name, []).append((i, line))
        start = i - 2 if _v(toks, i - 1) == "." else i
        # Reassigned from a guard: the guard sits on the right of an '=' whose
        # targets include the name (x = S.Value(x), x = ok and S.Value(x) or nil).
        for e in range(start - 1, -1, -1):
            if toks[e].line != line:
                break
            if _v(toks, e) == "=":
                if any(len(tg) == 1 and tg[0].v == name for tg in _lhs_targets(toks, e)):
                    fresh.setdefault(name, []).append(e)
                break
        # An early return on the same line: if [not] <guard>(x) [or ...] then return
        for s in range(start - 1, -1, -1):
            if toks[s].line != line or _v(toks, s) == "and":
                break
            if _v(toks, s) in ("if", "elseif"):
                k = close + 1
                while k < len(toks) and toks[k].line == line and _v(toks, k) not in ("then", "and"):
                    k += 1
                if _v(toks, k) == "then" and _v(toks, k + 1) == "return":
                    early.setdefault(name, []).append(line)
                break
    out = []
    for i, t in enumerate(toks):
        if t.kind != "name" or t.v not in guarded or i in inside:
            continue
        if _v(toks, i - 1) in (".", ":") or _v(toks, i + 1) in ("(", "=", ".", ":", "["):
            continue
        near = [g for g, ln in guarded[t.v] if abs(ln - t.line) <= window]
        if not near:
            continue
        if any(ln < t.line for ln in early.get(t.v, ())):
            continue
        if any(f < i for f in fresh.get(t.v, ()) if abs(toks[f].line - t.line) <= window):
            continue
        prev, nxt = _v(toks, i - 1), _v(toks, i + 1)
        nil_cmp = (nxt in ("==", "~=") and _v(toks, i + 2) == "nil") or (prev in ("==", "~=") and _v(toks, i - 2) == "nil")
        # A whole operand in a boolean place: not x, or x between if/and/or/(/=
        # and and/or/then/do (a comparison with a value other than nil is not
        # this rule's, nor is the right side of 'a or x' left untested).
        truth = prev == "not" or (prev not in BIN_OPS and nxt in TRUTH_NEXT)
        if nil_cmp or truth:
            how = "compared with nil" if nil_cmp else "truth-tested"
            out.append(f"{label}:{t.line} {t.v} is {how} next to a secret guard: {lines[t.line - 1].strip()}")
    return out


# The four shapes fixed for 0.35.1 (as they were), then synthetic ones.
SHOULD_FLAG = [
    'if icon == nil and iconRaw == nil then end',
    'if (value or valueRaw) and (max or maxRaw)\n then end',
    'if v.powerRaw or v.powerMaxRaw then end',
    'if (value or valueRaw) and (max or maxRaw) then end',
    'local a = (value or valueRaw) and x',
    'if not hpRaw then end',
    'if hpRaw == nil then end',
    'local n = #textRaw',
    'local y = t[keyRaw]',
    'local s = tostring(vRaw)',
    'local z = vRaw.x',
    'local hp, hpValue = S.CallRaw(UnitHealth, unit)',
    'local s = "x" .. textRaw',
    'local d = hpRaw + 1',
    'local m = vRaw:Get()',
    'local u = { [keyRaw] = 1 }',
    'local w = not (value or valueRaw)',
    'local b = not hpRaw',
    'local c = cond and hpRaw or 0',
    'v.hp, v.hpValue = S.CallRaw(UnitHealth, unit)',
]
SHOULD_PASS = [
    'if type(value or valueRaw) ~= "nil" then end',
    'local ok = pcall(bar.SetValue, bar, value or valueRaw)',
    'if hpRaw == nil then end -- raw-ok: fixture, the allowlist',
    '-- if not hpRaw then end',
    'local e = 1 -- caf\u00e9: hpRaw == nil',
    'local function SetBarRaw(holder, w, value, valueRaw) end',
    'function SetBarRaw(holder, value, valueRaw) end',
    'f.hpRaw = hpRaw',
    'local hp, hpRaw = S.CallRaw(UnitHealth, unit)',
    'v.hp, v.hpRaw = S.CallRaw(UnitHealth, unit)',
    'local x = { hpRaw = hpRaw, n = 1 }',
    'return value or valueRaw',
    'local s = "hpRaw == nil" -- hpRaw == nil',
    '--[[ if not hpRaw then end ]] local q = 1',
    'local r = [[ #textRaw ]]',
    'if SetBarRaw(r.health, c.w, v.hp, v.hpRaw) then end',
    'local t = type(hpRaw) ~= "nil" and 1',
    'local p = pcall(f, (value or valueRaw))',
]


def self_test():
    """Rule A against its fixture: every SHOULD_FLAG line flagged, no SHOULD_PASS line."""
    problems = []
    for n, case in enumerate(SHOULD_FLAG, 1):
        if not rule_a(case, f"flag{n}"):
            problems.append(f"self-test: not flagged: {case!r}")
    for n, case in enumerate(SHOULD_PASS, 1):
        hits = rule_a(case, f"pass{n}")
        if hits:
            problems.append(f"self-test: flagged but fine: {case!r} -> {hits[0]}")
    # Rule B: the two shapes of 0.35.1's audit, and the early-return guard.
    b_flag = ['if not me and name ~= nil and type(S.Value(name)) ~= "string" then end',
              'local raw = l.leftText\nlocal t = S.Value(raw)\nif raw ~= nil and type(t) ~= "string" then return nil end']
    b_pass = ['if S.IsSecret(raw) then return nil end\nif raw == nil then return end',
              'local x = S.Value(x)\nif x then end',
              'if type(name) ~= "nil" and type(S.Value(name)) ~= "string" then end']
    for case in b_flag:
        if not rule_b(case, "b"):
            problems.append(f"self-test: rule B misses {case!r}")
    for case in b_pass:
        hits = rule_b(case, "b")
        if hits:
            problems.append(f"self-test: rule B flags a guarded case {case!r} -> {hits[0]}")
    return problems


def check(root, files):
    """(failures, advisories) over the shipped Lua files (paths relative to root)."""
    failures, advisories = [], []
    for rel in files:
        src = (root / rel).read_text(encoding="utf-8")
        failures += rule_a(src, rel)
        advisories += rule_b(src, rel)
    return failures, advisories
