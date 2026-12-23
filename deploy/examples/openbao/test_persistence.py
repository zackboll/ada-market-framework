# SPDX-License-Identifier: Apache-2.0
"""Offline evidence about the persistence check: what it refuses to run or to report.

No OpenBao is needed or started. Stand-in children play the isolated run.
"""

import contextlib
import fcntl
import io
import json
import os
from pathlib import Path
import re
import runpy
import signal
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import integration_persistence as persistence
import isolation
import qualification
import supervision
from synthetic import HERE, ROOT, main, run

VERDICT = "ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED"
SCRIPTS = ("integration_openbao.py", "integration_persistence.py")
REQUIRED = ["a", "b"]

# A stand-in for the isolated run. The last arguments are its mode and `server`, the
# word by which the parent recognizes a running server.
CHILD = r'''
import os, subprocess, sys, time
sys.path.insert(0, sys.argv[1])
import supervision
def linger():
    subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"], start_new_session=True)
def litter():
    open(os.path.join(sys.argv[2], "x-" + os.environ[supervision.RUN]), "w").close()
send = supervision.attach()
if sys.argv[3] == "interrupted":
    BEFORE
    send(supervision.READY)
    time.sleep(60)
FINAL
'''

# Runs a script as the isolated child, with namespaces, network and launches intercepted.
ISOLATED = r'''
import fcntl, hashlib, json, os, runpy, socket, subprocess, sys
from pathlib import Path
here, scratch, content, *words = sys.argv[1:]
sys.path.insert(0, here)
import isolation, qualification, supervision, synthetic
qualification.RELEASE["binary_sha256"] = hashlib.sha256(b"recorded").hexdigest()
tool = Path(scratch, "bao")
tool.write_text(content)
tool.chmod(0o700)
os.environ["OPENBAO_BIN"] = str(tool)
launched = []
def serve(args, **options):
    if args[0].startswith("/proc/self/fd/"):
        launched.append(Path(args[0]).read_text())
    raise PermissionError("intercepted")
subprocess.Popen, fcntl.ioctl = serve, lambda *args: 0
supervision.attach = lambda: lambda *lines: launched.append("reported")
isolation.verified = lambda *paths: True
socket.if_nameindex = lambda: [(1, "lo")]
qualification.HIDDEN = (scratch,)
qualification.shutil.which = lambda *args, **options: "/synthetic"
script = os.path.join(here, "integration_persistence.py")
sys.argv = [script, "isolated", *words]
try:
    runpy.run_path(script, run_name="__main__")
except SystemExit as end:
    print(json.dumps({"child": end.code, "launched": launched}))
'''


