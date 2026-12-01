#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""A long process with progress, from Python.

Needs: Python 3 and PyGObject (see island.py). Try: python3 progress.py
STEPS and DELAY in the environment change the simulated work.
"""

import os
import sys
import time

from gi.repository import GLib

from island import Island, is_unavailable

ACTIVITY = "example.python.progress"
STEPS = int(os.environ.get("STEPS", "20"))
DELAY = float(os.environ.get("DELAY", "0.5"))

island = Island()
try:
    island.show(ACTIVITY, {
        "kind": GLib.Variant("s", "progress"),
        "title": GLib.Variant("s", "Exporting the library"),
        "subtitle": GLib.Variant("s", "Starting"),
        "icon": GLib.Variant("s", "document-export"),
        "progress": GLib.Variant("d", 0.0),
        # The activity disappears if this script dies without ending it.
        "bound": GLib.Variant("b", True),
    })
except GLib.Error as error:
    if not is_unavailable(error):
        raise
    print("the island is not available; working without it", file=sys.stderr)
    island = None

status = "success"
try:
    for step in range(1, STEPS + 1):
        time.sleep(DELAY)  # the real work would go here
        if island:
            island.update(ACTIVITY, {
                "progress": GLib.Variant("d", step / STEPS),
                "subtitle": GLib.Variant("s", "Album %d of %d" % (step, STEPS)),
            })
except KeyboardInterrupt:
    status = "cancelled"
finally:
    if island:
        island.end(ACTIVITY, {
            "status": GLib.Variant("s", status),
            "dismissAfter": GLib.Variant("d", 3.0),
            "final": GLib.Variant("a{sv}", {"subtitle": GLib.Variant(
                "s", "Done" if status == "success" else "Stopped")}),
        })
print("done" if status == "success" else "stopped")
