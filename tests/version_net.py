"""The version channel with several copies on it (tests/run.py runs it; also on its own):

    python tests/version_net.py        # every case below
    python tests/run.py --only version_net_small_channel,version_net_crowd

Each copy is its own Lua state (wowmock + the whole addon, the test key and
the test-signed notes from tests/scenarios_version.lua). A simulated custom
channel carries every addon message a copy sends on it to every copy joined to
the same channel name, its sender included (the game echoes your own), at the
end of each 0.25 s step. "Old" copies run the Version.lua of the last release
(tests/cross_version.py BASE, read from git): what players who have not
updated run. Without git or that commit (a release package) the old-copy cases
say SKIP and the rest still run.

Cases:
  small_channel   an old copy alone; an updated copy logs in a minute later and
                  asks: the old copy asks again at once and hears the note within
                  about 30-45 s of that ask, not at its next hourly ask.
  old_holder      the same with the updated copy running the last release's code:
                  it answers the new copy's extra ask like any other.
  old_asker       a last-release copy beside a new one, both behind: the new one's
                  extra ask is answered on the channel and both learn.
  crowd           eight copies behind and one holder: one or two extra asks in
                  all (the rest hear the first and stay quiet), one or two
                  answers, everyone learns.
  quiet_realm     one holder that has just answered someone; ten copies behind
                  log in 2 minutes apart and leave 60 s after they learn. The
                  holder answers each asker (at most 5 notes an hour), so the
                  first four learn at once and the rest at their next hourly ask;
                  with the last release's holder (silent 30 minutes after any
                  answer) none learns in the first pass.
"""
import pathlib
import re
import subprocess
import sys

from lupa import lua51

TESTS = pathlib.Path(__file__).resolve().parent
REPO = TESTS.parent
STEP = 0.25
PREFIX = "TALODV"


def toc_files(root):
    toc = next(root.glob("*.toc"))
    out = []
    for line in toc.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            out.append(line.replace("\\", "/"))
    return out


def test_key_and_notes():
    text = (TESTS / "scenarios_version.lua").read_text(encoding="utf-8")
    key = re.search(r"^local KEY = (\{.*\})\s*$", text, re.M).group(1)
    notes = dict(re.findall(r'^\s*\["([\d.]+)"\] = (\{ v = .*\}),\s*$', text, re.M))
    return key, notes


def old_version_source():
    sys.path.insert(0, str(TESTS))
    import cross_version
    try:
        out = subprocess.run(["git", "-C", str(REPO), "show", cross_version.BASE + ":Version.lua"],
                             capture_output=True, check=True)
        return out.stdout.decode("utf-8"), cross_version.OLD_VERSION
    except (OSError, subprocess.CalledProcessError):
        return None, cross_version.OLD_VERSION


BOOT = """
local name, version, guid, key, note, oldSource = ...
if oldSource then
    local real = loadfile
    loadfile = function(path)
        if path:match("/Version%.lua$") then return loadstring(oldSource, "@Version.lua (last release)") end
        return real(path)
    end
end
MOCK.iface = 11509
MOCK.metadata = { Version = version }
MOCK.units.player = { exists = true, guid = guid, name = name, level = 20, faction = "Alliance" }
local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
ns.RELEASE_KEY = key
ns.RELEASE_NOTE = note
MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
MOCK.Tick(0.3)
MOCK.addonMessages = {}
return ns
"""


class Copy:
    def __init__(self, net, name, version, note=None, old=False):
        self.name, self.old = name, old
        lua = self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        g = self.g = lua.globals()
        g.ADDON_DIR = net.root.as_posix()
        g.ADDON_FILES = lua.table_from(net.files)
        g.ADDON_NAME = net.root.name
        lua.execute((TESTS / "wowmock.lua").read_text(encoding="utf-8"))
        key = lua.eval(net.key)
        note_t = lua.eval(net.notes[note]) if note else None
        self.ns = lua.execute(BOOT, name, version, "Player-1-%04d" % (len(net.copies) + 1), key, note_t,
                              net.old_source if old else None)
        self.sent = 0
        self.log = []          # (time, text) sent by this copy
        self.learned = None    # the time it first knew a version newer than its own
        self.loggedIn = False

    def login(self):
        self.g.MOCK.FireEvent("PLAYER_ENTERING_WORLD")
        self.loggedIn = True

    def time(self):
        return self.g.MOCK.time

    def outbox(self):
        msgs = self.g.MOCK.addonMessages
        out = []
        while self.sent < len(msgs):
            self.sent += 1
            m = msgs[self.sent]
            if m[1] == PREFIX and m[3] == "CHANNEL":
                name = None
                for ch, cid in self.g.MOCK.channels.items():
                    if cid == m[4]:
                        name = ch
                out.append((name, m[2]))
                self.log.append((self.time(), m[2]))
        return out

    def joined(self, channel):
        return channel is not None and self.g.MOCK.channels[channel] is not None

    def deliver(self, text, sender):
        self.g.MOCK.FireEvent("CHAT_MSG_ADDON", PREFIX, text, "CHANNEL", sender)

    def newer(self):
        n = self.ns.Version.Newer()
        return n and n.v

    def errors(self):
        db = self.g.TALODDB
        problems = []
        if db and db.errorLog and len(db.errorLog) > 0:
            problems.append(self.name + ": addon error: " + str(db.errorLog[1].stack))
        blocked = list(self.g.MOCK.blocked.values())
        if blocked:
            problems.append(self.name + ": blocked: " + ", ".join(blocked))
        return problems

    def asks(self):
        return [t for t, text in self.log if text.startswith("Q~")]

    def notes(self):
        return [t for t, text in self.log if text.startswith("N~")]


