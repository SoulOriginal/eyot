# SPDX-License-Identifier: GPL-3.0-or-later
"""Helpers for the Eyot API tests (tests/api/run.sh sets up the environment).

Every Client is a separate connection to the private test bus, so it has its
own unique name: one client is one D-Bus peer, as a script or a service would
be. Signals are collected per client while the default main context runs
(pump / wait_until).

Environment (set by run.sh):
  DBUS_SESSION_BUS_ADDRESS  the private test bus
  EYOTCTL                   path of the eyotctl binary under test
  EYOT_TEST_HOST_CMD        JSON array: the command that starts the host
  EYOT_TEST_REPO            the repository root
"""

import json
import os
import struct
import subprocess
import time
import unittest
import zlib

from gi.repository import Gio, GLib

NAME = "io.github.eyotisland.Eyot"
PATH = "/io/github/eyotisland/Eyot"
IFACE = "io.github.eyotisland.Eyot1"
DEBUG_IFACE = IFACE + ".Debug"
ERROR = IFACE + ".Error."
PROPS = "org.freedesktop.DBus.Properties"

REPO = os.environ.get("EYOT_TEST_REPO") or os.path.abspath(
    os.path.join(os.path.dirname(__file__), "..", ".."))
XML_PATH = os.path.join(REPO, "dbus", "io.github.eyotisland.Eyot1.xml")

FLAGS = (Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT
         | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION)


# --- typed values -------------------------------------------------------------------

def s(x):
    return GLib.Variant("s", x)


def d(x):
    return GLib.Variant("d", float(x))


def b(x):
    return GLib.Variant("b", bool(x))


def x(n):
    return GLib.Variant("x", int(n))


def i32(n):
    return GLib.Variant("i", int(n))


def u32(n):
    return GLib.Variant("u", int(n))


def asv(mapping):
    return GLib.Variant("a{sv}", mapping)


def aasv(items):
    return GLib.Variant("aa{sv}", items)


def strings(items):
    return GLib.Variant("as", list(items))


def slot(kind, value=None, vtype="s", color=None):
    out = {"type": s(kind)}
    if value is not None:
        out["value"] = GLib.Variant(vtype, value)
    if color is not None:
        out["color"] = s(color)
    return asv(out)


def actions(*specs):
    """actions(("ok", "OK"), ("no", "No", "destructive"))"""
    items = []
    for spec in specs:
        item = {"id": s(spec[0]), "label": s(spec[1])}
        if len(spec) > 2:
            item["style"] = s(spec[2])
        items.append(item)
    return aasv(items)


def token(tag="t"):
    return "tok-%s-%s" % (tag, os.urandom(12).hex())


def now_ms():
    return int(time.time() * 1000)


# --- files ------------------------------------------------------------------------------

def write_png(path, size=4):
    """A valid size×size RGBA PNG."""
    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + b"\x20\x80\xc0\xff" * size for _ in range(size))
    data = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
    with open(path, "wb") as f:
        f.write(data)
    return path


def write_svg(path):
    with open(path, "w", encoding="utf-8") as f:
        f.write('<?xml version="1.0"?>\n<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8">'
                '<circle cx="4" cy="4" r="3"/></svg>\n')
    return path


# --- the main context ---------------------------------------------------------------------

def pump(seconds=0.05):
    ctx = GLib.MainContext.default()
    end = time.monotonic() + seconds
    while True:
        while ctx.pending():
            ctx.iteration(False)
        left = end - time.monotonic()
        if left <= 0:
            break
        time.sleep(min(0.005, left))


def wait_until(predicate, timeout=3.0, interval=0.005):
    """Polls `predicate`; give an `interval` of at least 0.06 s when it calls a rate-limited
    method (List, 20 calls/s per connection), so that polling never runs the bucket dry."""
    ctx = GLib.MainContext.default()
    end = time.monotonic() + timeout
    while True:
        while ctx.pending():
            ctx.iteration(False)
        if predicate():
            return True
        if time.monotonic() >= end:
            return False
        time.sleep(interval)


class DBusFailure(Exception):
    def __init__(self, name, message):
        super().__init__("%s: %s" % (name, message))
        self.name = name
        self.message = message

    @property
    def short(self):
        return self.name[len(ERROR):] if self.name.startswith(ERROR) else self.name


def _failure(error):
    name = Gio.DBusError.get_remote_error(error) or "unknown"
    Gio.DBusError.strip_remote_error(error)
    return DBusFailure(name, error.message)


