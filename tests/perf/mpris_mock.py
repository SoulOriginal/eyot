#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""A playing MPRIS player for tests/perf/perf.py (media scenario).

Owns org.mpris.MediaPlayer2.eyotperf on the session bus of its environment and
plays a made-up three-minute track: PlaybackStatus "Playing", Rate 1.0, a
Position that advances with the clock, no sound and no cover art. It prints
"ready" once it owns the name and runs until terminated.
"""

import sys
import time

from gi.repository import Gio, GLib

BUS_NAME = "org.mpris.MediaPlayer2.eyotperf"
OBJECT = "/org/mpris/MediaPlayer2"
LENGTH_US = 180 * 1000 * 1000

XML = """
<node>
  <interface name="org.mpris.MediaPlayer2">
    <method name="Raise"/>
    <method name="Quit"/>
    <property name="CanQuit" type="b" access="read"/>
    <property name="CanRaise" type="b" access="read"/>
    <property name="HasTrackList" type="b" access="read"/>
    <property name="Identity" type="s" access="read"/>
    <property name="DesktopEntry" type="s" access="read"/>
    <property name="SupportedUriSchemes" type="as" access="read"/>
    <property name="SupportedMimeTypes" type="as" access="read"/>
  </interface>
  <interface name="org.mpris.MediaPlayer2.Player">
    <method name="Next"/>
    <method name="Previous"/>
    <method name="Pause"/>
    <method name="PlayPause"/>
    <method name="Stop"/>
    <method name="Play"/>
    <method name="Seek"><arg direction="in" type="x" name="Offset"/></method>
    <method name="SetPosition">
      <arg direction="in" type="o" name="TrackId"/>
      <arg direction="in" type="x" name="Position"/>
    </method>
    <method name="OpenUri"><arg direction="in" type="s" name="Uri"/></method>
    <signal name="Seeked"><arg type="x" name="Position"/></signal>
    <property name="PlaybackStatus" type="s" access="read"/>
    <property name="LoopStatus" type="s" access="readwrite"/>
    <property name="Rate" type="d" access="readwrite"/>
    <property name="Shuffle" type="b" access="readwrite"/>
    <property name="Metadata" type="a{sv}" access="read"/>
    <property name="Volume" type="d" access="readwrite"/>
    <property name="Position" type="x" access="read"/>
    <property name="MinimumRate" type="d" access="read"/>
    <property name="MaximumRate" type="d" access="read"/>
    <property name="CanGoNext" type="b" access="read"/>
    <property name="CanGoPrevious" type="b" access="read"/>
    <property name="CanPlay" type="b" access="read"/>
    <property name="CanPause" type="b" access="read"/>
    <property name="CanSeek" type="b" access="read"/>
    <property name="CanControl" type="b" access="read"/>
  </interface>
</node>
"""

start = time.monotonic()
calls = {"get": 0, "method": 0}


def position():
    return int((time.monotonic() - start) * 1e6) % LENGTH_US


def prop(iface, name):
    if iface == "org.mpris.MediaPlayer2":
        return {
            "CanQuit": GLib.Variant("b", False), "CanRaise": GLib.Variant("b", False),
            "HasTrackList": GLib.Variant("b", False), "Identity": GLib.Variant("s", "Perf Player"),
            "DesktopEntry": GLib.Variant("s", ""), "SupportedUriSchemes": GLib.Variant("as", []),
            "SupportedMimeTypes": GLib.Variant("as", []),
        }.get(name)
    meta = {
        "mpris:trackid": GLib.Variant("o", "/org/eyot/perf/track/1"),
        "mpris:length": GLib.Variant("x", LENGTH_US),
        "xesam:title": GLib.Variant("s", "Quiet Harbour"),
        "xesam:artist": GLib.Variant("as", ["The Example Ensemble"]),
        "xesam:album": GLib.Variant("s", "Measurements"),
    }
    return {
        "PlaybackStatus": GLib.Variant("s", "Playing"), "LoopStatus": GLib.Variant("s", "None"),
        "Rate": GLib.Variant("d", 1.0), "Shuffle": GLib.Variant("b", False),
        "Metadata": GLib.Variant("a{sv}", meta), "Volume": GLib.Variant("d", 0.8),
        "Position": GLib.Variant("x", position()), "MinimumRate": GLib.Variant("d", 1.0),
        "MaximumRate": GLib.Variant("d", 1.0), "CanGoNext": GLib.Variant("b", True),
        "CanGoPrevious": GLib.Variant("b", True), "CanPlay": GLib.Variant("b", True),
        "CanPause": GLib.Variant("b", True), "CanSeek": GLib.Variant("b", True),
        "CanControl": GLib.Variant("b", True),
    }.get(name)


def on_call(conn, sender, path, iface, method, params, invocation):
    calls["method"] += 1
    invocation.return_value(None)


def on_get(conn, sender, path, iface, name):
    calls["get"] += 1
    return prop(iface, name)


def on_set(conn, sender, path, iface, name, value):
    return True


def main():
    node = Gio.DBusNodeInfo.new_for_xml(XML)
    conn = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    for info in node.interfaces:
        conn.register_object(OBJECT, info, on_call, on_get, on_set)
    loop = GLib.MainLoop()

    def acquired(*_):
        print("ready", flush=True)

    def lost(*_):
        print("lost", flush=True)
        loop.quit()

    Gio.bus_own_name_on_connection(conn, BUS_NAME, Gio.BusNameOwnerFlags.DO_NOT_QUEUE, acquired, lost)
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, 15, loop.quit)
    loop.run()
    print("calls get=%d method=%d" % (calls["get"], calls["method"]), file=sys.stderr)


if __name__ == "__main__":
    main()
