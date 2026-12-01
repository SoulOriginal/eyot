#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Performance measurements of the Eyot host.

Runs the host under test in an isolated environment, drives it through the
public D-Bus API and measures it from the outside (/proc) and from inside (the
frame record of EYOT_PERF_FRAMES and the Debug interface of EYOT_DEBUG=1).

    perf.py run --host BUILD/src/eyot/eyot [--out DIR] [--label NAME] [--quick]
                [--only startup,idle,transitions,leak,update,media] [--presets a,b]
                [--session nested|current] [--host-env NAME=VALUE ...]
    perf.py compare BEFORE.json AFTER.json      before/after table (Markdown)
    perf.py report RESULT.json                  the tables of one run again

Sessions:
  nested   (default) a private bus (tests/dbus/session.conf: no activation)
           and a headless KWin (kwin_wayland --virtual) of its own: nothing
           appears on the screen and nothing of the running session is used.
           The host gets the environment of a Plasma session (--desktop).
  current  the running Plasma session (WAYLAND_DISPLAY and the session bus);
           no other Eyot may own the bus name.

Needs: Python 3 with PyGObject (Gio), kwin_wayland and dbus-daemon for the
nested session. The exit status is 1 when an idle or frame-cost criterion fails.
"""

import argparse
import atexit
import json
import math
import os
import platform
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

from gi.repository import Gio, GLib

NAME = "io.github.eyotisland.Eyot"
PATH = "/io/github/eyotisland/Eyot"
IFACE = "io.github.eyotisland.Eyot1"
DEBUG_PATH = PATH + "/Debug"
DEBUG_IFACE = IFACE + ".Debug"
TOKEN = "perf-token-0123456789abcdef"
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
PRESETS = ["three-part", "classic", "glass"]

# Criteria: an idle host stays under 0.1 % of one CPU and 1 wake-up per second, with no running
# animations; the p95 frame cost stays within one 60 Hz frame; memory grows by at most 2 MB over
# 1000 show/update/end cycles.
IDLE_CPU_PCT = 0.1          # % of one CPU
IDLE_WAKEUPS = 1.0          # context switches per second
FRAME_BUDGET_MS = 16.7      # p95 of the frame cost (CPU of the busier of the GUI and render threads)
LEAK_MB = 2.0               # PSS growth over 1000 show/update/end cycles after a warm-up of 300


def mono():
    return time.monotonic_ns()


# Every child runs in a process group of its own; all of them are killed on any exit.
CHILDREN = []


def spawn(argv, **kw):
    p = subprocess.Popen(argv, start_new_session=True, **kw)
    CHILDREN.append(p)
    return p


def kill_group(p, sig):
    try:
        os.killpg(p.pid, sig)
    except OSError:
        pass


def reap(p, timeout):
    try:
        p.wait(timeout)
        return True
    except subprocess.TimeoutExpired:
        return False


@atexit.register
def kill_children():
    for p in reversed(CHILDREN):
        if p.poll() is None:
            kill_group(p, signal.SIGTERM)
    for p in reversed(CHILDREN):
        if p.poll() is None and not reap(p, 5):
            kill_group(p, signal.SIGKILL)
            reap(p, 5)
    del CHILDREN[:]


def log(*args):
    print(*args, file=sys.stderr, flush=True)


# --- numbers -------------------------------------------------------------------------

def pct(values, p):
    """Nearest-rank percentile; None for no values."""
    if not values:
        return None
    s = sorted(values)
    k = max(0, min(len(s) - 1, int(math.ceil(p / 100.0 * len(s))) - 1))
    return s[k]


def dist(values):
    if not values:
        return {"n": 0, "p50": None, "p95": None, "max": None, "mean": None}
    return {"n": len(values), "p50": round(pct(values, 50), 3), "p95": round(pct(values, 95), 3),
            "max": round(max(values), 3), "mean": round(sum(values) / len(values), 3)}


# --- /proc ---------------------------------------------------------------------------

def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def tasks(pid):
    """{tid: (comm, cpu_ns, voluntary, involuntary)} of the live threads of pid."""
    out = {}
    try:
        tids = os.listdir("/proc/%d/task" % pid)
    except OSError:
        return out
    for tid in tids:
        base = "/proc/%d/task/%s/" % (pid, tid)
        try:
            cpu = int(read(base + "schedstat").split()[0])
            comm = read(base + "comm").strip()
            st = read(base + "status")
        except (OSError, ValueError, IndexError):
            continue
        v = int(re.search(r"^voluntary_ctxt_switches:\s+(\d+)", st, re.M).group(1))
        nv = int(re.search(r"^nonvoluntary_ctxt_switches:\s+(\d+)", st, re.M).group(1))
        out[int(tid)] = (comm, cpu, v, nv)
    return out


def system_busy():
    """(busy, total) jiffies of all CPUs from /proc/stat."""
    f = [int(x) for x in read("/proc/stat").split("\n", 1)[0].split()[1:]]
    idle = f[3] + (f[4] if len(f) > 4 else 0)
    return sum(f) - idle, sum(f)


def sample(pid):
    return {"t": mono(), "tasks": tasks(pid), "system": system_busy()}


QUIET = {"limit": 50.0, "timeout": 180.0}
# Settings every host of a run gets on top of the defaults (--settings, for experiments).
EXTRA_SETTINGS = {}


def wait_quiet(what):
    """Waits (up to QUIET timeout) until the machine is quiet: less than QUIET limit % of one CPU
    busy over 2 s, so that other work does not disturb the measurement. Returns the load seen."""
    if QUIET["limit"] <= 0:
        return None
    deadline = time.time() + QUIET["timeout"]
    said = False
    while True:
        b0, t0 = system_busy()
        time.sleep(2.0)
        b1, t1 = system_busy()
        load = 100.0 * (os.cpu_count() or 1) * (b1 - b0) / max(1, t1 - t0)
        if load < QUIET["limit"] or time.time() > deadline:
            if said:
                log("perf: %s: machine load %.0f %% of one CPU, going on" % (what, load))
            return round(load, 1)
        if not said:
            log("perf: %s: waiting for a quiet machine (load %.0f %% of one CPU)" % (what, load))
            said = True


def usage(a, b):
    """CPU and wake-ups between two samples of one process. Threads born in between
    count from zero; threads gone in between are left out."""
    secs = max(1e-9, (b["t"] - a["t"]) / 1e9)
    cpu = 0
    vol = invol = 0
    per = {}
    for tid, (comm, c, v, nv) in b["tasks"].items():
        _, c0, v0, nv0 = a["tasks"].get(tid, (comm, 0, 0, 0))
        dc, dv, dn = c - c0, v - v0, nv - nv0
        cpu += dc
        vol += dv
        invol += dn
        key = re.sub(r"\d+$", "#", comm)
        p = per.setdefault(key, [0, 0])
        p[0] += dc
        p[1] += dv + dn
    threads = {k: {"cpuMs": round(c / 1e6, 2), "wakeups": w} for k, (c, w) in sorted(per.items())
               if c or w}
    # Load of the whole machine in the window, in % of one CPU (everything, this process included).
    system = None
    if a.get("system") and b.get("system"):
        busy, total = b["system"][0] - a["system"][0], b["system"][1] - a["system"][1]
        system = round(100.0 * (os.cpu_count() or 1) * busy / total, 1) if total > 0 else None
    return {"seconds": round(secs, 3), "cpuMs": round(cpu / 1e6, 3),
            "cpuPct": round(100.0 * cpu / 1e9 / secs, 4),
            "wakeups": vol + invol, "voluntary": vol, "involuntary": invol,
            "wakeupsPerSec": round((vol + invol) / secs, 3), "voluntaryPerSec": round(vol / secs, 3),
            "threads": threads, "systemPct": system}


def memory(pid):
    m = {}
    try:
        for line in read("/proc/%d/smaps_rollup" % pid).splitlines():
            parts = line.split()
            if len(parts) >= 3 and parts[-1] == "kB":
                m[parts[0].rstrip(":")] = int(parts[1])
        for line in read("/proc/%d/status" % pid).splitlines():
            k, _, v = line.partition(":")
            if k in ("VmHWM", "VmRSS", "RssAnon", "RssFile", "RssShmem", "VmData", "Threads"):
                m[k] = int(v.split()[0])
    except OSError:
        pass
    kb = lambda k: m.get(k, 0)
    return {"rssKb": kb("Rss"), "pssKb": kb("Pss"), "ussKb": kb("Private_Clean") + kb("Private_Dirty"),
            "pssAnonKb": kb("Pss_Anon"), "pssFileKb": kb("Pss_File"), "anonKb": kb("Anonymous"),
            "privateDirtyKb": kb("Private_Dirty"), "peakRssKb": kb("VmHWM"), "rssAnonKb": kb("RssAnon"),
            "rssFileKb": kb("RssFile"), "threads": kb("Threads")}


# --- frame record (src/eyot/frameprobe.h) --------------------------------------------

class Frames:
    def __init__(self, path):
        self.events = {}
        # (window, animating, beforeSync, afterSync, beforeRender, afterRender, swapped, guiCpu, renderCpu)
        self.frames = []
        try:
            text = read(path)
        except OSError:
            return
        for line in text.splitlines():
            p = line.split()
            if not p or p[0] == "#":
                continue
            if p[0] == "e" and len(p) == 3:
                self.events.setdefault(p[1], int(p[2]))
            elif p[0] == "f" and len(p) in (8, 10):
                f = tuple(int(x) for x in p[1:])
                self.frames.append(f if len(f) == 9 else f + (0, 0))
        self.frames.sort(key=lambda f: f[6])

    def between(self, t0, t1):
        return [f for f in self.frames if t0 <= f[6] < t1]

    def first_swap(self):
        return self.frames[0][6] if self.frames else None


def frame_costs(frames):
    """Per-frame CPU (ms) of the GUI thread, of the render thread, and the frame cost: the
    larger of the two (they work in parallel; either one over a refresh period drops a frame).
    Waiting for the compositor is not CPU time and is not counted."""
    gui = [f[7] / 1e6 for f in frames if f[7] > 0]
    render = [f[8] / 1e6 for f in frames if f[8] > 0]
    cost = [max(f[7], f[8]) / 1e6 for f in frames if f[7] > 0 or f[8] > 0]
    return gui, render, cost


def frame_stats(frames, period_ms, t0=None):
    """Timing of the frames of one burst (a transition): intervals between presented frames,
    skipped refreshes and the per-frame CPU cost."""
    sw = [f[6] for f in frames]
    iv = [(b - a) / 1e6 for a, b in zip(sw, sw[1:])]
    gui, render, cost = frame_costs(frames)
    late = 1.5 * period_ms
    skipped = sum(max(0, int(round(x / period_ms)) - 1) for x in iv if x > late)
    out = {"frames": len(frames), "interval": dist(iv), "cost": dist(cost), "gui": dist(gui),
           "render": dist(render), "skipped": skipped,
           "durationMs": round((sw[-1] - sw[0]) / 1e6, 1) if len(sw) > 1 else 0}
    if t0 is not None and sw:
        out["latencyMs"] = round((sw[0] - t0) / 1e6, 1)
    return out


# --- D-Bus -------------------------------------------------------------------------

def var(value):
    if isinstance(value, GLib.Variant):
        return value
    if isinstance(value, bool):
        return GLib.Variant("b", value)
    if isinstance(value, int):
        return GLib.Variant("i", value)
    if isinstance(value, float):
        return GLib.Variant("d", value)
    if isinstance(value, str):
        return GLib.Variant("s", value)
    if isinstance(value, dict):
        return GLib.Variant("a{sv}", {k: var(v) for k, v in value.items()})
    raise TypeError(value)


def asv(d):
    return {k: var(v) for k, v in d.items()}


class Client:
    """One connection (one unique name, one rate-limit bucket) to the bus under test."""

    def __init__(self, address):
        flags = Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION
        self.conn = Gio.DBusConnection.new_for_address_sync(address, flags, None, None)

    def call(self, method, params, reply=None, path=PATH, iface=IFACE, timeout=5000):
        r = self.conn.call_sync(NAME, path, iface, method, params,
                                GLib.VariantType(reply) if reply else None,
                                Gio.DBusCallFlags.NO_AUTO_START, timeout, None)
        return r.unpack() if r is not None else None

    def show(self, aid, props):
        return self.call("Show", GLib.Variant("(sa{sv})", (aid, asv(props))), "(s)")[0]

    def update(self, aid, props):
        self.call("Update", GLib.Variant("(sa{sv})", (aid, asv(props))))

    def end(self, aid, opts=None):
        self.call("End", GLib.Variant("(sa{sv})", (aid, asv(opts or {}))))

    def flash(self, props):
        return self.call("Flash", GLib.Variant("(a{sv})", (asv(props),)), "(s)")[0]

    def counters(self):
        return self.call("Counters", None, "(a{sv})", path=DEBUG_PATH, iface=DEBUG_IFACE)[0]

    def reset(self):
        self.call("Reset", None, path=DEBUG_PATH, iface=DEBUG_IFACE)

    def name_owned(self):
        r = self.conn.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                "NameHasOwner", GLib.Variant("(s)", (NAME,)), GLib.VariantType("(b)"),
                                Gio.DBusCallFlags.NONE, 2000, None)
        return r.unpack()[0]

    def close(self):
        try:
            self.conn.close_sync(None)
        except GLib.Error:
            pass


def pump():
    ctx = GLib.MainContext.default()
    while ctx.pending():
        ctx.iteration(False)


# --- the environment -------------------------------------------------------------------

class Session:
    """The compositor and the bus the host runs on."""

    def __init__(self, mode, workdir, width, height, desktop="plasma"):
        self.mode = mode
        self.workdir = workdir
        self.kwin_pid = None
        self.env = dict(os.environ)
        if not self.env.get("LANG"):
            self.env["LANG"] = "C.UTF-8"
        if mode == "nested":
            self._start_nested(width, height, desktop)
        else:
            if not self.env.get("WAYLAND_DISPLAY") or not self.env.get("DBUS_SESSION_BUS_ADDRESS"):
                raise SystemExit("perf: --session current needs WAYLAND_DISPLAY and DBUS_SESSION_BUS_ADDRESS")
            self.address = self.env["DBUS_SESSION_BUS_ADDRESS"]
            self.kwin_pid = self._find("kwin_wayland")
        self.client = Client(self.address)
        if self.client.name_owned():
            raise SystemExit("perf: %s is already owned on this bus; stop that host first" % NAME)

    def _start_nested(self, width, height, desktop):
        conf = os.path.join(REPO, "tests", "dbus", "session.conf")
        out = subprocess.run(["dbus-daemon", "--config-file=" + conf, "--print-address=1", "--print-pid=1",
                              "--fork"], check=True, capture_output=True, text=True).stdout.split("\n")
        self.address, self.bus_pid = out[0].strip(), int(out[1])
        runtime = self.env.get("XDG_RUNTIME_DIR") or "/run/user/%d" % os.getuid()
        self.socket = "eyot-perf-%d" % os.getpid()
        self.runtime = runtime
        atexit.register(self.close)
        kenv = dict(self.env, DBUS_SESSION_BUS_ADDRESS=self.address, XDG_RUNTIME_DIR=runtime)
        for k in ("WAYLAND_DISPLAY", "DISPLAY", "WAYLAND_SOCKET"):
            kenv.pop(k, None)
        klog = open(os.path.join(self.workdir, "kwin.log"), "w")
        kwin = spawn(["kwin_wayland", "--virtual", "--no-lockscreen", "--socket", self.socket,
                      "--width", str(width), "--height", str(height)],
                     env=kenv, stdout=klog, stderr=subprocess.STDOUT)
        self.kwin = kwin
        self.kwin_pid = kwin.pid
        sock = os.path.join(runtime, self.socket)
        deadline = time.time() + 20
        while not os.path.exists(sock):
            if kwin.poll() is not None or time.time() > deadline:
                raise SystemExit("perf: the nested KWin did not start (see %s/kwin.log)" % self.workdir)
            time.sleep(0.05)
        time.sleep(1.0)
        self.env = dict(self.env, DBUS_SESSION_BUS_ADDRESS=self.address, WAYLAND_DISPLAY=self.socket,
                        XDG_RUNTIME_DIR=runtime)
        self.env.pop("DISPLAY", None)
        if desktop == "plasma":
            # As in a Plasma session: Qt then loads Plasma's platform theme into the host.
            self.env.update(KDE_FULL_SESSION="true", XDG_CURRENT_DESKTOP="KDE", KDE_SESSION_VERSION="6",
                            XDG_SESSION_DESKTOP="KDE")
        else:
            for k in ("KDE_FULL_SESSION", "XDG_CURRENT_DESKTOP", "KDE_SESSION_VERSION", "XDG_SESSION_DESKTOP",
                      "QT_QPA_PLATFORMTHEME"):
                self.env.pop(k, None)

    @staticmethod
    def _find(comm):
        for d in os.listdir("/proc"):
            if d.isdigit():
                try:
                    if read("/proc/%s/comm" % d).strip() == comm and os.stat("/proc/" + d).st_uid == os.getuid():
                        return int(d)
                except OSError:
                    pass
        return None

    def renderer(self):
        try:
            r = self.client.conn.call_sync("org.kde.KWin", "/KWin", "org.kde.KWin", "supportInformation", None,
                                           GLib.VariantType("(s)"), Gio.DBusCallFlags.NO_AUTO_START, 5000, None)
            info = r.unpack()[0]
        except GLib.Error:
            return {}
        pick = lambda key: (re.search(r"^%s:\s*(.+)$" % re.escape(key), info, re.M) or [None, None])[1]
        return {"renderer": pick("OpenGL renderer string"), "refreshMilliHz": pick("Refresh Rate"),
                "compositing": pick("Compositing Type")}

    def close(self):
        if getattr(self, "closed", False):
            return
        self.closed = True
        if getattr(self, "client", None):
            self.client.close()
        kwin = getattr(self, "kwin", None)
        if kwin is not None and kwin.poll() is None:
            # KWin may crash on SIGTERM while clients are still connected; no core dumps.
            kill_group(kwin, signal.SIGKILL)
            reap(kwin, 5)
        kill_children()
        if self.mode != "nested":
            return
        # Anything still connected to the nested compositor or the private bus goes too.
        mine = ("WAYLAND_DISPLAY=" + self.socket).encode(), ("DBUS_SESSION_BUS_ADDRESS=" + self.address).encode()
        for d in os.listdir("/proc"):
            if not d.isdigit() or int(d) in (os.getpid(), self.bus_pid):
                continue
            try:
                env = open("/proc/%s/environ" % d, "rb").read().split(b"\0")
            except OSError:
                continue
            if any(e in mine for e in env):
                try:
                    os.kill(int(d), signal.SIGKILL)
                except OSError:
                    pass
        try:
            os.kill(self.bus_pid, signal.SIGTERM)
        except OSError:
            pass
        for f in (self.socket, self.socket + ".lock"):
            try:
                os.unlink(os.path.join(self.runtime, f))
            except OSError:
                pass


class Host:
    """One run of the host under test."""

    def __init__(self, session, binary, workdir, preset, settings=None, extra_env=None, cold=False, tag="host"):
        self.session = session
        self.frames_path = os.path.join(workdir, tag + ".frames")
        self.log_path = os.path.join(workdir, tag + ".log")
        config = os.path.join(workdir, "config")
        cache = os.path.join(workdir, "cache")
        os.makedirs(os.path.join(config, "eyot"), exist_ok=True)
        os.makedirs(cache, exist_ok=True)
        home_cache = os.path.join(os.path.expanduser("~"), ".cache")
        # Font and shader caches of the system stay warm; only Eyot's own cache is cold.
        for keep in ("fontconfig", "mesa_shader_cache", "mesa_shader_cache_db"):
            src, dst = os.path.join(home_cache, keep), os.path.join(cache, keep)
            if os.path.exists(src) and not os.path.lexists(dst):
                os.symlink(src, dst)
        if cold:
            shutil.rmtree(os.path.join(cache, "eyot"), ignore_errors=True)
        doc = {"schemaVersion": 1, "preset": preset,
               "timeouts": {"alert": 2.0, "hud": 1.5, "flash": 1.5}}
        for k, v in list(EXTRA_SETTINGS.items()) + list((settings or {}).items()):
            doc[k] = v
        with open(os.path.join(config, "eyot", "settings.json"), "w") as f:
            json.dump(doc, f)
        env = dict(session.env, XDG_CONFIG_HOME=config, XDG_CACHE_HOME=cache, QT_QPA_PLATFORM="wayland",
                   EYOT_DEBUG="1", EYOT_PERF_FRAMES=self.frames_path, QT_FORCE_STDERR_LOGGING="1")
        env.update(extra_env or {})
        client = session.client
        self.name_at = None

        def owner_changed(_c, _s, _p, _i, _n, params):
            _name, _old, new = params.unpack()
            if new and self.name_at is None:
                self.name_at = mono()

        sub = client.conn.signal_subscribe("org.freedesktop.DBus", "org.freedesktop.DBus", "NameOwnerChanged",
                                           "/org/freedesktop/DBus", NAME, Gio.DBusSignalFlags.NONE, owner_changed)
        self.spawn_at = mono()
        self.proc = spawn([binary], env=env, stdout=open(self.log_path, "w"), stderr=subprocess.STDOUT)
        self.pid = self.proc.pid
        deadline = time.time() + 30
        ctx = GLib.MainContext.default()
        while self.name_at is None:
            if self.proc.poll() is not None:
                client.conn.signal_unsubscribe(sub)
                raise SystemExit("perf: the host exited with %s (see %s)" % (self.proc.returncode, self.log_path))
            if time.time() > deadline:
                raise SystemExit("perf: the host did not take the bus name in 30 s")
            ctx.iteration(False)
            time.sleep(0.0005)
        client.conn.signal_unsubscribe(sub)
        self.clients = [client]

    def client(self, i=0):
        while len(self.clients) <= i:
            self.clients.append(Client(self.session.address))
        return self.clients[i]

    def counters(self):
        return self.client().counters()

    def settle(self, quiet=1.0, timeout=15.0):
        """Waits until no frame was presented for `quiet` seconds and nothing runs."""
        deadline = time.time() + timeout
        last = None
        since = time.time()
        while time.time() < deadline:
            c = self.counters()
            q = c.get("qml", {})
            busy = q.get("runningAnimations", 0) > 0 or any(w.get("transitioning") for w in q.get("windows", []))
            if c["frames"] != last or busy:
                last = c["frames"]
                since = time.time()
            elif time.time() - since >= quiet:
                return True
            time.sleep(0.2)
            pump()
        return False

    def stop(self):
        for c in self.clients[1:]:
            c.close()
        if self.proc.poll() is None:
            self.proc.send_signal(signal.SIGTERM)
            if not reap(self.proc, 10):
                log("perf: the host did not exit 10 s after SIGTERM; killed")
                kill_group(self.proc, signal.SIGKILL)
                reap(self.proc, 5)
        if self.proc in CHILDREN:
            CHILDREN.remove(self.proc)
        pump()
        return Frames(self.frames_path)


# --- scenarios ---------------------------------------------------------------------------

def run_startup(ctx, res):
    log("startup: 1 cold + %d warm starts" % ctx.starts)
    runs = []
    for i in range(ctx.starts + 1):
        cold = i == 0
        wait_quiet("start-up")
        h = Host(ctx.session, ctx.binary, ctx.workdir, "three-part", cold=cold, tag="startup%d" % i,
                 extra_env=ctx.host_env)
        time.sleep(2.5)
        mem = memory(h.pid)
        fr = h.stop()
        first = fr.first_swap()
        ev = fr.events
        ms = lambda t: round((t - h.spawn_at) / 1e6, 1) if t else None
        runs.append({"cold": cold, "mainMs": ms(ev.get("main")), "engineMs": ms(ev.get("engine")),
                     "qmlMs": ms(ev.get("qml")), "busMs": ms(ev.get("bus")), "nameMs": ms(h.name_at),
                     "firstFrameMs": ms(first), "rssKb2s": mem["rssKb"], "pssKb2s": mem["pssKb"]})
    warm = [r for r in runs if not r["cold"]]
    med = lambda k: pct([r[k] for r in warm if r[k] is not None], 50)
    res["startup"] = {"runs": runs, "cold": runs[0],
                      "warm": {k: med(k) for k in ("mainMs", "engineMs", "qmlMs", "busMs", "nameMs",
                                                   "firstFrameMs", "pssKb2s", "rssKb2s")}}


def run_idle(ctx, res, preset):
    log("idle %s: %d s" % (preset, ctx.idle_seconds))
    wait_quiet("idle")
    h = Host(ctx.session, ctx.binary, ctx.workdir, preset, tag="idle-" + preset, extra_env=ctx.host_env)
    try:
        h.settle(quiet=2.0)
        time.sleep(3.0)
        h.client().reset()
        time.sleep(0.3)
        k0, s0 = sample(ctx.session.kwin_pid) if ctx.session.kwin_pid else None, sample(h.pid)
        time.sleep(ctx.idle_seconds)
        s1 = sample(h.pid)
        k1 = sample(ctx.session.kwin_pid) if ctx.session.kwin_pid else None
        c = h.counters()
        mem = memory(h.pid)
    finally:
        fr = h.stop()
    u = usage(s0, s1)
    q = c.get("qml", {})
    running = [r for w in q.get("windows", []) for r in w.get("running", [])]
    frames = len(fr.between(s0["t"], s1["t"]))
    # frames from the start until the host settled (a start-up transition shows here)
    startup_frames = len(fr.between(0, s0["t"]))
    res.setdefault("idle", {})[preset] = {
        "seconds": u["seconds"], "cpuPct": u["cpuPct"], "cpuMs": u["cpuMs"],
        "wakeupsPerSec": u["wakeupsPerSec"], "voluntaryPerSec": u["voluntaryPerSec"], "wakeups": u["wakeups"],
        "threads": u["threads"],
        "systemPct": u.get("systemPct"), "startupFrames": startup_frames,
        "frames": frames, "framesDebug": c.get("frames"), "runningAnimations": q.get("runningAnimations"),
        "running": running, "deadlineInMs": q.get("deadlineInMs"), "view": q.get("view"),
        "compositorCpuPct": usage(k0, k1)["cpuPct"] if k0 else None, "memory": mem}


# Kinds of transition and the step that starts each one.
def transition_plan(rep):
    a, b, c = "perf.a", "perf.b", "perf.alert.%d" % rep
    act_a = {"title": "Exporting the library", "icon": "document-export", "token": TOKEN}
    act_b = {"title": "Upload", "icon": "folder-cloud", "kind": "progress", "progress": 0.4, "token": TOKEN}
    return [
        ("compact-in", 1.5, lambda cl: cl.show(a, act_a)),
        ("dissolve", 1.2, lambda cl: cl.update(a, {"subtitle": "Album 1 of 20"})),
        ("dissolve", 1.2, lambda cl: cl.update(a, {"subtitle": ""})),
        ("split", 1.6, lambda cl: cl.show(b, act_b)),
        ("merge", 1.6, lambda cl: cl.end(b, {"dismissAfter": 0.0})),
        ("compact-out", 1.5, lambda cl: cl.end(a, {"dismissAfter": 0.0})),
        ("hud-in", 1.5, lambda cl: cl.flash({"mergeKey": "perf.level", "icon": "audio-volume-medium",
                                              "title": "Volume", "progress": 0.5, "duration": 1.5})),
        ("hud-out", 1.6, None),
        ("expand", 2.0, lambda cl: cl.show(c, {"title": "Build finished", "subtitle": "All 214 tests passed",
                                               "icon": "dialog-information", "alert": True, "token": TOKEN})),
        ("collapse", 1.6, None),
        (None, 1.5, lambda cl: cl.end(c, {"dismissAfter": 0.0})),
    ]


def run_transitions(ctx, res, preset):
    log("transitions %s: %d repetitions" % (preset, ctx.reps))
    h = Host(ctx.session, ctx.binary, ctx.workdir, preset, tag="transitions-" + preset, extra_env=ctx.host_env)
    windows = []
    try:
        h.settle(quiet=1.0)
        cl = h.client()
        for rep in range(ctx.reps):
            h.settle(quiet=0.6)
            wait_quiet("transitions")
            t = mono()
            for kind, secs, step in transition_plan(rep):
                k0, s0 = sample(ctx.session.kwin_pid) if ctx.session.kwin_pid else None, sample(h.pid)
                if step:
                    step(cl)
                end = t + int(secs * 1e9)
                while mono() < end:
                    time.sleep(0.01)
                s1 = sample(h.pid)
                k1 = sample(ctx.session.kwin_pid) if ctx.session.kwin_pid else None
                if kind:
                    windows.append((kind, t, end, usage(s0, s1), usage(k0, k1) if k0 else None))
                t = end
            pump()
        h.settle(quiet=1.0)
        c = h.counters()
        mem = memory(h.pid)
    finally:
        fr = h.stop()
    period = ctx.period_ms
    kinds = {}
    for kind, t0, t1, u, ku in windows:
        k = kinds.setdefault(kind, {"frames": [], "intervals": [], "cpu": [], "kwin": [], "latency": [],
                                    "duration": [], "skipped": 0, "n": 0, "system": []})
        if u.get("systemPct") is not None:
            k["system"].append(u["systemPct"])
        fs = fr.between(t0, t1)
        st = frame_stats(fs, period, t0)
        sw = [f[6] for f in fs]
        k["n"] += 1
        k["frames"].extend(fs)
        k["intervals"].extend((b - a) / 1e6 for a, b in zip(sw, sw[1:]))
        k["skipped"] += st["skipped"]
        k["cpu"].append(u["cpuMs"])
        if ku:
            k["kwin"].append(ku["cpuMs"])
        if "latencyMs" in st:
            k["latency"].append(st["latencyMs"])
        k["duration"].append(st["durationMs"])
    out = {}
    for kind, k in kinds.items():
        n = k["n"]
        gui, render, cost = frame_costs(k["frames"])
        out[kind] = {"transitions": n, "framesPerTransition": round(len(k["frames"]) / max(1, n), 1),
                     "cost": dist(cost), "gui": dist(gui), "render": dist(render),
                     "cpuMsPerFrame": round(sum(k["cpu"]) / max(1, len(k["frames"])), 2),
                     "interval": dist(k["intervals"]), "skipped": k["skipped"],
                     "latencyMs": dist(k["latency"]), "durationMs": dist(k["duration"]),
                     "cpuMsPerTransition": round(sum(k["cpu"]) / max(1, n), 2),
                     "systemPct": round(sum(k["system"]) / len(k["system"]), 1) if k["system"] else None,
                     "compositorCpuMsPerTransition": round(sum(k["kwin"]) / len(k["kwin"]), 2)
                     if k["kwin"] else None}
    allc = frame_costs([f for k in kinds.values() for f in k["frames"]])[2]
    wins = c.get("qml", {}).get("windows", [])
    effects = {"layers": [x for w in wins for x in w.get("layers", [])],
               "shaders": [x for w in wins for x in w.get("shaders", [])]}
    res.setdefault("transitions", {})[preset] = {
        "effectsAfter": effects,
        "kinds": out, "all": {"cost": dist(allc), "skipped": sum(k["skipped"] for k in kinds.values())},
        "settledRunning": c.get("qml", {}).get("runningAnimations"), "memoryAfter": mem}


def run_leak(ctx, res):
    n = ctx.leak_cycles
    log("leak: %d show/update/end cycles" % n)
    wait_quiet("leak")
    h = Host(ctx.session, ctx.binary, ctx.workdir, "three-part", tag="leak", extra_env=ctx.host_env)
    points = []
    try:
        h.settle(quiet=1.0)
        points.append({"cycles": 0, **memory(h.pid)})
        conns = [h.client(i) for i in range(8)]
        rate = 18.0                     # calls per second per connection (the bucket refills at 20)
        next_ok = [0.0] * len(conns)

        def call(i, fn):
            ci = i % len(conns)
            wait = next_ok[ci] - time.time()
            if wait > 0:
                time.sleep(wait)
            next_ok[ci] = max(time.time(), next_ok[ci]) + 1.0 / rate
            fn(conns[ci])

        # The heap grows to its working set over the first few hundred cycles; a leak is growth after that.
        warm = max(30, (3 * n) // 10)
        total = warm + n
        t0 = time.time()
        for i in range(total):
            aid = "perf.leak.%d" % (i % 16)
            call(i * 3, lambda c: c.show(aid, {"title": "Item %d" % i, "subtitle": "Cycle %d of %d" % (i, total),
                                              "icon": "document-save", "kind": "progress",
                                              "progress": (i % 100) / 100.0, "token": TOKEN}))
            call(i * 3 + 1, lambda c: c.update(aid, {"progress": ((i + 50) % 100) / 100.0,
                                                    "subtitle": "Step %d" % i, "token": TOKEN}))
            call(i * 3 + 2, lambda c: c.end(aid, {"dismissAfter": 0.0, "token": TOKEN}))
            done = i + 1 - warm
            if done == 0:
                h.settle(quiet=1.0, timeout=20)
                points.append({"cycles": 0, "warm": True, **memory(h.pid)})
            elif done > 0 and done % max(1, n // 4) == 0:
                points.append({"cycles": done, **memory(h.pid)})
            if i % 50 == 0:
                pump()
        secs = time.time() - t0
        h.settle(quiet=2.0, timeout=30)
        time.sleep(5.0)
        points.append({"cycles": n, "rested": True, **memory(h.pid)})
    finally:
        h.stop()
    warm_pt = next(p for p in points if p.get("warm"))
    end_pt = points[-1]
    res["leak"] = {"cycles": n, "seconds": round(secs, 1), "points": points,
                   "pssGrowthKb": end_pt["pssKb"] - warm_pt["pssKb"],
                   "rssGrowthKb": end_pt["rssKb"] - warm_pt["rssKb"],
                   "peakRssKb": max(p["peakRssKb"] for p in points)}


def run_update(ctx, res):
    secs = ctx.update_seconds
    log("update: progress at 30 Hz for %d s" % secs)
    wait_quiet("update")
    h = Host(ctx.session, ctx.binary, ctx.workdir, "three-part", tag="update", extra_env=ctx.host_env)
    try:
        h.settle(quiet=1.0)
        a, b = h.client(0), h.client(1)
        a.show("perf.progress", {"title": "Copying files", "icon": "edit-copy", "kind": "progress",
                                 "progress": 0.0, "token": TOKEN})
        h.settle(quiet=1.0)
        k0, s0 = sample(ctx.session.kwin_pid) if ctx.session.kwin_pid else None, sample(h.pid)
        t0 = mono()
        period = 1.0 / 30
        i = 0
        start = time.time()
        while time.time() - start < secs:
            i += 1
            cl = a if i % 2 else b        # two buckets: 15 calls/s each
            cl.update("perf.progress", {"progress": (i % 300) / 300.0, "token": TOKEN})
            nxt = start + i * period
            d = nxt - time.time()
            if d > 0:
                time.sleep(d)
        t1 = mono()
        s1 = sample(h.pid)
        k1 = sample(ctx.session.kwin_pid) if ctx.session.kwin_pid else None
        mem = memory(h.pid)
        a.end("perf.progress", {"dismissAfter": 0.0})
        pump()
    finally:
        fr = h.stop()
    u = usage(s0, s1)
    fs = fr.between(t0, t1)
    st = frame_stats(fs, ctx.period_ms)
    res["update"] = {"updates": i, "seconds": u["seconds"], "cpuPct": u["cpuPct"],
                     "cpuMsPerUpdate": round(u["cpuMs"] / max(1, i), 3), "wakeupsPerSec": u["wakeupsPerSec"],
                     "framesPerSec": round(len(fs) / u["seconds"], 2), "cost": st["cost"],
                     "compositorCpuPct": usage(k0, k1)["cpuPct"] if k0 else None, "memory": mem,
                     "threads": u["threads"]}


def run_media(ctx, res):
    """A playing player: first while the equaliser runs (it runs for the first 30 s of
    playback), then at rest while the player keeps playing."""
    secs = ctx.media_seconds
    eq = 30.0
    log("media: a playing MPRIS player, 10 s with the equaliser and %d s after it (%d s)" % (secs, eq + 3 + secs))
    wait_quiet("media")
    mock = spawn([sys.executable, "-I", os.path.join(HERE, "mpris_mock.py")],
                 env=dict(ctx.session.env), stdout=subprocess.PIPE, text=True)
    phases = {}
    try:
        if mock.stdout.readline().strip() != "ready":
            raise SystemExit("perf: the MPRIS stand-in did not start")
        h = Host(ctx.session, ctx.binary, ctx.workdir, "three-part", tag="media", extra_env=ctx.host_env)
        try:
            start = time.time()
            time.sleep(1.5)
            c = h.counters()
            sources = c.get("qml", {}).get("sources", [])
            if "media" not in sources:
                res["media"] = {"skipped": "no media source in this build (sources: %s)" % ", ".join(sources)}
                return
            windows = (("equaliser", start + 2.0, start + 12.0), ("playing", start + eq + 3.0, start + eq + 3.0 + secs))
            for name, t_from, t_to in windows:
                while time.time() < t_from:
                    time.sleep(0.05)
                k0, s0 = sample(ctx.session.kwin_pid) if ctx.session.kwin_pid else None, sample(h.pid)
                t0 = mono()
                time.sleep(max(0.5, t_to - time.time()))
                t1 = mono()
                s1 = sample(h.pid)
                k1 = sample(ctx.session.kwin_pid) if ctx.session.kwin_pid else None
                c = h.counters()
                phases[name] = (s0, s1, k0, k1, t0, t1, c, memory(h.pid))
        finally:
            fr = h.stop()
    finally:
        kill_group(mock, signal.SIGTERM)
        reap(mock, 5)
    out = {}
    for name, (s0, s1, k0, k1, t0, t1, c, mem) in phases.items():
        u = usage(s0, s1)
        fs = fr.between(t0, t1)
        q = c.get("qml", {})
        out[name] = {"seconds": u["seconds"], "cpuPct": u["cpuPct"], "wakeupsPerSec": u["wakeupsPerSec"],
                     "framesPerSec": round(len(fs) / u["seconds"], 2), "cost": frame_stats(fs, ctx.period_ms)["cost"],
                     "view": q.get("view"),
                     "running": [r for w in q.get("windows", []) for r in w.get("running", [])],
                     "compositorCpuPct": usage(k0, k1)["cpuPct"] if k0 else None, "memory": mem,
                     "threads": u["threads"]}
    res["media"] = out


# --- criteria and tables --------------------------------------------------------------

def criteria(res):
    out = []

    def add(name, value, limit, ok, note=""):
        out.append({"name": name, "value": value, "limit": limit, "ok": bool(ok), "note": note})

    for preset, r in res.get("idle", {}).items():
        clock = r.get("view") == "idle" and preset != "classic"
        # a shown clock repaints once a minute
        allowed = int(math.ceil(r["seconds"] / 60.0)) + 1 if clock else 0
        add("idle frames (%s)" % preset, r["frames"], allowed, r["frames"] <= allowed,
            "minute clock" if clock else "")
        add("idle CPU %% (%s)" % preset, r["cpuPct"], IDLE_CPU_PCT, r["cpuPct"] <= IDLE_CPU_PCT)
        add("idle wake-ups/s (%s)" % preset, r["wakeupsPerSec"], IDLE_WAKEUPS, r["wakeupsPerSec"] <= IDLE_WAKEUPS)
        # Voluntary context switches of the host
        vlimit = 0.2 if clock else 0.1
        if "voluntaryPerSec" in r:
            add("idle voluntary switches/s (%s)" % preset, r["voluntaryPerSec"], vlimit,
                r["voluntaryPerSec"] <= vlimit)
        add("idle running animations (%s)" % preset, r["runningAnimations"], 0, not r["runningAnimations"])
    for preset, t in res.get("transitions", {}).items():
        for kind, k in t["kinds"].items():
            p95 = k["cost"]["p95"]
            add("frame cost p95 ms (%s, %s)" % (preset, kind), p95, FRAME_BUDGET_MS,
                p95 is not None and p95 < FRAME_BUDGET_MS)
            add("skipped frames (%s, %s)" % (preset, kind), k["skipped"], 0, k["skipped"] == 0)
        eff = t.get("effectsAfter")
        if eff is not None:
            add("effect layers left after transitions (%s)" % preset, len(eff["layers"]), 0, not eff["layers"],
                ", ".join(eff["layers"]))
    m = res.get("media", {}).get("playing")
    if m:
        add("frames/s while playing, equaliser over", m["framesPerSec"], 0.1, m["framesPerSec"] <= 0.1)
        add("wake-ups/s while playing, equaliser over", m["wakeupsPerSec"], IDLE_WAKEUPS,
            m["wakeupsPerSec"] <= IDLE_WAKEUPS)
    if "leak" in res:
        g = res["leak"]["pssGrowthKb"] / 1024.0
        add("PSS growth MB / %d cycles" % res["leak"]["cycles"], round(g, 2), LEAK_MB, g <= LEAK_MB)
    return out


def fmt(v, digits=1):
    if v is None:
        return "–"
    if isinstance(v, float):
        return ("%." + str(digits) + "f") % v
    return str(v)


def mb(kb):
    return None if kb is None else kb / 1024.0


def tables(res):
    lines = []
    m = res.get("meta", {})
    lines.append("## Eyot performance: %s" % m.get("label", ""))
    lines.append("")
    lines.append("Session %s, %s, refresh %.2f Hz, %s" % (m.get("session"), m.get("renderer", "?"),
                                                         1000.0 / m.get("periodMs", 16.667), m.get("date", "")))
    lines.append("")
    if "startup" in res:
        s = res["startup"]
        lines.append("| Start-up (ms from exec) | main() | QML loaded | D-Bus name | first frame | PSS at 2.5 s |")
        lines.append("|---|---|---|---|---|---|")
        c, w = s["cold"], s["warm"]
        lines.append("| cold (no Eyot cache) | %s | %s | %s | %s | %s MB |" % (
            fmt(c["mainMs"]), fmt(c["qmlMs"]), fmt(c["nameMs"]), fmt(c["firstFrameMs"]), fmt(mb(c["pssKb2s"]))))
        lines.append("| warm (median) | %s | %s | %s | %s | %s MB |" % (
            fmt(w["mainMs"]), fmt(w["qmlMs"]), fmt(w["nameMs"]), fmt(w["firstFrameMs"]), fmt(mb(w["pssKb2s"]))))
        lines.append("")
    if "idle" in res:
        lines.append("| Idle | s | CPU % | wake-ups/s | frames | running | RSS MB | PSS MB | USS MB | peak RSS MB | compositor CPU % | start-up frames |")
        lines.append("|---|---|---|---|---|---|---|---|---|---|---|---|")
        for preset, r in res["idle"].items():
            mm = r["memory"]
            lines.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
                preset, fmt(r["seconds"], 0), fmt(r["cpuPct"], 3), fmt(r["wakeupsPerSec"], 2), r["frames"],
                len(r["running"]), fmt(mb(mm["rssKb"])), fmt(mb(mm["pssKb"])), fmt(mb(mm["ussKb"])),
                fmt(mb(mm["peakRssKb"])), fmt(r["compositorCpuPct"], 3), fmt(r.get("startupFrames"))))
        lines.append("")
    if "transitions" in res:
        lines.append("| Transition | frames | frame cost p50 / p95 / max ms | GUI p95 | render p95 | "
                     "interval p95 / max ms | skipped | duration ms | CPU ms | compositor CPU ms | machine load % |")
        lines.append("|---|---|---|---|---|---|---|---|---|---|---|")
        for preset, t in res["transitions"].items():
            for kind, k in t["kinds"].items():
                w, iv = k["cost"], k["interval"]
                lines.append("| %s: %s | %s | %s / %s / %s | %s | %s | %s / %s | %s | %s | %s | %s | %s |" % (
                    preset, kind, fmt(k["framesPerTransition"]), fmt(w["p50"]), fmt(w["p95"]), fmt(w["max"]),
                    fmt(k["gui"]["p95"]), fmt(k["render"]["p95"]), fmt(iv["p95"]), fmt(iv["max"]), k["skipped"],
                    fmt(k["durationMs"]["p50"], 0), fmt(k["cpuMsPerTransition"]),
                    fmt(k["compositorCpuMsPerTransition"]), fmt(k.get("systemPct"), 0)))
        lines.append("")
    if "leak" in res:
        l = res["leak"]
        lines.append("| Leak check | cycles | s | RSS MB (warm → end) | PSS MB (warm → end) | PSS growth MB | peak RSS MB |")
        lines.append("|---|---|---|---|---|---|---|")
        w = next(p for p in l["points"] if p.get("warm"))
        e = l["points"][-1]
        lines.append("| show/update/end | %d | %s | %s → %s | %s → %s | %s | %s |" % (
            l["cycles"], fmt(l["seconds"], 0), fmt(mb(w["rssKb"])), fmt(mb(e["rssKb"])), fmt(mb(w["pssKb"])),
            fmt(mb(e["pssKb"])), fmt(l["pssGrowthKb"] / 1024.0, 2), fmt(mb(l["peakRssKb"]))))
        lines.append("")
    rows = []
    if "update" in res:
        rows.append(("progress updates at 30 Hz", res["update"]))
    if "media" in res:
        if res["media"].get("skipped"):
            rows.append(("MPRIS player", res["media"]))
        else:
            for phase, u in res["media"].items():
                rows.append(("MPRIS player playing, %s" % phase, u))
    for title, u in rows:
        if u.get("skipped"):
            lines.append("%s: skipped (%s)" % (title, u["skipped"]))
            lines.append("")
            continue
        lines.append("| %s | CPU %% | wake-ups/s | frames/s | frame cost p95 ms | compositor CPU %% | PSS MB |" % title)
        lines.append("|---|---|---|---|---|---|---|")
        lines.append("| %s s | %s | %s | %s | %s | %s | %s |" % (
            fmt(u["seconds"], 0), fmt(u["cpuPct"], 2), fmt(u["wakeupsPerSec"], 1), fmt(u["framesPerSec"], 1),
            fmt(u["cost"]["p95"]), fmt(u["compositorCpuPct"], 2), fmt(mb(u["memory"]["pssKb"]))))
        lines.append("")
    crit = res.get("criteria", [])
    bad = [c for c in crit if not c["ok"]]
    lines.append("Criteria: %d of %d met%s" % (len(crit) - len(bad), len(crit), ":" if bad else "."))
    for c in bad:
        lines.append("- FAIL %s: %s (limit %s)" % (c["name"], c["value"], c["limit"]))
    return "\n".join(lines)


def compare(a, b):
    rows = []

    def row(name, x, y, unit="", digits=1, better="lower"):
        if x is None or y is None:
            rows.append("| %s | %s | %s | |" % (name, fmt(x, digits), fmt(y, digits)))
            return
        d = y - x
        rel = (" (%+.0f %%)" % (100.0 * d / x)) if x else ""
        rows.append("| %s | %s%s | %s%s | %+.*f%s%s |" % (name, fmt(x, digits), unit, fmt(y, digits), unit,
                                                          digits, d, unit, rel))

    if "startup" in a and "startup" in b:
        for k, n in (("nameMs", "start-up to D-Bus name, warm"), ("firstFrameMs", "start-up to first frame, warm")):
            row(n, a["startup"]["warm"][k], b["startup"]["warm"][k], " ms", 0)
        row("start-up to first frame, cold", a["startup"]["cold"]["firstFrameMs"],
            b["startup"]["cold"]["firstFrameMs"], " ms", 0)
    for preset in a.get("idle", {}):
        if preset in b.get("idle", {}):
            x, y = a["idle"][preset], b["idle"][preset]
            row("idle %s: PSS" % preset, mb(x["memory"]["pssKb"]), mb(y["memory"]["pssKb"]), " MB")
            row("idle %s: RSS" % preset, mb(x["memory"]["rssKb"]), mb(y["memory"]["rssKb"]), " MB")
            row("idle %s: USS" % preset, mb(x["memory"]["ussKb"]), mb(y["memory"]["ussKb"]), " MB")
            row("idle %s: CPU" % preset, x["cpuPct"], y["cpuPct"], " %", 3)
            row("idle %s: wake-ups/s" % preset, x["wakeupsPerSec"], y["wakeupsPerSec"], "", 2)
            row("idle %s: frames" % preset, x["frames"], y["frames"], "", 0)
    for preset in a.get("transitions", {}):
        if preset not in b.get("transitions", {}):
            continue
        for kind in a["transitions"][preset]["kinds"]:
            x = a["transitions"][preset]["kinds"][kind]
            y = b["transitions"][preset]["kinds"].get(kind)
            if not y:
                continue
            row("%s %s: frame cost p95" % (preset, kind), x["cost"]["p95"], y["cost"]["p95"], " ms", 2)
            row("%s %s: CPU per transition" % (preset, kind), x["cpuMsPerTransition"], y["cpuMsPerTransition"],
                " ms", 1)
            row("%s %s: skipped" % (preset, kind), x["skipped"], y["skipped"], "", 0)
        x, y = a["transitions"][preset].get("memoryAfter"), b["transitions"][preset].get("memoryAfter")
        if x and y:
            row("%s after transitions: PSS" % preset, mb(x["pssKb"]), mb(y["pssKb"]), " MB")
            row("%s after transitions: USS" % preset, mb(x["ussKb"]), mb(y["ussKb"]), " MB")
            row("%s after transitions: peak RSS" % preset, mb(x["peakRssKb"]), mb(y["peakRssKb"]), " MB")
    if "leak" in a and "leak" in b:
        row("leak: PSS growth", a["leak"]["pssGrowthKb"] / 1024.0, b["leak"]["pssGrowthKb"] / 1024.0, " MB", 2)
        row("leak: PSS at end", mb(a["leak"]["points"][-1]["pssKb"]), mb(b["leak"]["points"][-1]["pssKb"]), " MB")
        row("leak: USS at end", mb(a["leak"]["points"][-1]["ussKb"]), mb(b["leak"]["points"][-1]["ussKb"]), " MB")
        row("leak: peak RSS", mb(a["leak"]["peakRssKb"]), mb(b["leak"]["peakRssKb"]), " MB")
    pairs = []
    if "update" in a and "update" in b:
        pairs.append(("update 30 Hz", a["update"], b["update"]))
    if "media" in a and "media" in b and not a["media"].get("skipped") and not b["media"].get("skipped"):
        for phase in a["media"]:
            if phase in b["media"]:
                pairs.append(("media " + phase, a["media"][phase], b["media"][phase]))
    for key, x, y in pairs:
        row("%s: CPU" % key, x["cpuPct"], y["cpuPct"], " %", 2)
        row("%s: wake-ups/s" % key, x["wakeupsPerSec"], y["wakeupsPerSec"], "", 1)
        row("%s: frame cost p95" % key, x["cost"]["p95"], y["cost"]["p95"], " ms", 2)
    head = "| Measure | %s | %s | Change |\n|---|---|---|---|" % (a.get("meta", {}).get("label", "before"),
                                                                b.get("meta", {}).get("label", "after"))
    return head + "\n" + "\n".join(rows)


# --- main --------------------------------------------------------------------------------

class Context:
    pass


def machine():
    cpu = ""
    try:
        m = re.search(r"^model name\s*:\s*(.+)$", read("/proc/cpuinfo"), re.M)
        cpu = m.group(1).strip() if m else ""
    except OSError:
        pass
    mem = 0
    try:
        mem = int(re.search(r"^MemTotal:\s+(\d+)", read("/proc/meminfo"), re.M).group(1))
    except (OSError, AttributeError):
        pass
    return {"cpus": os.cpu_count(), "cpuModel": cpu, "memMb": mem // 1024, "kernel": platform.release(),
            "python": platform.python_version()}


def cmd_run(args):
    binary = os.path.abspath(args.host)
    if not os.access(binary, os.X_OK):
        raise SystemExit("perf: %s is not executable" % binary)
    out = os.path.abspath(args.out or os.path.join(os.getcwd(), "perf-results"))
    os.makedirs(out, exist_ok=True)
    workdir = tempfile.mkdtemp(prefix="eyot-perf-")
    only = set(args.only.split(",")) if args.only else {"startup", "idle", "transitions", "leak", "update", "media"}
    ctx = Context()
    ctx.binary = binary
    ctx.workdir = workdir
    ctx.quick = args.quick
    ctx.starts = 2 if args.quick else 5
    ctx.idle_seconds = 20 if args.quick else args.idle_seconds
    ctx.reps = 2 if args.quick else args.reps
    ctx.leak_cycles = 200 if args.quick else args.leak_cycles
    ctx.update_seconds = 10 if args.quick else 20
    ctx.media_seconds = 10 if args.quick else 20
    ctx.period_ms = 1000.0 / args.refresh
    ctx.host_env = dict(kv.split("=", 1) for kv in (args.host_env or []))
    QUIET["limit"] = args.quiet_limit
    if args.settings:
        EXTRA_SETTINGS.update(json.loads(args.settings))
    presets = args.presets.split(",") if args.presets else PRESETS
    res = {"meta": {"label": args.label, "session": args.session, "desktop": args.desktop,
                    "date": time.strftime("%Y-%m-%d %H:%M"),
                    "periodMs": ctx.period_ms, "machine": machine(), "hostEnv": ctx.host_env,
                    "quick": args.quick, "settings": EXTRA_SETTINGS}}
    ctx.session = Session(args.session, workdir, args.width, args.height, args.desktop)
    try:
        res["meta"].update(ctx.session.renderer())
        if "startup" in only:
            run_startup(ctx, res)
        if "idle" in only:
            for p in presets:
                run_idle(ctx, res, p)
        if "transitions" in only:
            for p in presets:
                run_transitions(ctx, res, p)
        if "leak" in only:
            run_leak(ctx, res)
        if "update" in only:
            run_update(ctx, res)
        if "media" in only:
            run_media(ctx, res)
    finally:
        ctx.session.close()
        if args.keep:
            log("perf: raw records kept in %s" % workdir)
        else:
            shutil.rmtree(workdir, ignore_errors=True)
    res["criteria"] = criteria(res)
    name = os.path.join(out, "perf-%s.json" % re.sub(r"[^A-Za-z0-9._-]", "_", args.label))
    with open(name, "w") as f:
        json.dump(res, f, indent=1)
    text = tables(res)
    with open(name[:-5] + ".md", "w") as f:
        f.write(text + "\n")
    print(text)
    log("perf: results in %s" % name)
    return 1 if any(not c["ok"] for c in res["criteria"]) else 0


def on_signal(signum, _frame):
    raise SystemExit("perf: interrupted by signal %d" % signum)


def main():
    signal.signal(signal.SIGTERM, on_signal)
    signal.signal(signal.SIGHUP, on_signal)
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run")
    r.add_argument("--host", required=True, help="the eyot binary under test")
    r.add_argument("--out", help="directory for the results (default ./perf-results)")
    r.add_argument("--label", default="run")
    r.add_argument("--session", choices=["nested", "current"], default="nested")
    r.add_argument("--desktop", choices=["plasma", "none"], default="plasma",
                   help="nested session: environment of a Plasma session (default) or none")
    r.add_argument("--only", help="comma-separated: startup,idle,transitions,leak,update,media")
    r.add_argument("--presets", help="comma-separated preset ids (default: three-part,classic,glass)")
    r.add_argument("--quick", action="store_true", help="shorter windows and fewer repetitions")
    r.add_argument("--idle-seconds", type=int, default=60)
    r.add_argument("--reps", type=int, default=6)
    r.add_argument("--leak-cycles", type=int, default=1000)
    r.add_argument("--refresh", type=float, default=60.0, help="refresh rate of the output in Hz")
    r.add_argument("--width", type=int, default=1920)
    r.add_argument("--height", type=int, default=1200)
    r.add_argument("--host-env", action="append", help="NAME=VALUE for the host (repeatable)")
    r.add_argument("--keep", action="store_true", help="keep the raw frame records and logs")
    r.add_argument("--settings", help="JSON object merged into every host's settings.json (top-level keys), "
                                      "e.g. '{\"tokenOverrides\": {\"blur.enabled\": false}}'")
    r.add_argument("--quiet-limit", type=float, default=50.0,
                   help="wait before each scenario until the machine uses less than this %% of one CPU "
                        "(0: do not wait)")
    c = sub.add_parser("compare")
    c.add_argument("before")
    c.add_argument("after")
    p = sub.add_parser("report")
    p.add_argument("result")
    args = ap.parse_args()
    if args.cmd == "run":
        return cmd_run(args)
    if args.cmd == "compare":
        print(compare(json.load(open(args.before)), json.load(open(args.after))))
        return 0
    print(tables(json.load(open(args.result))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