class Net:
    def __init__(self, root, seed, step=STEP):
        self.step = step
        self.root = root
        self.files = toc_files(root)
        self.key, self.notes = test_key_and_notes()
        self.old_source, _ = old_version_source()
        self.copies = []
        self.now = 0.0
        self.seed = seed

    def add(self, *args, **kw):
        c = Copy(self, *args, **kw)
        if not self.copies:
            c.lua.execute("math.randomseed(%d)" % self.seed)   # C rand: one sequence for the whole run
        self.copies.append(c)
        return c

    def run(self, seconds, logins=None):
        """Steps every copy; logins = { time: copy }. Returns at the end."""
        end = self.now + seconds
        while self.now < end - 1e-9:
            for at, c in list((logins or {}).items()):
                if not c.loggedIn and self.now >= at:
                    c.login()
            for c in self.copies:
                c.g.MOCK.Tick(self.step)
            self.now += self.step
            for c in self.copies:
                for channel, text in c.outbox():
                    for other in self.copies:
                        if other.joined(channel):
                            other.deliver(text, c.name)
            for c in self.copies:
                if c.learned is None and c.newer():
                    c.learned = c.time()
                    c.learnedAt = self.now
            # A copy may leave a while after it learned (leave_after s); it is then gone from the channel.
            leave = getattr(self, "leave_after", None)
            if leave is not None:
                self.copies = [c for c in self.copies
                               if getattr(c, "learnedAt", None) is None or self.now - c.learnedAt < leave
                               or getattr(c, "stays", False)]


def small_channel(root, old_holder=False):
    net = Net(root, 11)
    problems = []
    if old_holder and not net.old_source:
        return None
    a = net.add("Alice", "0.25.0")
    h = net.add("Holly", "0.26.0", note="0.26.0", old=old_holder)
    net.run(240, logins={0: a, 60: h})
    holder_ask = h.asks()[0] if h.asks() else None
    if holder_ask is None:
        problems.append("the holder never asked")
    elif a.learned is None:
        problems.append("the old copy never heard the note (asks %s, holder notes %s)" % (a.asks(), h.notes()))
    else:
        took = a.learned - holder_ask
        if took > 45:
            problems.append("heard %.1f s after the holder's ask (want <= 45)" % took)
        if len(a.asks()) != 2:
            problems.append("the old copy asked %d times (want the login ask + one)" % len(a.asks()))
        if len(h.notes()) != 1:
            problems.append("the holder sent %d notes" % len(h.notes()))
        net.result = "heard %.1f s after the holder's ask" % took
    for c in net.copies:
        problems += c.errors()
    return problems, net


def old_asker(root):
    net = Net(root, 23)
    if not net.old_source:
        return None
    problems = []
    old = net.add("Oldie", "0.25.0", old=True)
    new = net.add("Newbie", "0.25.0")
    h = net.add("Holly", "0.26.0", note="0.26.0")
    net.run(240, logins={0: old, 5: new, 60: h})
    for c in (old, new):
        if c.learned is None:
            problems.append(c.name + " never heard the note")
    if len(old.asks()) != 1:
        problems.append("the last-release copy asked %d times (it never asks extra)" % len(old.asks()))
    if len(new.asks()) != 2:
        problems.append("the new copy asked %d times (want 2)" % len(new.asks()))
    if len(h.notes()) != 1:
        problems.append("the holder sent %d notes" % len(h.notes()))
    for c in net.copies:
        problems += c.errors()
    return problems, net


