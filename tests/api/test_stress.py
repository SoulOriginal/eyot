# SPDX-License-Identifier: GPL-3.0-or-later
"""Stress: hundreds of show/update/end/flash calls while the preset, the animation style
and the spring profiles change under them (run.sh --suite stress).

Regression test of a heap corruption: bouncy springs and strong retargets used to give
Easing.BezierSpline curves with more than ten segments, which Qt's easing curve cannot hold
(it writes past its tables), so the host crashed later in an unrelated free. Run the host
under a heap checker (e.g. glibc's libc_malloc_debug with MALLOC_CHECK_=3) to make any
corruption fatal at once.
"""

import json
import os
import random
import time
import unittest

from eyottest import IslandTestCase, DBusFailure, d, s, pump

# springs the settings window allows at their extremes (bounce up to 0.95, 0.05-5 s)
SPRINGS = [
    None,
    {"smooth": {"duration": 0.5, "bounce": 0}, "bouncy": {"duration": 0.5, "bounce": 0.9},
     "snappy": {"duration": 0.3, "bounce": 0.6}},
    {"smooth": {"duration": 2, "bounce": 0.5}, "bouncy": {"duration": 0.05, "bounce": 0.95},
     "snappy": {"duration": 5, "bounce": 0.9}},
]
STYLES = ["expressive", "smooth", "simple", "expressive", "off"]
PRESETS = ["classic", "glass", "clean", "three-part"]


class StressTest(IslandTestCase):

    def setUp(self):
        super().setUp()
        self.settings = os.path.join(os.environ["XDG_CONFIG_HOME"], "eyot", "settings.json")
        try:
            with open(self.settings, encoding="utf-8") as f:
                self.saved = f.read()
        except FileNotFoundError:
            self.saved = None

    def tearDown(self):
        if self.saved is None:
            if os.path.exists(self.settings):
                os.remove(self.settings)
        else:
            with open(self.settings, "w", encoding="utf-8") as f:
                f.write(self.saved)
        pump(0.6)
        super().tearDown()

    def write_settings(self, rnd):
        doc = {"schemaVersion": 1, "preset": rnd.choice(PRESETS),
               "appearance": {"animationStyle": rnd.choice(STYLES)}}
        springs = rnd.choice(SPRINGS)
        if springs:
            doc["tokenOverrides"] = {"motion": {"springs": springs}}
        os.makedirs(os.path.dirname(self.settings), exist_ok=True)
        tmp = self.settings + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(doc, f)
        os.replace(tmp, self.settings)

    def call(self, fn, *args):
        for _ in range(40):
            try:
                fn(*args)
                self.done += 1
                return
            except DBusFailure as e:
                if e.short != "RateLimited":
                    self.errors[e.short] = self.errors.get(e.short, 0) + 1
                    return
                pump(0.05)

    def test_bursts_while_motion_settings_change(self):
        rnd = random.Random(int(os.environ.get("EYOT_STRESS_SEED", "7")))
        rounds = int(os.environ.get("EYOT_STRESS_ROUNDS", "300"))
        self.done = 0
        self.errors = {}
        clients = [self.client(subscribe=False) for _ in range(3)]
        # an activity belongs to the client that showed it: each client drives its own
        idents = [["stress-%d-%d" % (n, i) for i in range(3)] for n in range(len(clients))]
        start = time.monotonic()
        for i in range(rounds):
            if i % 25 == 0:
                self.write_settings(rnd)
            n = rnd.randrange(len(clients))
            c = clients[n]
            ident = rnd.choice(idents[n])
            op = rnd.random()
            if op < 0.35:
                self.call(c.show, ident, {"title": s("Stress %d" % i), "kind": s("progress"),
                                          "priority": s(rnd.choice(["low", "normal", "high"])),
                                          "progress": d(rnd.random())})
            elif op < 0.6:
                self.call(c.update, ident, {"title": s("Step %d" % i), "progress": d(rnd.random()),
                                            "body": s("x" * rnd.randint(0, 60))})
            elif op < 0.8:
                self.call(c.end, ident, {"dismissAfter": d(rnd.choice([0, 0.05, 0.3]))})
            else:
                self.call(c.flash, {"title": s("Flash %d" % i), "kind": s("generic")})
            # vary the pace: bursts within one frame, retargets mid-flight, settled moves
            pump(rnd.choice([0, 0, 0.005, 0.02, 0.08]))
        for n, c in enumerate(clients):
            for ident in idents[n]:
                self.call(c.end, ident, {"dismissAfter": d(0)})
        pump(1.0)
        # the host is alive and answers
        state = self.observer.state()
        self.assertIn("count", state)
        # every call reached the island; updating or ending an activity that is gone is the
        # only refusal
        self.assertEqual(set(self.errors) - {"UnknownActivity"}, set(), self.errors)
        self.assertGreater(self.done, rounds // 2, self.errors)
        self.assertLess(time.monotonic() - start, 120)


if __name__ == "__main__":
    unittest.main()
