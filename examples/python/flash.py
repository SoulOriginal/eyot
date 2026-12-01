#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Short heads-ups that leave by themselves, from Python.

Needs: Python 3 and PyGObject (see island.py). Try: python3 flash.py
"""

import os
import sys
import time

from gi.repository import GLib

from island import Island, is_unavailable

island = Island()
try:
    island.flash({
        "icon": GLib.Variant("s", "mail-send"),
        "title": GLib.Variant("s", "Message sent"),
        "duration": GLib.Variant("d", 1.5),
    })
    # A changing level: the same mergeKey updates the flash on screen and
    # restarts its time instead of queueing new ones.
    for level in (0.3, 0.4, 0.5, 0.6):
        island.flash({
            "mergeKey": GLib.Variant("s", "example.python.level"),
            "icon": GLib.Variant("s", "display-brightness"),
            "title": GLib.Variant("s", "Brightness"),
            "progress": GLib.Variant("d", level),
            "duration": GLib.Variant("d", 1.5),
        })
        time.sleep(float(os.environ.get("DELAY", "0.2")))
except GLib.Error as error:
    if not is_unavailable(error):
        raise
    print("the island is not available", file=sys.stderr)