def crowd(root, seed):
    net = Net(root, seed)
    problems = []
    behind = [net.add("Copy%d" % i, "0.25.0") for i in range(8)]
    h = net.add("Holly", "0.26.0", note="0.26.0")
    logins = {i * 2.0: c for i, c in enumerate(behind)}
    logins[60] = h
    net.run(240, logins=logins)
    holder_ask = h.asks()[0] if h.asks() else 0
    extra = sum(1 for c in behind for t in c.asks() if t > holder_ask)
    if not 1 <= extra <= 2:
        problems.append("%d extra asks after the holder's (want 1-2)" % extra)
    if not 1 <= len(h.notes()) <= 2:
        problems.append("the holder sent %d notes" % len(h.notes()))
    slow = [c.name for c in behind if c.learned is None or c.learned - holder_ask > 45]
    if slow:
        problems.append("not heard within 45 s: " + ", ".join(slow))
    times = sorted(c.learned - holder_ask for c in behind if c.learned is not None)
    net.result = "%d extra asks, %d notes, heard %.1f-%.1f s after the holder's ask" % (
        extra, len(h.notes()), times[0], times[-1]) if times else ""
    for c in net.copies:
        problems += c.errors()
    return problems, net


def quiet_realm(root, old_holder=False):
    """The Auditor's quiet-realm case. Returns (problems, net, first, later): `first` =
    copies that learned within 90 s of their login ask, `later` = learned by the end."""
    net = Net(root, 5, step=1.0)
    if old_holder and not net.old_source:
        return None
    problems = []
    h = net.add("Holly", "0.26.0", note="0.26.0", old=old_holder)
    h.stays = True
    first = net.add("First", "0.25.0")
    behind = [net.add("Late%d" % i, "0.25.0") for i in range(10)]
    net.leave_after = 60
    logins = {0: h, 60: first}
    for i, c in enumerate(behind):
        logins[240 + 120 * i] = c
    net.run(240 + 120 * 10 + 3600 + 300, logins=logins)
    if first.learned is None:
        problems.append("the first asker never learned")
    early = [c for c in behind if c.learned is not None and c.asks() and c.learned - c.asks()[0] <= 90]
    late = [c for c in behind if c.learned is not None]
    for c in behind:
        problems += c.errors()
    problems += h.errors()
    net.result = "%d of 10 learned at their login ask, %d of 10 by their next hourly ask; holder sent %d notes" % (
        len(early), len(late), len(h.notes()))
    return problems, net, len(early), len(late)


CASES = ("version_net_small_channel", "version_net_old_holder", "version_net_old_asker", "version_net_crowd",
         "version_net_quiet_realm")


def check(root=None, only=None):
    """[(name, ok, message)]; a case that needs the last release's code without git is reported as SKIP."""
    root = pathlib.Path(root or REPO)
    results = []
    for name in CASES:
        if only and name not in only:
            continue
        if name == "version_net_small_channel":
            out = small_channel(root)
        elif name == "version_net_old_holder":
            out = small_channel(root, old_holder=True)
        elif name == "version_net_old_asker":
            out = old_asker(root)
        elif name == "version_net_quiet_realm":
            got = quiet_realm(root)
            problems, net, early, late = got
            # The holder answers each new asker (5 notes an hour): the 4 after "First" at once,
            # every one by its next hourly ask.
            if early < 4:
                problems.append("only %d of 10 learned at their login ask (want 4: the holder's 5 an hour)" % early)
            if late < 10:
                problems.append("only %d of 10 learned by their next hourly ask" % late)
            old = quiet_realm(root, old_holder=True)
            if old is not None:
                net.result += "; last release's holder: %d of 10 at their login ask, %d by the hourly ask" % (old[2], old[3])
            out = (problems, net)
        else:
            problems, infos = [], []
            for seed in (1, 2, 3):
                p, n = crowd(root, seed)
                problems += ["seed %d: %s" % (seed, x) for x in p]
                infos.append("seed %d: %s" % (seed, n.result))
            out = (problems, None)
            if not problems:
                results.append((name, True, "; ".join(infos)))
                continue
        if out is None:
            results.append((name, None, "SKIP: the last release's Version.lua is not in git here"))
            continue
        problems, net = out
        info = getattr(net, "result", "") if net else ""
        results.append((name, not problems, "\n     ".join(problems) if problems else info))
    return results


if __name__ == "__main__":
    failed = 0
    for name, ok, msg in check():
        print(("SKIP " if ok is None else "PASS " if ok else "FAIL ") + name + ("  (" + msg + ")" if msg and ok is not False else "")
              + ("\n     " + msg if ok is False else ""))
        failed += ok is False
    sys.exit(1 if failed else 0)