class Client:
    """One connection to the test bus."""

    def __init__(self, subscribe=True):
        address = os.environ["DBUS_SESSION_BUS_ADDRESS"]
        self.conn = Gio.DBusConnection.new_for_address_sync(address, FLAGS, None, None)
        self.name = self.conn.get_unique_name()
        self.events = []
        self.ids = set()
        self.transients = set()
        self._subs = []
        if subscribe:
            for member in ("ActionInvoked", "ActivityClosed", "StateChanged"):
                self._subs.append(self.conn.signal_subscribe(
                    None, IFACE, member, PATH, None, Gio.DBusSignalFlags.NONE, self._on_signal))
            self._subs.append(self.conn.signal_subscribe(
                None, PROPS, "PropertiesChanged", PATH, None, Gio.DBusSignalFlags.NONE, self._on_signal))

    def _on_signal(self, conn, sender, path, iface, member, params):
        self.events.append((member, params.unpack(), sender))

    # -- calls --
    def call_variant(self, method, params=None, iface=IFACE, timeout=5000, path=PATH):
        try:
            return self.conn.call_sync(NAME, path, iface, method, params, None,
                                       Gio.DBusCallFlags.NO_AUTO_START, timeout, None)
        except GLib.Error as e:
            raise _failure(e) from None

    def call(self, method, params=None, iface=IFACE, timeout=5000, path=PATH):
        reply = self.call_variant(method, params, iface, timeout, path)
        return reply.unpack() if reply is not None else ()

    def call_async(self, method, params, results, iface=IFACE):
        """Queues an asynchronous call; appends (ok, value or DBusFailure) to results."""
        def done(conn, res):
            try:
                results.append((True, conn.call_finish(res)))
            except GLib.Error as e:
                results.append((False, _failure(e)))
        self.conn.call(NAME, PATH, iface, method, params, None, Gio.DBusCallFlags.NO_AUTO_START,
                       5000, None, done)

    def show(self, ident, activity=None):
        out = self.call("Show", GLib.Variant("(sa{sv})", (ident, activity or {})))[0]
        self.ids.add(out)
        return out

    def update(self, ident, changes=None):
        self.call("Update", GLib.Variant("(sa{sv})", (ident, changes or {})))

    def end(self, ident, options=None):
        self.call("End", GLib.Variant("(sa{sv})", (ident, options or {})))

    def flash(self, hud=None):
        out = self.call("Flash", GLib.Variant("(a{sv})", (hud or {},)))[0]
        self.transients.add(out)
        return out

    def list(self):
        """List for checking results: waits out the rate limit (List is counted)."""
        for _attempt in range(40):
            try:
                return self.call("List")[0]
            except DBusFailure as e:
                if e.short != "RateLimited":
                    raise
                time.sleep(0.1)
        return self.call("List")[0]

    def list_variant(self):
        return self.call_variant("List").get_child_value(0)

    def listed(self, ident):
        for entry in self.list():
            if entry.get("id") == ident:
                return entry
        return None

    def state(self):
        return self.call("GetState")[0]

    def caps(self):
        return self.call("GetCapabilities")[0]

    def prop(self, name):
        return self.call("Get", GLib.Variant("(ss)", (IFACE, name)), iface=PROPS)[0]

    def user_event(self, **event):
        """A simulated user action through the Debug interface (only with EYOT_DEBUG=1)."""
        self.call("SimulateUserEvent", GLib.Variant("(a{sv})", ({k: s(v) for k, v in event.items()},)),
                  iface=DEBUG_IFACE, path=debug_path())

    # -- signals --
    def signals(self, member, ident=None):
        out = []
        for m, args, _sender in self.events:
            if m == member and (ident is None or args[0] == ident):
                out.append(args)
        return out

    def closed(self, ident):
        return [args[1] for args in self.signals("ActivityClosed", ident)]

    def actions(self, ident):
        return [args[1] for args in self.signals("ActionInvoked", ident)]

    def close(self):
        for sub in self._subs:
            self.conn.signal_unsubscribe(sub)
        self._subs = []
        try:
            self.conn.close_sync(None)
        except GLib.Error:
            pass


# --- the base test case -----------------------------------------------------------------------

_debug_path = []


def debug_path():
    """Object path of the Debug interface with SimulateUserEvent, or None.

    The Debug interface is not part of the API; the host exports it
    at <path>/Debug when EYOT_DEBUG=1. The tests of user actions need its
    SimulateUserEvent(a{sv}) method and are skipped without it.
    """
    if not _debug_path:
        found = None
        c = Client(subscribe=False)
        try:
            for path in (PATH + "/Debug", PATH):
                try:
                    xml = c.call("Introspect", None, iface="org.freedesktop.DBus.Introspectable", path=path)[0]
                except DBusFailure:
                    continue
                iface = Gio.DBusNodeInfo.new_for_xml(xml).lookup_interface(DEBUG_IFACE)
                if iface is not None and iface.lookup_method("SimulateUserEvent") is not None:
                    found = path
                    break
        finally:
            c.close()
        _debug_path.append(found)
    return _debug_path[0]


def has_debug_interface():
    return debug_path() is not None


class IslandTestCase(unittest.TestCase):
    """Tracks the clients of a test and leaves the island as it found it."""

    def setUp(self):
        self._clients = []
        self.observer = self.client()
        self.base = self.observer.state()

    def client(self, subscribe=True):
        c = Client(subscribe)
        self._clients.append(c)
        return c

    def tearDown(self):
        for c in self._clients:
            for ident in list(c.ids) + list(c.transients):
                for _attempt in range(40):
                    try:
                        c.end(ident, {"dismissAfter": d(0)})
                        break
                    except DBusFailure as e:
                        if e.short == "RateLimited":
                            time.sleep(0.1)
                            continue
                        break
        pump(0.05)
        for c in self._clients:
            c.close()
        settle = Client(subscribe=False)
        try:
            wait_until(lambda: settle.state()["count"] <= self.base["count"], 3.0)
        finally:
            settle.close()

    # -- assertions --
    def assertFails(self, short, fn, *args, **kwargs):
        try:
            fn(*args, **kwargs)
        except DBusFailure as e:
            self.assertEqual(e.short, short, "expected %s, got %s (%s)" % (short, e.short, e.message))
            return e
        self.fail("expected %s, the call succeeded" % short)

    def waitClosed(self, client, ident, timeout=3.0):
        self.assertTrue(wait_until(lambda: client.closed(ident), timeout),
                        "no ActivityClosed for %s within %.1f s" % (ident, timeout))
        return client.closed(ident)[0]

    def free_slots(self):
        return 32 - self.observer.state()["count"]


def host_command():
    raw = os.environ.get("EYOT_TEST_HOST_CMD")
    return json.loads(raw) if raw else None


def run_ctl(*args, input=None, env=None, timeout=15):
    full_env = dict(os.environ)
    if env:
        full_env.update(env)
    return subprocess.run([os.environ["EYOTCTL"], *args], input=input, env=full_env,
                          capture_output=True, text=True, timeout=timeout)
