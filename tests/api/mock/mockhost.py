#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Contract mock of the Eyot host, for tests only.

It serves io.github.eyotisland.Eyot1 from dbus/io.github.eyotisland.Eyot1.xml
on the session bus given by DBUS_SESSION_BUS_ADDRESS (in the tests, a private
bus) and implements the observable rules of docs/api.md: validation, limits,
ownership and tokens, targeted signals, lifetimes, transients, rate limiting
and the broadcast state. There is no window and no presenter: the view is
derived from the queue alone (no cards, never paused or hidden).

Its purpose is to check the API test suite and eyotctl without the real host.
The real host is the authority: tests/api/run.sh runs the same suite against
it.

With EYOT_DEBUG=1 it also exports io.github.eyotisland.Eyot1.Debug at
/io/github/eyotisland/Eyot/Debug (like the host) with SimulateUserEvent(a{sv}),
the proposed hook for testing user actions:
  {type: "action", id, action}  a button press (ActionInvoked)
  {type: "click", id}           a body click (defaultAction, or a transient
                                is dismissed)
  {type: "dismiss", id}         the context menu's "Dismiss"

Requires Python 3 and PyGObject (Gio).
"""

import hmac
import math
import os
import re
import signal
import stat
import sys
import time
import unicodedata

from gi.repository import Gio, GLib

NAME = "io.github.eyotisland.Eyot"
PATH = "/io/github/eyotisland/Eyot"
IFACE = "io.github.eyotisland.Eyot1"
DEBUG_IFACE = IFACE + ".Debug"
ERROR = IFACE + ".Error."

HERE = os.path.dirname(os.path.abspath(__file__))
XML_PATH = os.path.join(HERE, "..", "..", "..", "dbus", "io.github.eyotisland.Eyot1.xml")
DEBUG_XML = """<node>
  <interface name="io.github.eyotisland.Eyot1.Debug">
    <method name="SimulateUserEvent">
      <arg name="event" type="a{sv}" direction="in"/>
    </method>
  </interface>
