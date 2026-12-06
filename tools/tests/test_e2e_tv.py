"""Unit tests for tools/e2e_tv.sh's front door: its options and each script's `-- e2e:fake` settings are
read before anything starts, and a bad one exits 2 naming the script, with no fake started and no tool
needed beyond bash. The end-to-end run itself (fakes, curl, lua5.1) is the e2e check of tools/check.sh,
never this module: it needs listening sockets.

Run: python3 -m unittest discover -s tools/tests -v
"""

import os
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(ROOT, "tools", "e2e_tv.sh")


def run(*args):
    env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": os.environ.get("HOME", "/tmp")}
    return subprocess.run(
        ["bash", SCRIPT, *args], capture_output=True, text=True, timeout=60, env=env, cwd=ROOT, check=False
    )


class FrontDoor(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def script(self, *setting_lines, name="probe_e2e.lua"):
        path = os.path.join(self.tmp.name, name)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write("-- a probe script\n")
            for line in setting_lines:
                handle.write(line + "\n")
            handle.write('print("e2e: 0 passed, 0 failed, 0 skipped")\n')
        return path

    def test_help_prints_the_usage(self):
        result = run("--help")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Usage: tools/e2e_tv.sh", result.stdout)
        self.assertIn("-- e2e:fake ARGS", result.stdout)

    def test_unknown_argument_is_a_usage_error(self):
        result = run("--fast")
        self.assertEqual(result.returncode, 2)
        self.assertIn("unknown argument --fast", result.stderr)

    def test_script_option_needs_a_file(self):
        result = run("--script")
        self.assertEqual(result.returncode, 2)
        self.assertIn("--script needs a file", result.stderr)

    def test_missing_script_is_a_usage_error(self):
        result = run("--script", os.path.join(self.tmp.name, "absent.lua"))
        self.assertEqual(result.returncode, 2)
        self.assertIn("absent.lua is missing", result.stderr)

    def test_the_harness_own_arguments_are_refused(self):
        for word in ("--port 7345", "--mdns 0", "--state-file x", "--placeholder-tokens", "--bind 0.0.0.0"):
            with self.subTest(word=word):
                path = self.script("-- e2e:fake " + word)
                result = run("--script", path)
                self.assertEqual(result.returncode, 2, result.stdout)
                self.assertIn(path, result.stderr)
                self.assertIn("may carry", result.stderr)

    def test_bad_values_are_refused_before_anything_starts(self):
        cases = {
            "--pin 12": "four digits",
            "--power maybe": "on or off",
            "--power-mode standby": "quickstart or eco",
            "--boot-delay soon": "seconds",
            "--option noequals": "KEY=VALUE",
            "--token justid": "KEY=VALUE",
            "--model": "ends after --model",
            "--model E65'x": "not a plain word",
        }
        for setting, message in cases.items():
            with self.subTest(setting=setting):
                path = self.script("-- e2e:fake " + setting)
                result = run("--script", path)
                self.assertEqual(result.returncode, 2, result.stdout)
                self.assertIn(message, result.stderr)
                self.assertNotIn("READY", result.stdout)


if __name__ == "__main__":
    unittest.main()