class Prerequisites(unittest.TestCase):
    def setUp(self):
        # These tests start no other program, so this machine need not have any.
        patch = mock.patch.object(qualification.shutil, "which", return_value="/synthetic")
        patch.start()
        self.addCleanup(patch.stop)

    def ends(self, name, *words):
        """Runs a script and returns its message. Nothing may be sealed or started."""
        with mock.patch.object(sys, "argv", [name, *words]), \
                mock.patch.dict(os.environ, OPENBAO_BIN=sys.executable), \
                mock.patch.object(qualification, "pinned", return_value=True), \
                mock.patch.object(isolation, "launch") as launch, mock.patch.object(isolation, "command") as command, \
                mock.patch.object(qualification, "main") as tests, self.assertRaises(SystemExit) as end:
            runpy.run_path(str(HERE / name), run_name="__main__")
        for call in (launch, command, tests):
            call.assert_not_called()
        self.assertNotIn(VERDICT, str(end.exception.code))
        return str(end.exception.code)

    def test_python_without_sealing_is_named(self):
        self.assertEqual(qualification.lacking(), [])  # This machine has all of them.
        names = [(os, name) for name in ("memfd_create", "MFD_CLOEXEC", "MFD_ALLOW_SEALING")]
        names += [(fcntl, "F_" + name) for name in (
            "ADD_SEALS", "GET_SEALS", "SEAL_WRITE", "SEAL_GROW", "SEAL_SHRINK", "SEAL_SEAL")]
        for module, name in names:
            value = getattr(module, name)
            delattr(module, name)
            try:
                for script in SCRIPTS:
                    for words in ((), ("pinned",)):
                        self.assertRegex(self.ends(script, *words), "NOT RUN, this Python cannot seal .* It lacks "
                                         + re.escape(f"{module.__name__}.{name}. "))
                    with mock.patch.object(qualification, "isolated", return_value=True), \
                            mock.patch.object(qualification, "sealed") as sealed:
                        self.assertIn("cannot seal", self.ends(script, "isolated", "pinned"))
                    sealed.assert_not_called()
            finally:
                setattr(module, name, value)

    def test_an_unsealed_copy_is_never_used(self):
        real = fcntl.fcntl

        def refused(descriptor, command, argument=0):
            if command == fcntl.F_ADD_SEALS:
                raise PermissionError
            return real(descriptor, command, argument)

        def ignored(descriptor, command, argument=0):
            return 0 if command == fcntl.F_ADD_SEALS else real(descriptor, command, argument)

        def partial(descriptor, command, argument=0):
            return real(descriptor, command, argument & ~fcntl.F_SEAL_WRITE if command == fcntl.F_ADD_SEALS else argument)
        for kernel in (refused, ignored, partial):
            with mock.patch.object(fcntl, "fcntl", kernel), \
                    mock.patch.object(qualification, "isolated", return_value=True):
                self.assertRaises(OSError, qualification.sealed, __file__)
                for script in SCRIPTS:
                    self.assertIn("NOT RUN, the executable could not be sealed", self.ends(script, "isolated", "pinned"))
        copy = qualification.sealed(__file__)  # Control: the real one is sealed.
        self.addCleanup(os.close, copy)
        self.assertRaises(PermissionError, os.write, copy, b"x")

    def test_missing_program(self):
        with mock.patch.object(qualification.shutil, "which",
                               lambda name, **options: None if name == "openssl" else "/synthetic"):
            self.assertRegex(self.ends(SCRIPTS[1], "pinned"), "NOT RUN, these programs are missing: openssl$")

    def test_arguments(self):
        for words in (("interrupted",), ("pinned", "pinned"), ("address",)):
            self.assertIn("NOT RUN, the only argument is `pinned`", self.ends(SCRIPTS[1], *words))
        for words in (("isolated",), ("isolated", "pinned"), ("isolated", "interrupted", "pinned")):
            self.assertIn("FAILED, the private mounts", self.ends(SCRIPTS[1], *words))
        self.assertIn("NOT RUN, the only argument", self.ends(SCRIPTS[0], "isolated", "interrupted"))


