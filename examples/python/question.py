#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Ask a question with buttons and wait for the answer, from Python.

Needs: Python 3 and PyGObject (see island.py). Try: python3 question.py

The script stays connected, so it receives ActionInvoked and ActivityClosed
for its own activity; no other client sees them.
"""

import sys

from gi.repository import GLib

from island import Island, is_unavailable

ACTIVITY = "example.python.question"

island = Island()
loop = GLib.MainLoop()
outcome = []


def finished(signal_name):
    def callback(activity_id, value):
        if activity_id == ACTIVITY and not outcome:
            outcome.extend([signal_name, value])
            loop.quit()
    return callback


# Subscribe before showing the activity, so that no signal can be missed.
island.on("ActionInvoked", finished("action"))
island.on("ActivityClosed", finished("closed"))

try:
    island.show(ACTIVITY, {
        "title": GLib.Variant("s", "Install 12 updates?"),
        "subtitle": GLib.Variant("s", "A restart is not needed"),
        "icon": GLib.Variant("s", "system-software-update"),
        "priority": GLib.Variant("s", "high"),
        "alert": GLib.Variant("b", True),
        "bound": GLib.Variant("b", True),
        "timeout": GLib.Variant("d", 120.0),  # no answer in 2 minutes: it expires
        "actions": GLib.Variant("aa{sv}", [
            {"id": GLib.Variant("s", "install"), "label": GLib.Variant("s", "Install"),
             "icon": GLib.Variant("s", "download")},
            {"id": GLib.Variant("s", "later"), "label": GLib.Variant("s", "Later")},
        ]),
    })
except GLib.Error as error:
    if is_unavailable(error):
        print("the island is not available", file=sys.stderr)
        sys.exit(1)
    raise

loop.run()
kind, value = outcome
if kind == "action":
    # Still on screen: answer with the result and let it leave.
    print("answer:", value)
    island.end(ACTIVITY, {
        "status": GLib.Variant("s", "success" if value == "install" else "cancelled"),
        "dismissAfter": GLib.Variant("d", 2.0 if value == "install" else 0.0),
        "final": GLib.Variant("a{sv}", {"subtitle": GLib.Variant(
            "s", "Installing" if value == "install" else "Postponed")}),
    })
else:
    print("no answer:", value)  # expired, dismissed, ...
