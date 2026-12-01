# SPDX-License-Identifier: GPL-3.0-or-later
"""Tests of the eyotctl command-line client.

Run through tests/api/run.sh, which points EYOTCTL at the binary under test and
gives eyotctl a private XDG_STATE_HOME for its tokens.
"""

import json
import os
import signal
import stat
import subprocess
import tempfile
import time
import unittest

from eyottest import (IslandTestCase, d, has_debug_interface, now_ms, pump, run_ctl, s,
                      wait_until, write_png)

STATE_DIR = os.path.join(os.environ.get("XDG_STATE_HOME", ""), "eyot", "ctl")


def token_path(ident):
    return os.path.join(STATE_DIR, "_" + ident if ident.startswith(".") else ident)


def start_ctl(*args):
    return subprocess.Popen([os.environ["EYOTCTL"], *args], stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True)


class CtlTestCase(IslandTestCase):
    def setUp(self):
        super().setUp()
        self.started = []

    def tearDown(self):
        for ident in self.started:
            run_ctl("end", ident, "--dismiss-after", "0")
        super().tearDown()

    def ctl(self, *args, ok=True, **kwargs):
        proc = run_ctl(*args, **kwargs)
        if ok:
            self.assertEqual(proc.returncode, 0, "eyotctl %s failed: %s" % (" ".join(args), proc.stderr))
        return proc

    def show(self, *args):
        proc = self.ctl("show", *args)
        ident = proc.stdout.strip().splitlines()[0]
        self.started.append(ident)
        return ident

    def claim(self, ident):
        """The raw API view of an activity created by eyotctl, through its stored token."""
        c = self.client()
        with open(token_path(ident)) as f:
            tok = f.read().strip()
        c.update(ident, {"token": s(tok)})
        return c, c.listed(ident)


class Usage(CtlTestCase):
    """Help, usage errors and exit status 2."""

    def test_help(self):
        proc = self.ctl("--help")
        for command in ("show", "update", "end", "flash", "list", "state", "caps", "watch", "timer",
                        "run", "settings", "version"):
            self.assertIn(command, proc.stdout)
        for command in ("show", "update", "end", "flash", "list", "state", "caps", "watch", "timer",
                        "run", "settings", "version"):
            with self.subTest(command=command):
                self.assertIn("Usage: eyotctl " + command, self.ctl("help", command).stdout)
                self.assertIn("Usage: eyotctl " + command, self.ctl(command, "--help").stdout)

    def test_usage_errors(self):
        cases = [
            (),
            ("bogus",),
            ("show", "--bogus"),
            ("show", "positional"),
            ("show", "--title"),
            ("show", "--priority", "urgent"),
            ("show", "--progress", "abc"),
            ("show", "--progress", "150%"),
            ("show", "--timeout", "soon"),
            ("show", "--countdown", "-5"),
            ("show", "--id", "bad id"),
            ("show", "--action", "nolabel"),
            ("show", "--action", "a:A", "--action", "b:B", "--action", "c:C", "--action", "d:D"),
            ("show", "--alert=yes"),
            ("show", "--json", "/nonexistent/file.json"),
            ("update",),
            ("update", "a", "b"),
            ("end",),
            ("end", "x", "--status", "done"),
            ("end", "x", "--dismiss-after", "later"),
            ("flash", "--duration", "x"),
            ("timer",),
            ("timer", "soon"),
            ("timer", "0"),
            ("run",),
            ("run", "--title"),
            ("watch", "a", "b"),
            ("list", "extra"),
            ("help", "bogus"),
        ]
        for args in cases:
            with self.subTest(args=args):
                proc = run_ctl(*args)
                self.assertEqual(proc.returncode, 2, proc.stderr)
                self.assertTrue(proc.stderr.strip(), "no message on stderr")

    def test_bad_json(self):
        for text in ("{not json", "[1, 2]", '{"title": null}'):
            with self.subTest(text=text):
                proc = run_ctl("show", "--json", "-", input=text)
                self.assertEqual(proc.returncode, 2, proc.stderr)

    def test_version(self):
        self.assertRegex(self.ctl("--version").stdout, r"^eyotctl \d+\.\d+\.\d+\n$")
        out = self.ctl("version").stdout.splitlines()
        self.assertRegex(out[0], r"^eyotctl \d+\.\d+\.\d+$")
        self.assertRegex(out[1], r"^island api \d+$")