class Child(unittest.TestCase):
    def execute(self, content, *words):
        with tempfile.TemporaryDirectory(prefix="secrets-003-") as scratch:
            result = run([sys.executable, "-B", "-c", ISOLATED, HERE, scratch, content, *words])
        self.assertEqual(result.returncode, 0, result.stderr)
        output = result.stdout.decode()
        self.assertNotIn(VERDICT, output)
        return json.loads(output.splitlines()[-1]), output

    def test_another_executable_is_refused(self):
        for words in (("pinned",), ("interrupted", "pinned")):
            found, _ = self.execute("replaced", *words)
            self.assertEqual(found["launched"], [])
            self.assertRegex(found["child"], "NOT RUN, it is not the recorded OpenBao")

    def test_failed_scenarios_are_not_reported(self):
        found, output = self.execute("recorded", "pinned")
        self.assertEqual((found["child"], "reported" in found["launched"]), (True, False))
        self.assertIn("FAILED, 8 run, 0 skipped\nRequired but not passed: ", output)
        found, _ = self.execute("recorded", "interrupted", "pinned")
        self.assertIn("failed (details withheld)", found["child"])
        self.assertNotIn("reported", found["launched"])

    def test_only_the_parent_gives_the_verdict(self):
        """The child cannot know what outlives it, so it reports instead."""
        report = object()
        with mock.patch.object(sys, "argv", [SCRIPTS[1], "isolated", "pinned"]), \
                mock.patch.object(qualification, "isolated", return_value=True), \
                mock.patch.object(qualification, "sealed", return_value=0), \
                mock.patch.object(qualification, "pinned", return_value=True), \
                mock.patch.object(qualification, "loopback_up"), mock.patch.object(tempfile, "tempdir"), \
                mock.patch.object(qualification, "BAO"), \
                mock.patch.object(qualification.shutil, "which", return_value="/synthetic"), \
                mock.patch.object(supervision, "attach", return_value=report), \
                mock.patch.object(qualification, "main", side_effect=SystemExit) as tests, \
                self.assertRaises(SystemExit):
            runpy.run_path(str(HERE / SCRIPTS[1]), run_name="__main__")
        _, required, verdict, send = tests.call_args.args
        self.assertEqual(required, ["__main__.Persistence." + name for name in persistence.SCENARIOS])
        self.assertEqual((verdict, send), (None, report))

    def test_every_scenario_is_required(self):
        self.assertEqual(sorted(persistence.SCENARIOS),
                         unittest.TestLoader().getTestCaseNames(persistence.Persistence))
        self.assertLessEqual({
            "test_tls", "test_initialization_and_restart", "test_killed_server_recovers",
            "test_outage_keeps_the_generation", "test_restore_in_place", "test_restore_after_losing_the_server",
            "test_audit", "test_cleanup"}, set(persistence.SCENARIOS))

    def test_configuration(self):
        text = persistence.CONFIG.format(host=persistence.HOST, base="/synthetic")
        for part in ('storage "raft"', 'tls_min_version = "tls13"', 'audit "file"', "api_addr", "cluster_addr"):
            self.assertIn(part, text)
        self.assertNotRegex(text, "tls_disable|unsafe|0\\.0\\.0\\.0|\\[::\\]")
        source = (HERE / SCRIPTS[1]).read_text()
        self.assertNotRegex(source, "(?i)skip.verify|CERT_NONE|_create_unverified|\"-dev")
        make = (ROOT / "Makefile").read_text()
        for target, script in zip(("qualify-openbao", "qualify-openbao-persistent"), SCRIPTS):
            self.assertRegex(make, f"(?m)^{target}:\n\tOPENBAO_BIN=.* deploy/examples/openbao/{script} pinned$")
        for workflow in (ROOT / ".github/workflows").iterdir():
            self.assertNotIn("qualify-openbao", workflow.read_text())


