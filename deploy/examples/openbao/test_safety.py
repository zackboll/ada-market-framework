# SPDX-License-Identifier: Apache-2.0
"""Evidence about the proof itself: what its tests may touch and read."""

import contextlib
import ctypes
import io
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import isolation
from synthetic import HERE, MARKERS, ROOT, check_published, leaked, main, marker, run

REAL = {"test_systemd_creds.py": 3, "integration_openbao.py": 6}  # Tests in each file.

# Loads the real-tool tests as a developer might, in a process whose audit hook
# refuses and records every operation that could have an effect, before it runs.
PROBE = r'''
import json, os, runpy, socket, sys, unittest
here, mode, *files = sys.argv[1:]
CHANGES = {"os." + name for name in ("rename mkdir remove rmdir link symlink chmod chown truncate exec "
                                     "posix_spawn fork forkpty system kill").split()}
attempts = []
def refuse(event, args):
    writes = event == "open" and args[2] & (os.O_WRONLY | os.O_RDWR | os.O_CREAT)
    host = event in ("open", "os.listdir") and str(args[0]).startswith(("/var/lib/systemd", "/run"))
    if event in CHANGES or event.split(".")[0] in ("tempfile", "subprocess", "socket") or writes or host:
        attempts.append(event)
        raise PermissionError(event)
sys.path.insert(0, here)
if mode == "forced":
    import isolation
    isolation.verified = lambda *paths: True
    socket.if_nameindex = lambda: [(1, "lo")]
sys.argv = ["unittest", "isolated"]      # Neither the word
os.environ["OPENBAO_BIN"] = "/bin/false"  # nor a variable is isolation.
sys.addaudithook(refuse)
loader = unittest.TestLoader()
result = unittest.TestResult()
for name in files:
    loader.discover(here, pattern=name).run(result)
    loader.loadTestsFromName(name[:-3]).run(result)
exits = []
for name in files if mode == "plain" else ():
    try:
        runpy.run_path(os.path.join(here, name), run_name="__main__")
    except SystemExit as end:
        exits.append(str(end.code))
    except PermissionError:
        pass  # Recorded as an attempt.
print(json.dumps({"attempts": attempts, "skipped": len(result.skipped), "exits": exits,
                  "stopped": len(result.errors) + len(result.failures)}))
'''


class Isolation(unittest.TestCase):
    def probe(self, mode):
        result = run([sys.executable, "-B", "-c", PROBE, HERE, mode, *REAL])
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout.splitlines()[-1])

    @unittest.skipIf(os.geteuid() == 0, "never loads these tests with privileges")
    def test_unisolated_loading_does_nothing(self):
        found = self.probe("plain")
        self.assertEqual(found["attempts"], [])
        self.assertEqual((found["skipped"], found["stopped"]), (2 * sum(REAL.values()), 0))
        self.assertEqual(len(found["exits"]), len(REAL))
        for text in found["exits"]:
            self.assertRegex(text, "FAILED, the .* missing$")
        # Control: with the guard forced open, the same probe stops every test.
        found = self.probe("forced")
        self.assertEqual((found["skipped"], found["stopped"]), (0, 2 * sum(REAL.values())))
        self.assertGreaterEqual(len(found["attempts"]), found["stopped"])

    def test_unavailable_namespaces_are_reported(self):
        refused = subprocess.CompletedProcess([], 1)
        with mock.patch.object(isolation.shutil, "which", return_value="/synthetic"), \
                mock.patch.object(isolation.subprocess, "run", return_value=refused) as call:
            self.assertIsNone(isolation.launch("unused", ["/run"]))
            self.assertEqual(call.call_count, 1)  # The script itself was not started.
            for name in REAL:
                output = io.StringIO()
                with mock.patch.object(sys, "argv", [name]), contextlib.redirect_stdout(output), \
                        mock.patch.dict(os.environ, OPENBAO_BIN=sys.executable), \
                        self.assertRaises(SystemExit) as end:
                    runpy.run_path(str(HERE / name), run_name="__main__")
                self.assertIn("NOT RUN, private namespaces are unavailable",
                              output.getvalue() + str(end.exception.code))