class Unavailable(CtlTestCase):
    """Exit status 3 without an island."""

    def test_no_bus(self):
        env = {"DBUS_SESSION_BUS_ADDRESS": "unix:path=/nonexistent/eyot-test-bus"}
        for args in (("show", "--title", "x"), ("state",), ("list",), ("version",)):
            with self.subTest(args=args):
                proc = run_ctl(*args, env=env)
                self.assertEqual(proc.returncode, 3, proc.stderr)
                self.assertIn("not available", proc.stderr)

    def test_bus_without_island(self):
        conf = os.path.join(os.environ["EYOT_TEST_REPO"], "tests", "dbus", "session.conf")
        out = subprocess.run(["dbus-daemon", "--config-file=" + conf, "--fork", "--print-address=1",
                              "--print-pid=1"], capture_output=True, text=True, check=True).stdout.split()
        address, pid = out[0], int(out[1])
        try:
            proc = run_ctl("show", "--title", "x", env={"DBUS_SESSION_BUS_ADDRESS": address})
            self.assertEqual(proc.returncode, 3, proc.stderr)
            self.assertIn("ServiceUnknown", proc.stderr)
            proc = run_ctl("run", "--", "sh", "-c", "exit 4", env={"DBUS_SESSION_BUS_ADDRESS": address})
            self.assertEqual(proc.returncode, 4, "run must still run the command and keep its status")
            self.assertIn("not available", proc.stderr)
        finally:
            os.kill(pid, signal.SIGTERM)


