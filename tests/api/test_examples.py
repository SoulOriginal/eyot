# SPDX-License-Identifier: GPL-3.0-or-later
"""Runs the programs in examples/ against the island (shortened with STEPS/DELAY).

Run through tests/api/run.sh. The question examples are answered through the
Debug interface and skipped without it.
"""

import os
import shutil
import subprocess
import time
import unittest

from eyottest import IslandTestCase, has_debug_interface, wait_until

EXAMPLES = os.path.join(os.environ.get("EYOT_TEST_REPO", ""), "examples")


def example_env(**extra):
    env = dict(os.environ)
    env["PATH"] = os.path.dirname(os.environ["EYOTCTL"]) + os.pathsep + env.get("PATH", "")
    env.update(STEPS="3", DELAY="0.1")
    env.update(extra)
    return env


def start(*command, cwd=None):
    return subprocess.Popen(list(command), env=example_env(), cwd=cwd, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True)


class Examples(IslandTestCase):
    def run_example(self, *command, cwd=None, timeout=30):
        proc = subprocess.run(list(command), env=example_env(), cwd=cwd, capture_output=True,
                              text=True, timeout=timeout)
        self.assertEqual(proc.returncode, 0, "%s failed:\n%s\n%s" % (command, proc.stdout, proc.stderr))
        return proc

    def wait_primary(self, ident, timeout=10):
        self.assertTrue(wait_until(lambda: ident in [self.observer.state()["primary"]]
                                   + list(self.observer.state()["secondary"]), timeout),
                        "%s did not appear in the island" % ident)

    SHELLS = [sh for sh in ("sh", "bash", "zsh", "dash") if shutil.which(sh)]

    def test_shell_progress(self):
        for shell in self.SHELLS:
            with self.subTest(shell=shell):
                proc = self.run_example(shell, os.path.join(EXAMPLES, "shell", "progress.sh"))
                self.assertEqual(proc.stdout.strip(), "done")
                self.assertEqual(proc.stderr, "")

    def test_shell_flash(self):
        for shell in self.SHELLS:
            with self.subTest(shell=shell):
                proc = self.run_example(shell, os.path.join(EXAMPLES, "shell", "flash.sh"))
                self.assertEqual(proc.stderr, "")

    @unittest.skipUnless(shutil.which("gdbus"), "gdbus is not installed")
    def test_gdbus_progress(self):
        for shell in self.SHELLS:
            with self.subTest(shell=shell):
                proc = self.run_example(shell, os.path.join(EXAMPLES, "shell", "gdbus-progress.sh"))
                self.assertEqual(proc.stdout.strip(), "done")
                self.assertEqual(proc.stderr, "")

    @unittest.skipUnless(shutil.which("gdbus"), "gdbus is not installed")
    def test_gdbus_flash(self):
        proc = self.run_example("sh", os.path.join(EXAMPLES, "shell", "gdbus-flash.sh"))
        self.assertTrue(proc.stdout.strip().startswith("("), proc.stdout)

    def test_python_progress(self):
        proc = self.run_example("python3", "progress.py", cwd=os.path.join(EXAMPLES, "python"))
        self.assertEqual(proc.stdout.strip(), "done")

    def test_python_flash(self):
        proc = self.run_example("python3", "flash.py", cwd=os.path.join(EXAMPLES, "python"))
        self.assertEqual(proc.stderr, "")

    @unittest.skipUnless(has_debug_interface(), "no Debug interface for simulated button presses")
    def test_shell_question(self):
        proc = start("sh", os.path.join(EXAMPLES, "shell", "question.sh"))
        try:
            self.wait_primary("example.question")
            self.observer.user_event(type="action", id="example.question", action="deploy")
            out, err = proc.communicate(timeout=10)
        finally:
            if proc.poll() is None:
                proc.kill()
        self.assertEqual(proc.returncode, 0, err)
        self.assertEqual(out.strip(), "deploying")

    @unittest.skipUnless(has_debug_interface(), "no Debug interface for simulated button presses")
    def test_python_question(self):
        proc = start("python3", "question.py", cwd=os.path.join(EXAMPLES, "python"))
        try:
            self.wait_primary("example.python.question")
            self.observer.user_event(type="action", id="example.python.question", action="install")
            out, err = proc.communicate(timeout=10)
        finally:
            if proc.poll() is None:
                proc.kill()
        self.assertEqual(proc.returncode, 0, err)
        self.assertEqual(out.strip(), "answer: install")

    def test_python_question_unanswered(self):
        proc = start("python3", "question.py", cwd=os.path.join(EXAMPLES, "python"))
        try:
            self.wait_primary("example.python.question")
            # The script is bound to its connection: killing it removes the activity.
            proc.kill()
            proc.communicate(timeout=10)
            self.assertTrue(wait_until(lambda: "example.python.question" not in
                                       [self.observer.state()["primary"]] + list(self.observer.state()["secondary"]),
                                       5), "a bound activity outlived its owner")
        finally:
            if proc.poll() is None:
                proc.kill()


if __name__ == "__main__":
    unittest.main()