class Reporting(unittest.TestCase):
    def test_only_the_recorded_release_is_named(self):
        path = HERE / "integration_openbao.py"
        self.assertFalse(runpy.run_path(str(path))["pinned"](sys.executable))
        with mock.patch.object(sys, "argv", [path.name, "pinned"]), \
                mock.patch.dict(os.environ, OPENBAO_BIN=sys.executable), \
                mock.patch.object(isolation, "launch") as launch, self.assertRaises(SystemExit) as end:
            runpy.run_path(str(path), run_name="__main__")
        self.assertRegex(end.exception.code, "^SUPPLIED .* NOT RUN, it is not the recorded OpenBao")
        launch.assert_not_called()

    def test_output_with_a_value_or_token_is_withheld(self):
        script = ("import sys, unittest; sys.path.insert(0, sys.argv.pop(1)); import synthetic\n"
                  "class Case(unittest.TestCase):\n"
                  "    def test(self): print({})\n"
                  "synthetic.TOKENS.add('invented' + '-token'); synthetic.main('TITLE')")
        for text, status in (("'invented' + '-token'", 1), ("synthetic.MARKERS[0]", 1), ("'harmless'", 0)):
            result = run([sys.executable, "-B", "-c", script.format(text), HERE])
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, status)
            self.assertEqual(b"withheld" in output, bool(status))
            self.assertFalse(leaked(output) or b"invented-token" in output)

    def test_every_value_is_known_to_the_leak_check(self):
        self.assertRaises(ValueError, marker, "alpaca-key", 4)


class Opens:
    """Records whether any process opens one of the given files (inotify)."""

    def __init__(self, *paths):
        libc = ctypes.CDLL(None, use_errno=True)
        self.descriptor = libc.inotify_init1(os.O_NONBLOCK | os.O_CLOEXEC)
        for path in paths:
            if libc.inotify_add_watch(self.descriptor, os.fsencode(path), 0x20) < 0:  # IN_OPEN
                raise OSError(ctypes.get_errno(), "inotify")

    def any(self):
        try:
            return bool(os.read(self.descriptor, 65_536))
        except BlockingIOError:
            return False


class Published(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="secrets-001-")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)

    def add(self, *names):
        self.assertEqual(run(["git", "-C", self.root, "add", *names]).returncode, 0)

    def test_leak_check(self):
        for text in MARKERS:
            for data in (text, text.encode().hex(), json.dumps({"a": text})):
                self.assertTrue(leaked("prefix " + data + " suffix"))
        self.assertFalse(leaked("syn."))

    def test_repository(self):
        self.assertIn(os.fsencode((HERE / "README.md").relative_to(ROOT)), check_published(ROOT))

    def test_only_published_files_are_read(self):
        value = marker("alpaca-key", 1)
        self.assertEqual(run(["git", "init", "-q", self.root]).returncode, 0)
        (self.root / ".gitignore").write_text("ignored*\n")
        (self.root / "input").write_text("invented\n")
        (self.root / "ignored-dir").mkdir()
        private = [self.root / name for name in ("ignored", "ignored-dir/data.db", "untracked")]
        for path in private:
            path.write_text(value)
        (self.root / "link").symlink_to("untracked")
        (self.root / "edited").write_text("invented\n")
        self.add(".gitignore", "edited", "input", "link")
        (self.root / "edited").write_text(value)  # Tracked, but this change is not staged.
        opens = Opens(*private, self.root / "edited")
        self.addCleanup(os.close, opens.descriptor)
        self.assertEqual(check_published(self.root), [b".gitignore", b"edited", b"input"])

        (self.root / "input").write_text(f"before {value} after\n")
        self.add("input")
        with self.assertRaises(AssertionError) as caught:
            check_published(self.root)
        self.assertIn("'input'", str(caught.exception))
        self.assertFalse(leaked(str(caught.exception)))

        (self.root / "input").write_text("invented\n")
        (self.root / value).write_text("invented\n")
        self.add("input", ":(glob)syn.*")
        with self.assertRaises(AssertionError) as caught:
            check_published(self.root)
        self.assertIn("withheld", str(caught.exception))
        self.assertFalse(leaked(str(caught.exception)))

        # Neither a subdirectory nor a tree without metadata falls back to a walk.
        self.assertRaises(FileNotFoundError, check_published, self.root / "ignored-dir")
        (self.root / ".git").rename(self.root / "ignored-git")
        self.assertRaises(FileNotFoundError, check_published, self.root)
        self.assertFalse(opens.any())
        private[0].read_text()
        self.assertTrue(opens.any())  # Control: an open is noticed.


if __name__ == "__main__":
    main("SAFETY (intercepted loading, disposable repository)")