class ShowUpdateEnd(CtlTestCase):
    """show / update / end and the token store."""

    def test_show_prints_id_and_stores_token(self):
        ident = self.show("--id", "t.ctl.basic", "--title", "Building", "--kind", "progress", "--progress", "0")
        self.assertEqual(ident, "t.ctl.basic")
        path = token_path(ident)
        self.assertTrue(os.path.isfile(path))
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(STATE_DIR).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(STATE_DIR)).st_mode), 0o700)
        with open(path) as f:
            tok = f.read().strip()
        self.assertRegex(tok, r"^[A-Za-z0-9_-]{43}$")
        _c, entry = self.claim(ident)
        self.assertEqual(entry["title"], "Building")
        self.assertEqual(entry["kind"], "progress")
        self.assertEqual(entry["progress"], 0.0)
        self.assertFalse(entry.get("bound", False), "eyotctl activities are never bound")

    def test_generated_id(self):
        ident = self.show("--title", "Generated")
        self.assertRegex(ident, r"^a-[0-9]+$")
        self.assertTrue(os.path.isfile(token_path(ident)))

    def test_update_from_another_process(self):
        ident = self.show("--id", "t.ctl.upd", "--title", "Building", "--progress", "0.1")
        self.ctl("update", ident, "--progress", "60%", "--subtitle", "linking")
        _c, entry = self.claim(ident)
        self.assertAlmostEqual(entry["progress"], 0.6)
        self.assertEqual(entry["subtitle"], "linking")
        self.assertEqual(entry["title"], "Building")
        self.ctl("update", ident, "--progress", "-1", "--subtitle", "")
        _c, entry = self.claim(ident)
        self.assertLess(entry.get("progress", -1), 0)
        self.assertEqual(entry.get("subtitle", ""), "")

    def test_show_again_replaces(self):
        ident = self.show("--id", "t.ctl.again", "--title", "One", "--subtitle", "s")
        self.show("--id", ident, "--title", "Two")
        _c, entry = self.claim(ident)
        self.assertEqual(entry["title"], "Two")
        self.assertEqual(entry.get("subtitle", ""), "")

    def test_all_display_options(self):
        tmp = tempfile.mkdtemp(dir=os.environ.get("EYOT_TEST_WORKDIR"))
        write_png(os.path.join(tmp, "art.png"))
        before = now_ms()
        ident = self.show("--id", "t.ctl.opts", "--title", "T", "--subtitle", "S", "--body", "B",
                          "--icon", os.path.join(tmp, "art.png"),
                          "--priority", "high", "--kind", "timer", "--accent", "#94e2d5",
                          "--timeout", "1h", "--countdown", "25m", "--action", "stop:Stop:process-stop",
                          "--action", "later:Later", "--alert", "--sticky", "--private", "--indeterminate")
        _c, entry = self.claim(ident)
        self.assertEqual(entry["priority"], "high")
        self.assertEqual(entry["kind"], "timer")
        self.assertEqual(entry["accent"], "#94e2d5")
        self.assertEqual(entry["timeout"], 3600)
        self.assertTrue(entry["sticky"])
        self.assertTrue(entry["private"])
        self.assertTrue(entry["indeterminate"])
        self.assertEqual(entry["body"], "B")
        self.assertTrue(before + 25 * 60000 - 2000 <= entry["countdown"] <= now_ms() + 25 * 60000 + 2000)
        self.assertEqual([a["id"] for a in entry["actions"]], ["stop", "later"])
        self.assertEqual(entry["actions"][0]["label"], "Stop")
        self.assertEqual(entry["actions"][0].get("icon"), "process-stop")

    def test_relative_paths_become_absolute(self):
        tmp = tempfile.mkdtemp(dir=os.environ.get("EYOT_TEST_WORKDIR"))
        write_png(os.path.join(tmp, "art.png"))
        proc = subprocess.run([os.environ["EYOTCTL"], "show", "--id", "t.ctl.rel", "--image", "art.png",
                               "--icon", "./art.png"], cwd=tmp, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.started.append("t.ctl.rel")
        _c, entry = self.claim("t.ctl.rel")
        expected = os.path.realpath(os.path.join(tmp, "art.png"))
        self.assertEqual(os.path.realpath(entry["image"]), expected)
        self.assertTrue(os.path.isabs(entry["image"]))
        self.assertTrue(os.path.isabs(entry["icon"]))
        self.assertEqual(os.path.realpath(entry["icon"]), expected)

    def test_json_input(self):
        target = now_ms() + 600000
        doc = {"title": "Print queue", "relevance": 2, "countdown": target,
               "trailing": {"type": "text", "value": "3 left"},
               "minimal": {"type": "ring", "value": 1},
               "expanded": {"layout": "list", "center": [{"type": "text", "value": "a"},
                                                         {"type": "text", "value": "b"}]},
               "actions": [{"id": "ok", "label": "OK", "style": "default"}],
               "futureKey": [1, 2.5, "x"]}
        proc = self.ctl("show", "--id", "t.ctl.json", "--json", "-", "--title", "Override",
                        input=json.dumps(doc))
        self.started.append("t.ctl.json")
        self.assertEqual(proc.stdout.strip(), "t.ctl.json")
        _c, entry = self.claim("t.ctl.json")
        self.assertEqual(entry["title"], "Override", "explicit options must override --json")
        self.assertEqual(entry["countdown"], target)
        self.assertEqual(entry["relevance"], 2.0)
        self.assertEqual(entry["trailing"]["value"], "3 left")
        self.assertEqual(entry["minimal"]["value"], 1.0)
        self.assertEqual(len(entry["expanded"]["center"]), 2)
        self.assertEqual(entry["actions"][0]["id"], "ok")
        path = os.path.join(os.environ["EYOT_TEST_WORKDIR"], "activity.json")
        with open(path, "w") as f:
            json.dump({"subtitle": "from a file"}, f)
        self.ctl("update", "t.ctl.json", "--json", path)
        _c, entry = self.claim("t.ctl.json")
        self.assertEqual(entry["subtitle"], "from a file")

    def test_end(self):
        ident = self.show("--id", "t.ctl.end", "--title", "Working")
        self.ctl("end", ident, "--status", "success", "--dismiss-after", "5", "--title", "Done")
        state = self.observer.state()
        self.assertGreaterEqual(state["count"], 1)
        # Ended: no more updates, but End again is fine (idempotent).
        proc = self.ctl("update", ident, "--title", "x", ok=False)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("UnknownActivity", proc.stderr)
        self.ctl("end", ident)
        self.ctl("end", ident, "--dismiss-after", "0")

    def test_end_now_removes_token(self):
        ident = self.show("--id", "t.ctl.endnow", "--title", "x")
        self.ctl("end", ident, "--dismiss-after", "0")
        self.assertFalse(os.path.exists(token_path(ident)))

    def test_api_errors_exit_1(self):
        proc = self.ctl("update", "t.ctl.missing", "--title", "x", ok=False)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("io.github.eyotisland.Eyot1.Error.UnknownActivity", proc.stderr)
        proc = self.ctl("show", "--id", "eyot.reserved", "--title", "x", ok=False)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("InvalidArgument", proc.stderr)
        proc = self.ctl("show", "--kind", "hud", ok=False)
        self.assertEqual(proc.returncode, 1)
        # Somebody else's activity, created without a token.
        other = self.client()
        other.show("t.ctl.foreign", {"title": s("not yours")})
        proc = self.ctl("update", "t.ctl.foreign", "--title", "x", ok=False)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("NotOwner", proc.stderr)
        self.assertIn("no stored token", proc.stderr)


class FlashTimerList(CtlTestCase):
    def test_flash(self):
        proc = self.ctl("flash", "--icon", "edit-copy", "--title", "Copied", "--duration", "1.5")
        self.assertTrue(proc.stdout.strip())

    def test_flash_wait(self):
        start = time.monotonic()
        proc = self.ctl("flash", "--title", "Short", "--duration", "0.5", "--wait")
        lines = proc.stdout.splitlines()
        self.assertEqual(len(lines), 2, proc.stdout)
        self.assertEqual(lines[1], "closed expired")
        self.assertGreaterEqual(time.monotonic() - start, 0.4)

    def test_timer(self):
        before = now_ms()
        ident = self.show_timer("2m", "Tea", "break")
        _c, entry = self.claim(ident)
        self.assertEqual(entry["kind"], "timer")
        self.assertEqual(entry["title"], "Tea break")
        self.assertTrue(before + 120000 - 2000 <= entry["countdown"] <= now_ms() + 120000 + 2000)
        self.ctl("end", ident)

    def show_timer(self, *args):
        ident = self.ctl("timer", *args).stdout.strip()
        self.started.append(ident)
        return ident

    def test_list(self):
        one = self.show("--id", "t.ctl.list1", "--title", "First", "--progress", "40%")
        two = self.show("--id", "t.ctl.list2", "--title", "Second")
        out = self.ctl("list").stdout
        self.assertIn("ID", out.splitlines()[0])
        self.assertIn("t.ctl.list1", out)
        self.assertIn("40%", out)
        entries = json.loads(self.ctl("list", "--json").stdout)
        ids = [e["id"] for e in entries]
        self.assertIn(one, ids)
        self.assertIn(two, ids)
        first = [e for e in entries if e["id"] == one][0]
        self.assertEqual(first["title"], "First")
        self.assertNotIn("token", first)
        self.ctl("end", two, "--dismiss-after", "0")
        ids = [e["id"] for e in json.loads(self.ctl("list", "--json").stdout)]
        self.assertNotIn(two, ids)

    def test_list_removes_stale_tokens(self):
        os.makedirs(STATE_DIR, mode=0o700, exist_ok=True)
        ghost = token_path("t.ctl.ghost")
        with open(ghost, "w") as f:
            f.write("ghost-token-0123456789abcdef\n")
        self.ctl("list")
        self.assertFalse(os.path.exists(ghost), "the token of a gone activity was kept")

    def test_state_and_caps(self):
        lines = self.ctl("state").stdout.splitlines()
        keys = [line.split("=", 1)[0] for line in lines]
        self.assertEqual(keys[:7], ["view", "primary", "secondary", "expanded", "pinned", "paused", "count"])
        state = json.loads(self.ctl("state", "--json").stdout)
        self.assertIsInstance(state["count"], int)
        self.assertIsInstance(state["secondary"], list)
        caps = json.loads(self.ctl("caps", "--json").stdout)
        self.assertEqual(caps["maxPayloadBytes"], 16384)
        self.assertIn("timer", caps["kinds"])
        text = self.ctl("caps").stdout
        self.assertIn("maxActions=3", text)


class Waiting(CtlTestCase):
    """--wait and watch."""

    def wait_line(self, proc, timeout=5.0):
        # Reads straight from the pipe: a buffered readline() may take several lines at once,
        # and select() would then wait for data that has already been read.
        import select
        buffers = self.__dict__.setdefault("_line_buffers", {})
        buf = buffers.get(proc.pid, b"")
        fd = proc.stdout.fileno()
        end = time.monotonic() + timeout
        while b"\n" not in buf and time.monotonic() < end:
            ready, _, _ = select.select([fd], [], [], 0.05)
            if ready:
                chunk = os.read(fd, 4096)
                if not chunk:
                    break
                buf += chunk
            pump(0)
        if b"\n" not in buf:
            buffers[proc.pid] = buf
            self.fail("no output from eyotctl within %.1f s" % timeout)
        line, rest = buf.split(b"\n", 1)
        buffers[proc.pid] = rest
        return line.decode("utf-8") + "\n"

    def test_show_wait_closed(self):
        proc = start_ctl("show", "--id", "t.ctl.wait", "--title", "Question", "--wait")
        self.started.append("t.ctl.wait")
        self.assertEqual(self.wait_line(proc).strip(), "t.ctl.wait")
        self.ctl("update", "t.ctl.wait", "--subtitle", "still waiting")
        self.ctl("end", "t.ctl.wait", "--dismiss-after", "0")
        out, err = proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 0, err)
        self.assertEqual(out.strip(), "closed ended")

    @unittest.skipUnless(has_debug_interface(), "no Debug interface for simulated button presses")
    def test_show_wait_action(self):
        proc = start_ctl("show", "--id", "t.ctl.ask", "--title", "Deploy?", "--action", "deploy:Deploy",
                         "--action", "later:Later", "--wait")
        self.started.append("t.ctl.ask")
        self.assertEqual(self.wait_line(proc).strip(), "t.ctl.ask")
        self.observer.user_event(type="action", id="t.ctl.ask", action="deploy")
        out, err = proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 0, err)
        self.assertEqual(out.strip(), "action deploy")

    def test_wait_interrupted(self):
        proc = start_ctl("show", "--id", "t.ctl.int", "--title", "x", "--wait")
        self.started.append("t.ctl.int")
        self.assertEqual(self.wait_line(proc).strip(), "t.ctl.int")
        proc.send_signal(signal.SIGINT)
        proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 130)
        _c, entry = self.claim("t.ctl.int")
        self.assertIsNotNone(entry, "the activity must stay after an interrupted --wait")

    def test_watch(self):
        ident = self.show("--id", "t.ctl.watch", "--title", "Watched")
        proc = start_ctl("watch", ident)
        first = self.wait_line(proc)
        self.assertTrue(first.startswith("state view="), first)
        self.assertIn(" count=", first)
        self.ctl("update", ident, "--title", "x")
        self.ctl("end", ident, "--dismiss-after", "0")
        lines = []
        def seen():
            return ("closed %s ended\n" % ident in lines
                    and any(line.startswith("state ") for line in lines))
        end = time.monotonic() + 5
        while time.monotonic() < end and not seen():
            lines.append(self.wait_line(proc))
        self.assertIn("closed %s ended\n" % ident, lines)
        self.assertTrue(any(line.startswith("state ") for line in lines), lines)
        proc.send_signal(signal.SIGINT)
        proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 130)

    def test_watch_without_token(self):
        proc = self.ctl("watch", "t.ctl.notmine", ok=False)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("no stored token", proc.stderr)