class Supervision(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="secrets-003-")
        self.addCleanup(scratch.cleanup)
        self.scratch = scratch.name
        self.name = supervision.secrets.token_hex(16)  # So that concurrent runs do not meet.
        for name, value in (("GRACE", 1), ("PATIENCE", 10)):
            patch = mock.patch.object(supervision, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        patch = mock.patch.object(tempfile, "gettempdir", return_value=self.scratch)
        patch.start()
        self.addCleanup(patch.stop)

    def supervise(self, final="send('a', 'b')", before="", required=REQUIRED, server="server", whole=True):
        """Returns the parent's result, whether it gave the verdict, and its output.
        Unless `whole`, it omits the interrupted runs."""
        script = CHILD.replace("BEFORE", before or "pass").replace("FINAL", final)
        runs = []

        def command(*mode):
            runs.append(mode)
            return [sys.executable, "-B", "-c", script, str(HERE), self.scratch, *(mode or ("complete",)), server]
        output = io.StringIO()
        arguments = "TITLE", command, {**os.environ, supervision.RUN: self.name}, required, "VERDICT"
        with mock.patch.object(supervision.secrets, "token_hex", return_value=self.name):
            try:
                with contextlib.redirect_stdout(output):
                    result = (supervision.supervise if whole else supervision.complete)(*arguments)
            finally:
                self.end()
        self.runs = runs
        return result, "VERDICT" in output.getvalue(), str(result) + output.getvalue()

    def end(self):
        """Ends what a stand-in left on purpose."""
        for entry in Path("/proc").iterdir():
            with contextlib.suppress(OSError):
                if entry.name.isdigit() and f"{supervision.RUN}={self.name}".encode() in (entry / "environ").read_bytes():
                    os.kill(int(entry.name), signal.SIGKILL)
        for path in Path(self.scratch).iterdir():
            path.unlink()

    def test_complete_run(self):
        self.assertEqual(self.supervise()[:2], (0, True))
        self.assertEqual(self.runs, [("interrupted",), ("interrupted",), ()])
        self.assertEqual(self.supervise("send('a', 'b', 'c')", whole=False)[:2], (0, True))  # More may be added.

    def test_incomplete_or_failed_run(self):
        for final in ("pass", "send('a')", "send('a', 'other')", "send('ab')", "send('a', 'b'); sys.exit(1)",
                      "send('a', 'b'); os.kill(os.getpid(), 9)"):
            result, verdict, _ = self.supervise(final, whole=False)
            self.assertTrue(result, final)  # sys.exit() turns it into a failure.
            self.assertFalse(verdict, final)
        self.assertIn("not reported as passed: b", self.supervise("send('a')", whole=False)[2])
        result, verdict, _ = self.supervise(required=[], whole=False)
        self.assertEqual((bool(result), verdict), (True, False))

    def test_leftovers_of_the_complete_run(self):
        for what, left in (("linger()", "processes"), ("litter()", "files"), ("linger(); litter()", "processes and files")):
            result, verdict, _ = self.supervise(what + "; send('a', 'b')", whole=False)
            self.assertEqual((result, verdict), (f"TITLE: FAILED, the run left {left}", False))

    def test_leftovers_of_an_interrupted_run(self):
        for what, left in (("linger()", "processes"), ("litter()", "files")):
            result, verdict, _ = self.supervise(before=what)
            self.assertEqual((result, verdict), (f"TITLE: FAILED, a run that was killed left {left}", False))
            self.assertEqual(self.runs, [("interrupted",)])  # The real run does not start.

    def test_an_interruption_needs_a_running_server(self):
        for options in ({"before": "sys.exit(1)"}, {"before": "send('other')"}, {"server": "idle"}):
            result, verdict, _ = self.supervise(**options)
            self.assertEqual((result, verdict), ("TITLE: FAILED, the run to interrupt did not start", False))

    def test_exploration_has_no_verdict(self):
        self.assertEqual(self.supervise(required=None)[:2], (0, False))
        result, verdict, _ = self.supervise("litter()", required=None, whole=False)
        self.assertEqual((bool(result), verdict), (True, False))

    def test_unavailable_namespaces(self):
        self.assertEqual(supervision.supervise("TITLE", lambda *mode: None, {}, REQUIRED, "VERDICT"),
                         "TITLE: NOT RUN, private namespaces are unavailable")

    def test_a_run_ends_with_its_parent(self):
        """The parent is killed, so it can do nothing for its child."""
        parent = ("import os, sys; sys.path.insert(0, sys.argv[1]); import supervision\n"
                  "child = supervision.Child([sys.executable, '-B', '-c', sys.argv[3], *sys.argv[1:3],"
                  " 'interrupted', 'server'], dict(os.environ))\n"
                  "assert child.report(10) == [supervision.READY]\n"
                  "print('ready', flush=True); sys.stdin.read()")
        script = CHILD.replace("BEFORE", "pass").replace("FINAL", "pass")
        self.addCleanup(self.end)
        with subprocess.Popen([sys.executable, "-B", "-c", parent, str(HERE), self.scratch, script],
                              env={**os.environ, supervision.RUN: self.name}, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE) as process:
            self.assertEqual(process.stdout.readline(), b"ready\n")
            self.assertEqual(len(supervision.carriers(self.name)), 2)
            process.kill()
        self.assertEqual(supervision.leftovers(self.name), [])


if __name__ == "__main__":
    main("PERSISTENCE HARNESS (stand-in children, intercepted launches)")