</node>"""

MAX_PAYLOAD = 16384
MAX_DEPTH = 6
MAX_ENTRIES = 256
MAX_TOTAL = 32
MAX_PER_OWNER = 8
MAX_WAITING = 16
RATE = 20.0
BURST = 40.0
TTL_MAX = 28800.0
DISMISS_MAX = 3600.0
WAIT_LIMIT = 10.0

KINDS = ["generic", "media", "timer", "progress", "call", "recording", "privacy",
         "navigation", "notification", "status", "hud"]
KIND_RANK = {"call": 8, "recording": 7, "privacy": 7, "timer": 6, "navigation": 5,
             "progress": 4, "media": 3, "notification": 2, "status": 1, "generic": 0, "hud": 0}
PRIORITY = {"critical": 3, "high": 2, "normal": 1, "low": 0}
CONTENT_TYPES = ["text", "icon", "image", "progress", "ring", "countdown", "glyph", "none"]
GLYPHS = ["check", "cross", "dot", "play", "pause", "moon", "mic", "camera", "screen",
          "bell", "bolt", "warning", "timer", "battery"]
LAYOUTS = ["standard", "media", "list", "custom"]
STYLES = ["default", "destructive", "toggle"]
STATUSES = ["success", "error", "cancelled", ""]

ID_RE = re.compile(r"^[A-Za-z0-9._:-]{1,64}$")
ACTION_ID_RE = re.compile(r"^[A-Za-z0-9._:-]{1,32}$")
ICON_RE = re.compile(r"^[A-Za-z0-9._-]{1,128}$")
COLOR_RE = re.compile(r"^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$")
NUMERIC = set("ynqiuxtd")

# Keys a transient ignores.
TRANSIENT_IGNORED = {"actions", "defaultAction", "expanded", "timeout", "staleAfter",
                     "dismissAfterEnd", "ttl", "bound", "sticky", "alert", "token"}

TEXT_LIMITS = {"title": 120, "subtitle": 240, "body": 1000}


class ApiError(Exception):
    def __init__(self, name, message):
        super().__init__(message)
        self.name = name
        self.message = message


def invalid(message):
    return ApiError("InvalidArgument", message)


def now_ms():
    return int(time.time() * 1000)


# --- payload checks -------------------------------------------------------------

def measure(value, depth, acc):
    t = value.get_type_string()
    if t in ("s", "o", "g"):
        acc["bytes"] += len(value.get_string().encode("utf-8"))
        return
    if t == "v":
        measure(value.get_variant(), depth, acc)
        return
    if t[0] in "a({":
        if t[0] != "{":  # a dictionary entry is part of its array
            depth += 1
            acc["depth"] = max(acc["depth"], depth)
        n = value.n_children()
        if t[0] == "a":
            acc["entries"] += n
        for i in range(n):
            measure(value.get_child_value(i), depth, acc)
        return
    acc["bytes"] += 8


def check_payload(params):
    acc = {"bytes": 0, "depth": 0, "entries": 0}
    for i in range(params.n_children()):
        measure(params.get_child_value(i), 0, acc)
    if acc["bytes"] > MAX_PAYLOAD:
        raise ApiError("PayloadTooLarge", "the arguments exceed 16 KiB")
    if acc["depth"] > MAX_DEPTH:
        raise ApiError("PayloadTooLarge", "the arguments are nested too deeply")
    if acc["entries"] > MAX_ENTRIES:
        raise ApiError("PayloadTooLarge", "the arguments have too many entries")


# --- value conversion -------------------------------------------------------------

def dict_of(variant):
    """a{sv} → {key: GLib.Variant}."""
    out = {}
    for i in range(variant.n_children()):
        entry = variant.get_child_value(i)
        out[entry.get_child_value(0).get_string()] = entry.get_child_value(1).get_variant()
    return out


def as_number(key, v):
    if v.get_type_string() not in NUMERIC:
        raise invalid("%s must be a number" % key)
    x = v.unpack()
    if isinstance(x, float) and not math.isfinite(x):
        raise invalid("%s must be finite" % key)
    return x


def as_double(key, v):
    return float(as_number(key, v))


def as_int(key, v):
    return int(as_number(key, v))


def as_bool(key, v):
    if v.get_type_string() != "b":
        raise invalid("%s must be a boolean" % key)
    return v.get_boolean()


def as_string(key, v):
    if v.get_type_string() != "s":
        raise invalid("%s must be a string" % key)
    return v.get_string()


def sanitise(text, keep_newlines=False):
    out = []
    for ch in text.replace("\r\n", "\n").replace("\r", "\n"):
        o = ord(ch)
        if ch == "\n":
            out.append("\n" if keep_newlines else " ")
        elif ch == "\t":
            out.append(" ")
        elif o < 0x20 or 0x7F <= o <= 0x9F:
            continue
        elif 0x202A <= o <= 0x202E or 0x2066 <= o <= 0x2069:
            continue
        else:
            out.append(ch)
    return unicodedata.normalize("NFC", "".join(out))


def truncate(text, limit):
    if len(text) <= limit:
        return text
    cut = limit - 1
    while cut > 0 and unicodedata.combining(text[cut]):
        cut -= 1
    return text[:cut] + "…"


def text_value(key, v, limit, keep_newlines=False):
    return truncate(sanitise(as_string(key, v), keep_newlines), limit)


def check_image(key, path):
    if not path.startswith("/"):
        raise invalid("%s must be an absolute path" % key)
    real = os.path.realpath(path)
    for forbidden in ("/proc", "/sys", "/dev"):
        if real == forbidden or real.startswith(forbidden + "/"):
            raise invalid("%s may not point into %s" % (key, forbidden))
    try:
        st = os.stat(real)
    except OSError:
        raise invalid("%s: the file does not exist" % key)
    if not stat.S_ISREG(st.st_mode):
        raise invalid("%s is not a regular file" % key)
    if st.st_size > 4 * 1024 * 1024:
        raise invalid("%s is larger than 4 MiB" % key)
    try:
        with open(real, "rb") as f:
            head = f.read(4096)
    except OSError:
        raise invalid("%s cannot be read" % key)
    if head.startswith(b"\x89PNG\r\n\x1a\n") or head.startswith(b"\xff\xd8\xff"):
        return path
    if b"<svg" in head:
        return path
    raise invalid("%s is not a PNG, JPEG or SVG file" % key)


def icon_value(key, v):
    s = as_string(key, v)
    if s == "":
        return s
    if s.startswith("/"):
        return check_image(key, s)
    if not ICON_RE.match(s):
        raise invalid("%s is not a valid icon name" % key)
    return s


def color_value(key, v):
    s = as_string(key, v)
    if s not in ("auto", "") and not COLOR_RE.match(s):
        raise invalid("%s is not a colour" % key)
    return s or "auto"


def slot_value(key, v):
    if v.get_type_string() != "a{sv}":
        raise invalid("%s must be a slot dictionary" % key)
    raw = dict_of(v)
    if not raw:
        return {}
    slot = {}
    stype = as_string(key + ".type", raw["type"]) if "type" in raw else "none"
    if stype not in CONTENT_TYPES:
        raise invalid("%s.type %r is not a content type" % (key, stype))
    slot["type"] = stype
    if "value" in raw and stype != "none":
        val = raw["value"]
        if stype == "text":
            slot["value"] = text_value(key + ".value", val, 40)
        elif stype == "icon":
            slot["value"] = icon_value(key + ".value", val)
        elif stype == "image":
            slot["value"] = check_image(key + ".value", as_string(key + ".value", val))
        elif stype in ("progress", "ring"):
            slot["value"] = min(1.0, max(0.0, as_double(key + ".value", val)))
        elif stype == "countdown":
            slot["value"] = as_int(key + ".value", val)
        elif stype == "glyph":
            g = as_string(key + ".value", val)
            if g not in GLYPHS:
                raise invalid("%s.value %r is not a glyph" % (key, g))
            slot["value"] = g
    if "color" in raw:
        slot["color"] = color_value(key + ".color", raw["color"])
    return slot


def region_value(key, v, max_slots):
    t = v.get_type_string()
    if t == "a{sv}":
        return slot_value(key, v)
    if t == "aa{sv}":
        if v.n_children() > max_slots:
            raise invalid("%s has more than %d slots" % (key, max_slots))
        return [slot_value("%s[%d]" % (key, i), v.get_child_value(i)) for i in range(v.n_children())]
    raise invalid("%s must be a slot or a list of slots" % key)


def expanded_value(key, v):
    if v.get_type_string() != "a{sv}":
        raise invalid("%s must be a dictionary" % key)
    raw = dict_of(v)
    out = {}
    layout = "standard"
    if "layout" in raw:
        layout = as_string(key + ".layout", raw["layout"]) or "standard"
        if layout not in LAYOUTS:
            layout = "standard"
        out["layout"] = layout
    for region in ("leading", "trailing", "center", "bottom"):
        if region in raw:
            limit = 6 if (layout == "list" and region == "center") else 4
            out[region] = region_value(key + "." + region, raw[region], limit)
    return out


def actions_value(key, v):
    if v.get_type_string() != "aa{sv}":
        raise invalid("%s must be an array of dictionaries" % key)
    if v.n_children() > 3:
        raise invalid("more than 3 actions")
    seen = set()
    out = []
    for i in range(v.n_children()):
        raw = dict_of(v.get_child_value(i))
        if "id" not in raw:
            raise invalid("action %d has no id" % i)
        aid = as_string("actions.id", raw["id"])
        if not ACTION_ID_RE.match(aid):
            raise invalid("action id %r is not valid" % aid)
        if aid in seen:
            raise invalid("duplicate action id %r" % aid)
        seen.add(aid)
        action = {"id": aid}
        if "label" in raw:
            action["label"] = text_value("actions.label", raw["label"], 32)
        if "icon" in raw:
            action["icon"] = icon_value("actions.icon", raw["icon"])
        if "style" in raw:
            style = as_string("actions.style", raw["style"])
            if style not in STYLES:
                raise invalid("action style %r is not valid" % style)
            action["style"] = style
        if "toggled" in raw:
            action["toggled"] = as_bool("actions.toggled", raw["toggled"])
        out.append(action)
    return out


def duration_value(key, v, low, high):
    x = as_double(key, v)
    if x < 0:
        raise invalid("%s may not be negative" % key)
    return min(high, max(low, x))


DEFAULTS = {
    "kind": "generic", "priority": "normal", "relevance": 0.0, "title": "", "subtitle": "",
    "body": "", "icon": "", "image": "", "progress": -1.0, "indeterminate": False,
    "accent": "auto", "countdown": 0, "countup": 0, "leading": {}, "trailing": {},
    "minimal": {}, "expanded": {}, "actions": [], "defaultAction": "", "timeout": 0.0,
    "staleAfter": 0.0, "dismissAfterEnd": 0.0, "ttl": TTL_MAX, "bound": False, "mergeKey": "",
    "sticky": False, "private": False,
}


def convert_key(key, v, transient):
    """Returns (stored value) or raises; None means: ignore the key."""
    if key == "kind":
        k = as_string(key, v) or "generic"
        if k not in KINDS:
            k = "generic"
        if k == "hud" and not transient:
            raise invalid("kind hud is only accepted by Flash")
        return k
    if key == "priority":
        p = as_string(key, v) or "normal"
        if p not in PRIORITY:
            raise invalid("priority %r is not valid" % p)
        return p
    if key == "relevance":
        return min(1e6, max(-1e6, as_double(key, v)))
    if key in TEXT_LIMITS:
        return text_value(key, v, TEXT_LIMITS[key], keep_newlines=(key == "body"))
    if key == "icon":
        return icon_value(key, v)
    if key == "image":
        s = as_string(key, v)
        return check_image(key, s) if s else ""
    if key == "progress":
        p = as_double(key, v)
        return -1.0 if p < 0 else min(1.0, p)
    if key == "indeterminate":
        return as_bool(key, v)
    if key == "accent":
        return color_value(key, v)
    if key in ("countdown", "countup"):
        return as_int(key, v)
    if key in ("leading", "trailing", "minimal"):
        return slot_value(key, v)
    if key == "expanded":
        return expanded_value(key, v)
    if key == "actions":
        return actions_value(key, v)
    if key in ("defaultAction", "mergeKey"):
        s = as_string(key, v)
        pattern = ACTION_ID_RE if key == "defaultAction" else ID_RE
        if s and not pattern.match(s):
            raise invalid("%s %r is not valid" % (key, s))
        return s
    if key == "timeout" or key == "staleAfter":
        return duration_value(key, v, 0.0, TTL_MAX)
    if key == "dismissAfterEnd":
        return duration_value(key, v, 0.0, DISMISS_MAX)
    if key == "ttl":
        return duration_value(key, v, 1.0, TTL_MAX)
    if key in ("bound", "sticky", "private", "alert"):
        return as_bool(key, v)
    if key == "token":
        s = as_string(key, v)
        if s and not (16 <= len(s) <= 128 and all(0x20 <= ord(c) <= 0x7E for c in s)):
            raise invalid("the token must have 16 to 128 printable ASCII characters")
        return s
    return None  # unknown or read-only key: ignored


def convert_changes(raw, transient):
    changes = {}
    for key, v in raw.items():
        if transient and key in TRANSIENT_IGNORED:
            continue
        if key in ("created", "updated", "state", "duration"):
            continue
        value = convert_key(key, v, transient)
        if value is None:
            continue
        changes[key] = value
    return changes


SCHEMA_TYPES = {
    "kind": "s", "priority": "s", "relevance": "d", "title": "s", "subtitle": "s", "body": "s",
    "icon": "s", "image": "s", "progress": "d", "indeterminate": "b", "accent": "s",
    "countdown": "x", "countup": "x", "defaultAction": "s", "timeout": "d", "staleAfter": "d",
    "dismissAfterEnd": "d", "ttl": "d", "bound": "b", "mergeKey": "s", "sticky": "b",
    "private": "b",
}


def slot_variant(slot):
    out = {}
    for k, val in slot.items():
        if k == "value":
            t = slot["type"]
            vt = {"progress": "d", "ring": "d", "countdown": "x"}.get(t, "s")
            out[k] = GLib.Variant(vt, val)
        else:
            out[k] = GLib.Variant("s", val)
    return GLib.Variant("a{sv}", out)


def to_variant(key, val):
    if key in SCHEMA_TYPES:
        return GLib.Variant(SCHEMA_TYPES[key], val)
    if key in ("leading", "trailing", "minimal"):
        return slot_variant(val)
    if key == "expanded":
        out = {}
        for k, region in val.items():
            if k == "layout":
                out[k] = GLib.Variant("s", region)
            elif isinstance(region, list):
                out[k] = GLib.Variant("aa{sv}", [dict_of(slot_variant(s)) for s in region])
            else:
                out[k] = slot_variant(region)
        return GLib.Variant("a{sv}", out)
    if key == "actions":
        items = []
        for a in val:
            d = {}
            for k, x in a.items():
                d[k] = GLib.Variant("b" if k == "toggled" else "s", x)
            items.append(d)
        return GLib.Variant("aa{sv}", items)
    raise KeyError(key)


# --- the store ------------------------------------------------------------------------

class Entry:
    def __init__(self, ident, owner, transient):
        self.id = ident
        self.owner = owner
        self.transient = transient
        self.token = ""
        self.listeners = {owner}
        self.data = dict(DEFAULTS)
        if transient:
            self.data["kind"] = "hud"
        self.state = "active"
        self.created = now_ms()
        self.updated = self.created
        self.timers = {}
        self.duration = 2.5
        self.remaining = None
        self.shown_at = None
        self.queued_at = None

    def rank(self):
        """Higher is better."""
        age = -self.created if not self.transient else self.created
        return (PRIORITY[self.data["priority"]], self.data["relevance"],
                KIND_RANK.get(self.data["kind"], 0), age)

    def rank3(self):
        return self.rank()[:3]


class Host:
    def __init__(self, conn):
        self.conn = conn
        self.ongoing = {}
        self.shown = None
        self.waiting = []
        self.counter = 0
        self.buckets = {}
        self.last_state = None
        self.state_pending = False
        self.debug = os.environ.get("EYOT_DEBUG") == "1"
        conn.signal_subscribe("org.freedesktop.DBus", "org.freedesktop.DBus", "NameOwnerChanged",
                              "/org/freedesktop/DBus", None, Gio.DBusSignalFlags.NONE,
                              self.on_name_owner_changed)

    # -- helpers --
    def new_id(self):
        while True:
            self.counter += 1
            ident = "a-%d" % self.counter
            if ident not in self.ongoing and not self.find_transient(ident):
                return ident

    def find_transient(self, ident):
        if self.shown and self.shown.id == ident:
            return self.shown
        for t in self.waiting:
            if t.id == ident:
                return t
        return None

    def rate(self, sender):
        t = time.monotonic()
        level, last = self.buckets.get(sender, (BURST, t))
        level = min(BURST, level + (t - last) * RATE)
        if level < 1.0:
            self.buckets[sender] = (level, t)
            raise ApiError("RateLimited", "too many calls")
        self.buckets[sender] = (level - 1.0, t)

    def authorise(self, entry, sender, token):
        if sender == entry.owner:
            return
        if entry.token and token and hmac.compare_digest(entry.token, token):
            entry.listeners.add(sender)
            return
        raise ApiError("NotOwner", "the activity belongs to another owner")

    def emit_to(self, entry, signal_name, params):
        for dest in list(entry.listeners):
            try:
                self.conn.emit_signal(dest, PATH, IFACE, signal_name, params)
            except GLib.Error:
                pass

    def cancel_timers(self, entry, *names):
        for name in names or list(entry.timers):
            handle = entry.timers.pop(name, None)
            if handle:
                GLib.source_remove(handle)

    def set_timer(self, entry, name, seconds, callback):
        self.cancel_timers(entry, name)

        def fire():
            entry.timers.pop(name, None)
            callback()
            return GLib.SOURCE_REMOVE
        entry.timers[name] = GLib.timeout_add(max(0, int(seconds * 1000)), fire)

    # -- ongoing lifecycle --
    def close(self, entry, reason):
        self.cancel_timers(entry)
        if entry.transient:
            if self.shown is entry:
                self.shown = None
            elif entry in self.waiting:
                self.waiting.remove(entry)
        else:
            if self.ongoing.get(entry.id) is not entry:
                return
            del self.ongoing[entry.id]
        self.emit_to(entry, "ActivityClosed", GLib.Variant("(ss)", (entry.id, reason)))
        self.advance_transients()
        self.state_changed()

    def schedule_lease(self, entry):
        self.cancel_timers(entry, "timeout", "stale")
        if entry.state == "ended":
            return
        if entry.data["timeout"] > 0 and not entry.data["sticky"]:
            self.set_timer(entry, "timeout", entry.data["timeout"], lambda: self.close(entry, "expired"))
        if entry.data["staleAfter"] > 0:
            def stale():
                if entry.state == "active":
                    entry.state = "stale"
                    self.state_changed()
            self.set_timer(entry, "stale", entry.data["staleAfter"], stale)

    def schedule_ttl(self, entry):
        left = entry.data["ttl"] - (now_ms() - entry.created) / 1000.0
        self.set_timer(entry, "ttl", max(0.0, left), lambda: self.close(entry, "expired"))

    def candidates(self):
        return sorted(self.ongoing.values(), key=lambda e: e.rank(), reverse=True)

    def evict_for(self, newcomer_rank3):
        pool = [e for e in self.ongoing.values() if not e.data["sticky"]]
        if not pool:
            raise ApiError("LimitReached", "the island is full of sticky activities")
        pool.sort(key=lambda e: (e.rank3(), 0 if e.state != "active" else 1, e.created))
        victim = pool[0]
        if newcomer_rank3 < victim.rank3():
            raise ApiError("LimitReached", "the island is full of higher-ranked activities")
        self.close(victim, "evicted")

    def show(self, sender, ident, raw):
        changes = convert_changes(raw, transient=False)
        token = changes.pop("token", "")
        alert = changes.pop("alert", False)
        del alert
        existing = None
        if ident:
            if not ID_RE.match(ident):
                raise invalid("the id %r is not valid" % ident)
            if ident.startswith("eyot."):
                raise invalid("ids starting with eyot. are reserved")
            existing = self.ongoing.get(ident)
            if existing is None and self.find_transient(ident):
                raise ApiError("NotOwner", "the id belongs to a transient")
        merge = changes.get("mergeKey", "")
        if merge:
            for e in self.ongoing.values():
                if e.owner == sender and e.data["mergeKey"] == merge and e.state != "ended":
                    existing = e
                    ident = e.id
                    break
        data = dict(DEFAULTS)
        data.update(changes)
        if data["countdown"] and data["countup"]:
            raise invalid("countdown and countup are mutually exclusive")
        data["timeout"] = min(data["timeout"], data["ttl"])
        if existing is not None:
            self.authorise(existing, sender, token)
            if existing.state != "ended":
                existing.data = data
                existing.updated = now_ms()
                existing.state = "active"
                self.schedule_lease(existing)
                self.schedule_ttl(existing)
                self.state_changed()
                return existing.id
            self.close(existing, "replaced")
        owned = sum(1 for e in self.ongoing.values() if e.owner == sender)
        if owned >= MAX_PER_OWNER:
            raise ApiError("LimitReached", "at most 8 activities per owner")
        entry = Entry(ident or self.new_id(), sender, transient=False)
        entry.data = data
        entry.token = token
        if len(self.ongoing) >= MAX_TOTAL:
            self.evict_for(entry.rank3())
        self.ongoing[entry.id] = entry
        self.schedule_lease(entry)
        self.schedule_ttl(entry)
        if data["priority"] == "critical":
            self.preempt_transient()
        self.state_changed()
        return entry.id

    def update(self, sender, ident, raw):
        transient = self.find_transient(ident)
        if transient is not None:
            if transient.owner != sender:
                raise ApiError("NotOwner", "the transient belongs to another connection")
            changes = convert_changes(raw, transient=True)
            data = dict(transient.data)
            data.update(changes)
            if data["countdown"] and data["countup"]:
                raise invalid("countdown and countup are mutually exclusive")
            transient.data = data
            transient.updated = now_ms()
            if self.shown is transient:
                self.start_shown(transient, transient.duration)
            self.state_changed()
            return
        entry = self.ongoing.get(ident)
        if entry is None or entry.state == "ended":
            raise ApiError("UnknownActivity", "no activity %r" % ident)
        changes = convert_changes(raw, transient=False)
        token = changes.pop("token", "")
        changes.pop("alert", None)
        self.authorise(entry, sender, token)
        if not changes and set(raw) <= {"token", "created", "updated", "state"}:
            return  # the claim
        data = dict(entry.data)
        data.update(changes)
        if data["countdown"] and data["countup"]:
            raise invalid("countdown and countup are mutually exclusive")
        data["timeout"] = min(data["timeout"], data["ttl"])
        entry.data = data
        entry.updated = now_ms()
        entry.state = "active"
        self.schedule_lease(entry)
        self.schedule_ttl(entry)
        self.state_changed()

    def end(self, sender, ident, raw):
        status = ""
        dismiss = None
        final = {}
        token = ""
        if "status" in raw:
            status = as_string("status", raw["status"])
            if status not in STATUSES:
                raise invalid("status %r is not valid" % status)
        if "dismissAfter" in raw:
            dismiss = duration_value("dismissAfter", raw["dismissAfter"], 0.0, DISMISS_MAX)
        if "token" in raw:
            token = as_string("token", raw["token"])
        transient = self.find_transient(ident)
        if "final" in raw:
            if raw["final"].get_type_string() != "a{sv}":
                raise invalid("final must be a dictionary")
            final = convert_changes(dict_of(raw["final"]), transient=transient is not None)
            final.pop("token", None)
            final.pop("alert", None)
        if transient is not None:
            if transient.owner != sender:
                raise ApiError("NotOwner", "the transient belongs to another connection")
            self.close(transient, "ended")
            return
        entry = self.ongoing.get(ident)
        if entry is None:
            raise ApiError("UnknownActivity", "no activity %r" % ident)
        self.authorise(entry, sender, token)
        if entry.state == "ended":
            return
        data = dict(entry.data)
        data.update(final)
        if data["countdown"] and data["countup"]:
            raise invalid("countdown and countup are mutually exclusive")
        entry.data = data
        entry.end_status = status
        window = entry.data["dismissAfterEnd"] if dismiss is None else dismiss
        if window <= 0:
            self.close(entry, "ended")
            return
        entry.state = "ended"
        self.cancel_timers(entry, "timeout", "stale")
        self.set_timer(entry, "dismiss", window, lambda: self.close(entry, "ended"))
        self.state_changed()

    # -- transients --
    def critical_primary(self):
        c = self.candidates()
        return bool(c) and c[0].data["priority"] == "critical"

    def start_shown(self, entry, seconds):
        self.shown = entry
        entry.shown_at = time.monotonic()
        entry.remaining = seconds
        self.cancel_timers(entry, "wait")
        self.set_timer(entry, "expire", seconds, lambda: self.close(entry, "expired"))

    def preempt_transient(self):
        t = self.shown
        if t is None or t.data["kind"] == "hud":
            return
        left = t.remaining - (time.monotonic() - t.shown_at)
        self.cancel_timers(t, "expire")
        self.shown = None
        if left < 0.5:
            self.emit_to(t, "ActivityClosed", GLib.Variant("(ss)", (t.id, "expired")))
            return
        t.duration = left
        self.queue_waiting(t, requeue=True)

    def queue_waiting(self, entry, requeue=False):
        entry.queued_at = time.monotonic()
        self.waiting.append(entry)
        self.set_timer(entry, "wait", WAIT_LIMIT, lambda: self.close(entry, "expired"))

    def advance_transients(self):
        if self.shown is not None or not self.waiting:
            return
        ready = [t for t in self.waiting if t.data["kind"] == "hud" or not self.critical_primary()]
        if not ready:
            return
        best = max(ready, key=lambda t: t.rank())
        self.waiting.remove(best)
        self.start_shown(best, best.duration)

    def flash(self, sender, raw):
        changes = convert_changes(raw, transient=True)
        duration = 2.5
        if "duration" in raw:
            duration = duration_value("duration", raw["duration"], 0.5, 10.0)
        data = dict(DEFAULTS)
        data["kind"] = "hud"
        data.update(changes)
        if data["countdown"] and data["countup"]:
            raise invalid("countdown and countup are mutually exclusive")
        merge = data["mergeKey"]
        if merge:
            for t in ([self.shown] if self.shown else []) + self.waiting:
                if t.owner == sender and t.data["mergeKey"] == merge:
                    t.data = data
                    t.duration = duration
                    t.updated = now_ms()
                    if self.shown is t:
                        self.start_shown(t, duration)
                    self.state_changed()
                    return t.id
        entry = Entry(self.new_id(), sender, transient=True)
        entry.data = data
        entry.duration = duration
        can_show = data["kind"] == "hud" or not self.critical_primary()
        if self.shown is None and can_show:
            self.start_shown(entry, duration)
        elif self.shown is not None and self.shown.data["kind"] == data["kind"] and can_show:
            old = self.shown
            self.cancel_timers(old)
            self.shown = None
            self.emit_to(old, "ActivityClosed", GLib.Variant("(ss)", (old.id, "replaced")))
            self.start_shown(entry, duration)
        else:
            if len(self.waiting) >= MAX_WAITING:
                lowest = min(self.waiting, key=lambda t: t.rank())
                if entry.rank() < lowest.rank():
                    raise ApiError("LimitReached", "the transient queue is full")
                self.close(lowest, "evicted")
            self.queue_waiting(entry)
        self.state_changed()
        return entry.id

    # -- user events (Debug) --
    def user_event(self, raw):
        etype = as_string("type", raw.get("type", GLib.Variant("s", "")))
        ident = as_string("id", raw.get("id", GLib.Variant("s", "")))
        entry = self.ongoing.get(ident) or self.find_transient(ident)
        if entry is None:
            raise ApiError("UnknownActivity", "no activity %r" % ident)
        if etype == "action":
            action = as_string("action", raw.get("action", GLib.Variant("s", "")))
            self.emit_to(entry, "ActionInvoked", GLib.Variant("(ss)", (ident, action)))
        elif etype == "click":
            if entry.transient:
                self.close(entry, "dismissed")
            elif entry.data["defaultAction"]:
                self.emit_to(entry, "ActionInvoked",
                             GLib.Variant("(ss)", (ident, entry.data["defaultAction"])))
        elif etype == "dismiss":
            self.close(entry, "ended" if entry.state == "ended" else "dismissed")
        else:
            raise invalid("unknown event type %r" % etype)

    # -- state --
    def state(self):
        c = self.candidates()
        if self.shown is not None:
            view = "hud"
        elif len(c) >= 2:
            view = "minimal"
        elif c:
            view = "compact"
        else:
            view = "idle"
        return {
            "view": view,
            "primary": c[0].id if c else "",
            "secondary": [c[1].id] if len(c) >= 2 else [],
            "expanded": False,
            "pinned": False,
            "paused": False,
            "count": len(self.ongoing),
        }

    def state_variant(self, st):
        return GLib.Variant("a{sv}", {
            "view": GLib.Variant("s", st["view"]),
            "primary": GLib.Variant("s", st["primary"]),
            "secondary": GLib.Variant("as", st["secondary"]),
            "expanded": GLib.Variant("b", st["expanded"]),
            "pinned": GLib.Variant("b", st["pinned"]),
            "paused": GLib.Variant("b", st["paused"]),
            "count": GLib.Variant("u", st["count"]),
        })

    def state_changed(self):
        if not self.state_pending:
            self.state_pending = True
            GLib.idle_add(self.flush_state)

    def flush_state(self):
        self.state_pending = False
        st = self.state()
        if st != self.last_state:
            old = self.last_state or {}
            self.last_state = st
            self.conn.emit_signal(None, PATH, IFACE, "StateChanged", GLib.Variant.new_tuple(self.state_variant(st)))
            changed = {}
            if st["view"] != old.get("view"):
                changed["View"] = GLib.Variant("s", st["view"])
            if st["primary"] != old.get("primary"):
                changed["PrimaryActivity"] = GLib.Variant("s", st["primary"])
            if st["count"] != old.get("count"):
                changed["ActivityCount"] = GLib.Variant("u", st["count"])
            if st["paused"] != old.get("paused"):
                changed["Paused"] = GLib.Variant("b", st["paused"])
            if changed:
                self.conn.emit_signal(None, PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                                      GLib.Variant("(sa{sv}as)", (IFACE, changed, [])))
        return GLib.SOURCE_REMOVE

    def caps(self):
        return GLib.Variant("a{sv}", {
            "apiVersion": GLib.Variant("u", 1),
            "maxPayloadBytes": GLib.Variant("u", MAX_PAYLOAD),
            "maxActions": GLib.Variant("u", 3),
            "kinds": GLib.Variant("as", KINDS),
            "contentTypes": GLib.Variant("as", CONTENT_TYPES),
            "features": GLib.Variant("as", []),
        })

    def list_for(self, sender):
        out = []
        entries = [e for e in self.candidates() if sender in e.listeners]
        entries += [t for t in ([self.shown] if self.shown else []) + self.waiting if t.owner == sender]
        for e in entries:
            d = {k: to_variant(k, v) for k, v in e.data.items()
                 if k in SCHEMA_TYPES or v}  # empty slots, card and actions are left out
            d["id"] = GLib.Variant("s", e.id)
            d["state"] = GLib.Variant("s", e.state)
            d["created"] = GLib.Variant("x", e.created)
            d["updated"] = GLib.Variant("x", e.updated)
            out.append(d)
        return GLib.Variant("(aa{sv})", (out,))

    def on_name_owner_changed(self, conn, sender, path, iface, signal_name, params):
        name, old, new = params.unpack()
        if not name.startswith(":") or new:
            return
        self.buckets.pop(name, None)
        for e in list(self.ongoing.values()):
            if e.owner == name and e.data["bound"]:
                e.listeners.discard(name)
                self.close(e, "disconnected")
            else:
                e.listeners.discard(name)

    # -- dispatch --
    def method_call(self, conn, sender, path, iface, method, params, invocation):
        try:
            if iface == DEBUG_IFACE and method == "SimulateUserEvent":
                self.user_event(dict_of(params.get_child_value(0)))
                invocation.return_value(None)
                return
            if method in ("Show", "Update", "End", "Flash", "List"):
                self.rate(sender)
            if method in ("Show", "Update", "End", "Flash"):
                check_payload(params)
            if method == "Show":
                ident = params.get_child_value(0).get_string()
                result = self.show(sender, ident, dict_of(params.get_child_value(1)))
                invocation.return_value(GLib.Variant("(s)", (result,)))
            elif method == "Update":
                self.update(sender, params.get_child_value(0).get_string(), dict_of(params.get_child_value(1)))
                invocation.return_value(None)
            elif method == "End":
                self.end(sender, params.get_child_value(0).get_string(), dict_of(params.get_child_value(1)))
                invocation.return_value(None)
            elif method == "Flash":
                result = self.flash(sender, dict_of(params.get_child_value(0)))
                invocation.return_value(GLib.Variant("(s)", (result,)))
            elif method == "List":
                invocation.return_value(self.list_for(sender))
            elif method == "GetState":
                invocation.return_value(GLib.Variant.new_tuple(self.state_variant(self.state())))
            elif method == "GetCapabilities":
                invocation.return_value(GLib.Variant.new_tuple(self.caps()))
            else:
                invocation.return_dbus_error("org.freedesktop.DBus.Error.UnknownMethod", method)
        except ApiError as e:
            invocation.return_dbus_error(ERROR + e.name, e.message)

    def get_property(self, conn, sender, path, iface, prop):
        st = self.state()
        return {
            "Version": GLib.Variant("u", 1),
            "View": GLib.Variant("s", st["view"]),
            "PrimaryActivity": GLib.Variant("s", st["primary"]),
            "ActivityCount": GLib.Variant("u", st["count"]),
            "Paused": GLib.Variant("b", st["paused"]),
        }.get(prop)


def main():
    loop = GLib.MainLoop()
    conn = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    host = Host(conn)
    with open(XML_PATH, encoding="utf-8") as f:
        info = Gio.DBusNodeInfo.new_for_xml(f.read()).interfaces[0]
    conn.register_object(PATH, info, host.method_call, host.get_property, None)
    if host.debug:
        debug_info = Gio.DBusNodeInfo.new_for_xml(DEBUG_XML).interfaces[0]
        conn.register_object(PATH + "/Debug", debug_info, host.method_call, None, None)

    status = {"code": 0}

    def acquired(*_):
        host.last_state = host.state()

    def lost(*_):
        # Name already owned (DoNotQueue): like the host, a second instance exits 0.
        sys.stderr.write("mockhost: %s is already owned; exiting\n" % NAME)
        loop.quit()

    Gio.bus_own_name_on_connection(conn, NAME, Gio.BusNameOwnerFlags.DO_NOT_QUEUE, acquired, lost)
    try:
        from gi.repository import GLibUnix
        signal_add = GLibUnix.signal_add
    except ImportError:
        signal_add = GLib.unix_signal_add
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal_add(GLib.PRIORITY_DEFAULT, sig, lambda: (loop.quit(), GLib.SOURCE_REMOVE)[1])
    loop.run()
    return status["code"]


if __name__ == "__main__":
    sys.exit(main())
