# SPDX-License-Identifier: Apache-2.0
"""Evidence about the proof itself: what its tests may touch and read."""

import base64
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
import machine
from provisioning import NAMES
import qualification
import supervision
import synthetic
from synthetic import HERE, MARKERS, ROOT, VERSIONS, check_published, leaked, main, marker, run

REAL = {"test_systemd_creds.py": 3, "integration_openbao.py": 6,
        "integration_persistence.py": 8, "integration_systemd.py": 11}  # Tests in each file.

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

# Runs integration_openbao.py as the parent, then as the child with exactly the
# arguments and environment that the parent passed on. Nothing is started: namespaces,
# network and server launches are intercepted, and a stand-in file is the recorded
# release. The file is replaced `never`, at the `handover`, or while `running`.
HANDOVER = r'''
import fcntl, hashlib, json, os, runpy, shutil, socket, subprocess, sys, tempfile
from pathlib import Path
here, scratch, replaced, *words = sys.argv[1:]
sys.path.insert(0, here)
import isolation, platform_double, synthetic
platform_double.name_seals()  # This build may lack them; the kernel seals all the same.
script, scratch = os.path.join(here, "integration_openbao.py"), Path(scratch)
tool = scratch / "bao"
tool.write_bytes(b"recorded")
tool.chmod(0o700)
release = json.loads((synthetic.HERE / "openbao-release.json").read_text())
release["binary_sha256"] = hashlib.sha256(b"recorded").hexdigest()
(scratch / "openbao-release.json").write_text(json.dumps(release))
synthetic.HERE = scratch
calls, launched = [], []
def start(args, **options):
    calls.append((args, options.get("env")))
    return subprocess.CompletedProcess(args, 0)
def serve(args, **options):
    if replaced == "running":
        tool.write_bytes(b"replaced")
    launched.append(Path(args[0]).read_bytes().decode())
    raise PermissionError("intercepted")
def execute(*arguments):
    sys.argv = [script, *arguments]
    try:
        runpy.run_path(script, run_name="__main__")
    except SystemExit as end:
        return end.code
subprocess.run, subprocess.Popen, fcntl.ioctl = start, serve, lambda *args: 0
shutil.which = lambda *args, **options: "/synthetic"
temporary = tempfile.TemporaryDirectory
tempfile.TemporaryDirectory = lambda prefix: temporary(prefix=prefix, dir=scratch)
os.environ["OPENBAO_BIN"] = str(tool)
parent = execute(*words)
command, environment = calls[-1]
if replaced == "handover":
    tool.write_bytes(b"replaced")
os.environ.clear()
os.environ.update(environment)
isolation.verified = lambda *paths: True
socket.if_nameindex = lambda: [(1, "lo")]
child = execute(*command[command.index(script) + 1:])
print(json.dumps({"parent": parent, "child": child, "launched": launched}))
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
        """Everything that is checked before them is there, whatever this machine has."""
        refused = subprocess.CompletedProcess([], 1)
        with mock.patch.object(isolation.shutil, "which", return_value="/synthetic"), \
                mock.patch.object(qualification, "lacking", return_value=[]), \
                mock.patch.object(machine, "lacking", return_value=[]), \
                mock.patch.multiple(supervision, lacking=lambda: [], remaining=lambda: False, adopt=mock.DEFAULT), \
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
        self.assertFalse(qualification.pinned(sys.executable))
        with mock.patch.object(sys, "argv", [path.name, "pinned"]), \
                mock.patch.object(qualification, "lacking", return_value=[]), \
                mock.patch.dict(os.environ, OPENBAO_BIN=sys.executable), \
                mock.patch.object(isolation, "launch") as launch, self.assertRaises(SystemExit) as end:
            runpy.run_path(str(path), run_name="__main__")
        self.assertRegex(end.exception.code, "^OpenBao .* NOT RUN, it is not the recorded OpenBao")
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
        for name in NAMES:
            for version in VERSIONS:
                raw = marker(name, version).encode()
                self.assertTrue(raw.decode() in MARKERS)
                forms = [raw, raw.hex().encode(), *(
                    base64.b64encode(b"x" * before + raw + b"y" * after)
                    for before in range(3) for after in range(3))]
                for number, form in enumerate(forms):
                    self.assertTrue(leaked(b"<" + form + b">"), (name, version, number))

    def test_nothing_else_has_a_value(self):
        class Text(str):
            pass
        name = NAMES[0]
        inputs = [(name, version) for version in (
            True, False, 1.0, 2.0, float("nan"), 0, -1, 4, 2**63, "1", b"1", None, [1], 1 + 0j)]
        inputs += [(other, 1) for other in (
            "other", "", name.upper(), name + " ", name.encode(), Text(name), None, 1, [name], NAMES)]
        with mock.patch.object(synthetic.hashlib, "sha256") as derive:
            for number, values in enumerate(inputs):
                with self.subTest(number), self.assertRaises(ValueError) as caught:
                    marker(*values)
                self.assertEqual(str(caught.exception), "the leak check does not know this name or version")
            derive.assert_not_called()


class Qualification(unittest.TestCase):
    """What the mandatory qualification accepts. No OpenBao is needed or started."""

    VERDICT = "ACTUAL_OPENBAO_QUALIFIED"

    def handover(self, replaced, *words):
        with tempfile.TemporaryDirectory(prefix="secrets-001-") as scratch:
            result = run([sys.executable, "-B", "-c", HANDOVER, HERE, scratch, replaced, *words])
        self.assertEqual(result.returncode, 0, result.stderr)
        output = result.stdout.decode()
        self.assertNotIn(self.VERDICT, output)  # No server ran, so nothing can qualify.
        return json.loads(output.splitlines()[-1]), output

    def test_the_child_refuses_another_executable(self):
        found, output = self.handover("handover", "pinned")
        self.assertEqual((found["parent"], found["launched"]), (0, []))
        self.assertRegex(str(found["child"]), "^OpenBao .* NOT RUN, it is not the recorded OpenBao")
        self.assertNotIn("SUPPLIED", output)

    def test_every_launch_uses_the_checked_executable(self):
        for replaced in ("never", "running"):
            found, output = self.handover(replaced, "pinned")
            self.assertEqual(found["launched"], ["recorded"] * REAL["integration_openbao.py"])
            self.assertEqual(found["child"], True)
            self.assertRegex(output, "ACTUAL OpenBao .*: FAILED, 6 run, 0 skipped\nRequired but not passed: ")
            self.assertNotIn("SUPPLIED", output)

    def test_exploration_is_never_a_qualification(self):
        for replaced in ("never", "handover"):  # Even with the recorded executable.
            found, output = self.handover(replaced)
            self.assertEqual(len(found["launched"]), REAL["integration_openbao.py"])
            self.assertIn("SUPPLIED bao executable, UNQUALIFIED", output)
            self.assertNotIn("ACTUAL", output)

    def test_every_scenario_is_required(self):
        module = runpy.run_path(str(HERE / "integration_openbao.py"))
        self.assertEqual(sorted(module["SCENARIOS"]),
                         unittest.TestLoader().getTestCaseNames(module["OpenBao"]))
        self.assertLessEqual({
            "test_policy", "test_versioned_records", "test_rotation_deletion_and_revocation",
            "test_outage_keeps_the_generation", "test_approle_as_documented", "test_cleanup",
        }, set(module["SCENARIOS"]))

    def outcome(self, body, required=True):
        """Runs `main` on a class with the given body; tests a and b are required."""
        script = ("import sys, unittest; sys.path.insert(0, sys.argv.pop(1)); import synthetic\n"
                  "class Case(unittest.TestCase):\n    def ok(self): pass\n    " + body + "\n"
                  "synthetic.main('TITLE'"
                  + (", ['__main__.Case.test_a', '__main__.Case.test_b'], 'VERDICT')" if required else ")"))
        result = run([sys.executable, "-B", "-c", script, HERE])
        self.assertIn(result.returncode, (0, 1))
        self.assertIn(b"TITLE: ", result.stdout + result.stderr)
        return result.returncode == 0, b"VERDICT" in result.stdout + result.stderr

    def test_only_a_complete_run_qualifies(self):
        both = "test_a = test_b = ok; "
        for body in (both, both + "test_new = ok"):  # More scenarios may be added.
            self.assertEqual(self.outcome(body), (True, True), body)
        for body in (
            "pass",  # No test at all.
            "test_a = ok",
            "test_a = test_other = ok",  # The number is right, the identity is not.
            "test_a = ok; test_b = unittest.skip('')(ok)",
            both + "test_new = unittest.skip('')(ok)",
            # A class skipped as a whole is not even counted as run.
            both + "\nclass Other(Case): setUpClass = classmethod(lambda cls: cls.skipTest(cls, ''))",
            "test_a = ok; test_b = lambda self: self.fail()",
            both + "test_new = lambda self: self.fail()",
            "test_a = ok; test_b = lambda self: 1 / 0",
            "test_a = ok; test_b = unittest.expectedFailure(ok)",  # Unexpected success.
            "test_a = ok; test_b = unittest.expectedFailure(lambda self: self.fail())",
            both + "test_new = unittest.expectedFailure(lambda self: self.fail())",
            both + "setUp = lambda self: self.addCleanup(self.fail)",
            both + "tearDown = lambda self: self.fail()",
            both + "tearDownClass = classmethod(lambda cls: 1 / 0)",
            both + "tearDown = lambda self: print(synthetic.MARKERS[0])",  # Withheld.
        ):
            self.assertEqual(self.outcome(body), (False, False), body)

    def test_ordinary_runs_may_skip_but_not_be_empty(self):
        self.assertEqual(self.outcome("test_a = ok; test_b = unittest.skip('')(ok)", False), (True, False))
        self.assertEqual(self.outcome("test_a = unittest.skip('')(ok)", False), (True, False))
        self.assertEqual(self.outcome("pass", False), (False, False))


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

    def check_workflows(self, root):
        workflows = {path: data for path, data in synthetic.published(root)
                     if path.startswith(b".github/workflows/") and path.endswith((b".yml", b".yaml"))}
        self.assertIn(b".github/workflows/ci.yml", workflows)
        for path, data in workflows.items():
            self.assertNotIn(b"qualify-openbao", data, path)

    def test_repository(self):
        self.assertIn(os.fsencode((HERE / "README.md").relative_to(ROOT)), check_published(ROOT))
        self.check_workflows(ROOT)

    def test_workflows_only_from_git(self):
        self.assertEqual(run(["git", "init", "-q", self.root]).returncode, 0)
        folder = self.root / ".github/workflows"
        folder.mkdir(parents=True)
        tracked = folder / "ci.yml"
        tracked.write_text("offline")
        self.add(".github")
        outside = self.root / "private"
        unrelated = folder / "extra.yaml"
        for path in (outside, unrelated):
            path.write_text("qualify-openbao")
        (folder / "link.yml").symlink_to(outside)
        self.add(".github/workflows/link.yml")
        tracked.unlink()
        tracked.symlink_to(outside)
        (folder / "untracked.yml").symlink_to(outside)
        watch = Opens(outside, unrelated)
        self.addCleanup(os.close, watch.descriptor)
        self.check_workflows(self.root)
        self.assertFalse(watch.any())
        self.add(".github/workflows/extra.yaml")
        self.assertRaisesRegex(AssertionError, "qualify-openbao", self.check_workflows, self.root)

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
