# SPDX-License-Identifier: MIT
"""A minimal client of the Eyot D-Bus API, shared by the Python examples.

Needs: Python 3 and PyGObject (GLib's Gio bindings). Packages: python-gobject
(Arch, Manjaro), python3-gi (Debian, Ubuntu), python3-gobject (Fedora),
python3-gobject (openSUSE). No other dependency.

The process keeps one connection to the session bus. It therefore owns its
activities and receives their signals without a token; with "bound" an
activity disappears if the process dies.
"""

from gi.repository import Gio, GLib

NAME = "io.github.eyotisland.Eyot"
PATH = "/io/github/eyotisland/Eyot"
IFACE = "io.github.eyotisland.Eyot1"


def is_unavailable(error):
    """True if the island is not installed or not running."""
    name = Gio.DBusError.get_remote_error(error) or ""
    return name in ("org.freedesktop.DBus.Error.ServiceUnknown",
                    "org.freedesktop.DBus.Error.NameHasNoOwner",
                    "org.freedesktop.DBus.Error.NoReply",
                    "org.freedesktop.DBus.Error.Timeout") or name.startswith(
                        "org.freedesktop.DBus.Error.Spawn.")


class Island:
    def __init__(self):
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)

    def call(self, method, args, reply="()"):
        result = self.bus.call_sync(NAME, PATH, IFACE, method, args, GLib.VariantType(reply),
                                    Gio.DBusCallFlags.NONE, 5000, None)
        return result.unpack()

    def show(self, ident, activity):
        return self.call("Show", GLib.Variant("(sa{sv})", (ident, activity)), "(s)")[0]

    def update(self, ident, changes):
        self.call("Update", GLib.Variant("(sa{sv})", (ident, changes)))

    def end(self, ident, options=None):
        self.call("End", GLib.Variant("(sa{sv})", (ident, options or {})))

    def flash(self, hud):
        return self.call("Flash", GLib.Variant("(a{sv})", (hud,)), "(s)")[0]

    def on(self, member, callback):
        """Calls callback(activity_id, value) for ActionInvoked or ActivityClosed.

        Subscribe before showing the activity, so that no signal is missed.
        """
        def handler(_conn, _sender, _path, _iface, _member, params):
            callback(*params.unpack())
        return self.bus.signal_subscribe(NAME, IFACE, member, PATH, None,
                                         Gio.DBusSignalFlags.NONE, handler)