class Run(CtlTestCase):
    """eyotctl run."""

    def test_output_untouched_and_status(self):
        proc = self.ctl("run", "--id", "t.ctl.run", "--title", "Job", "--",
                        "sh", "-c", "printf 'out\\nput'; printf 'err' >&2; exit 3", ok=False)
        self.assertEqual(proc.returncode, 3)
        self.assertEqual(proc.stdout, "out\nput")
        self.assertTrue(proc.stderr.startswith("err") or "err" in proc.stderr)
        self.assertFalse(os.path.exists(token_path("t.ctl.run")), "the token of a finished run was kept")
        st = self.observer.state()
        if self.base["count"] == 0:
            self.assertEqual(st["primary"], "t.ctl.run", "the ended activity stays for its dismiss window")

    def test_success_and_stdin(self):
        proc = self.ctl("run", "--", "cat", input="through\n")
        self.assertEqual(proc.stdout, "through\n")

    def test_without_double_dash(self):
        proc = self.ctl("run", "sh", "-c", "exit 0")
        self.assertEqual(proc.returncode, 0)

    def test_not_found(self):
        proc = self.ctl("run", "--", "/nonexistent/command-xyz", ok=False)
        self.assertEqual(proc.returncode, 127)
        self.assertIn("not found", proc.stderr)

    def test_killed_by_signal(self):
        proc = self.ctl("run", "--", "sh", "-c", "kill -TERM $$", ok=False)
        self.assertEqual(proc.returncode, 128 + signal.SIGTERM)

    def test_signals_are_forwarded(self):
        proc = start_ctl("run", "--id", "t.ctl.fwd", "--", "sleep", "30")
        self.started.append("t.ctl.fwd")
        self.assertTrue(wait_until(lambda: self.observer.state()["count"] > self.base["count"], 5),
                        "the activity of run did not appear")
        proc.send_signal(signal.SIGTERM)
        proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 128 + signal.SIGTERM)


if __name__ == "__main__":
    unittest.main()
