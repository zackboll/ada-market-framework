# SPDX-License-Identifier: Apache-2.0
"""The offline tests and the mandatory checks on systems that lack something.

platform_double.py makes a Python without the given names, `/proc` entry or programs. The
unchanged files run in it as separate processes. The offline tests have to pass there,
skip only what needs real supervision, and leave no process. The mandatory checks have to
refuse and to print no verdict. No OpenBao is needed or started.

`os.memfd_create` is not optional: every file here holds its output in it until the output
has been checked.
"""

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

import platform_double
import supervision
from synthetic import ENV, HERE, main
import test_persistence

VERDICTS = ("ACTUAL_OPENBAO_QUALIFIED", "ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED")
DEV, PERSISTENT = "integration_openbao.py", "integration_persistence.py"
CHILDREN = "/proc/self/task/*/children"
OWNERSHIP = (CHILDREN, "os.waitid", "os.pidfd_open", "os.P_PIDFD", "signal.pidfd_send_signal",
             "socket.send_fds", "socket.recv_fds")
SEALING = ("os.MFD_CLOEXEC", "os.MFD_ALLOW_SEALING", "fcntl.F_ADD_SEALS", "fcntl.F_GET_SEALS",
           "fcntl.F_SEAL_WRITE", "fcntl.F_SEAL_GROW", "fcntl.F_SEAL_SHRINK", "fcntl.F_SEAL_SEAL")

# Runs a command and tells whether a descendant is left when it has ended. It adopts them
# all, which needs none of the names above. What is left ends by itself within a minute,
# and this process waits for that, so nothing outlives it.
WITNESS = r'''
import ctypes, json, os, subprocess, sys
if ctypes.CDLL(None).prctl(36, 1, 0, 0, 0):  # PR_SET_CHILD_SUBREAPER
    sys.exit("orphans cannot be adopted")
result = subprocess.run(sys.argv[1:], capture_output=True, text=True)
left = False
try:
    while os.waitpid(-1, os.WNOHANG)[0]:
        pass
    left = True
    while True:
        os.waitpid(-1, 0)
except ChildProcessError:
    print(json.dumps({"status": result.returncode, "output": result.stdout + result.stderr, "left": left}))
'''


class Platform(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="secrets-003-")
        self.addCleanup(scratch.cleanup)
        self.scratch = Path(scratch.name)
        self.made = 0

    def python(self, *missing, path=os.defpath):
        self.made += 1
        return platform_double.python(self.scratch / f"python-{self.made}", missing, str(path))

    def witness(self, *command):
        result = subprocess.run([sys.executable, "-B", "-c", WITNESS, *map(str, command)],
                                env=ENV, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stderr)
        found = json.loads(result.stdout)
        for verdict in VERDICTS:
            self.assertNotIn(verdict, found["output"])
        return found


class Offline(Platform):
    NATIVE = unittest.defaultTestLoader.getTestCaseNames(test_persistence.Supervision)

    def passes(self, found, skipped):
        self.assertEqual((found["status"], found["left"]), (0, False), found["output"])
        count = re.search(r"passed, \d+ run, (\d+) skipped$|^OK(?: \(skipped=(\d+)\))?$", found["output"], re.M)
        self.assertEqual(int(count[1] or count[2] or 0), skipped, found["output"])

    def test_the_double(self):
        """It hides what it should, also from the programs that its Python starts."""
        script = ("import subprocess, sys; sys.path.insert(0, sys.argv[1]); import qualification, supervision\n"
                  "print(supervision.lacking(), qualification.lacking(), flush=True)\n"
                  "if sys.argv[2:]: subprocess.run([sys.executable, '-B', '-c', sys.argv[2], sys.argv[1]], env={})")
        for name in OWNERSHIP + SEALING:
            lines = self.witness(self.python(name), "-B", "-c", script, HERE, script)["output"].splitlines()
            self.assertEqual((len(lines), lines[0]), (2, lines[1]))
            self.assertIn(repr(name), lines[0])
        if not supervision.lacking():  # Control: it hides nothing else.
            self.assertEqual(self.witness(self.python(), "-B", "-c", script, HERE)["output"], "[] []\n")

    def test_the_offline_tests_pass_and_leave_nothing(self):
        """Without the list of children alone, and without everything that is optional."""
        programs = self.scratch / "programs"
        programs.mkdir()
        (programs / "git").symlink_to(shutil.which("git", path=os.defpath))
        for python, reason in ((self.python(CHILDREN), CHILDREN),
                               (self.python(*OWNERSHIP, *SEALING, path=programs), "os.pidfd_open")):
            for name, skipped in (("test_persistence.py", len(self.NATIVE)), ("test_safety.py", int(os.geteuid() == 0))):
                with self.subTest(name, reason=reason):
                    found = self.witness(python, "-B", HERE / name)
                    self.passes(found, skipped)
                    if name == "test_persistence.py":
                        lines = [line for line in found["output"].splitlines() if "... skipped" in line]
                        self.assertEqual(len(lines), len(self.NATIVE))
                        for line in lines:
                            self.assertRegex(line, "This system lacks .*" + re.escape(reason))

    def test_discovery(self):
        python = self.python(*OWNERSHIP, *SEALING)
        for name, skipped in (("test_persistence.py", len(self.NATIVE)), ("test_safety.py", int(os.geteuid() == 0)),
                              ("integration_*.py", 14), ("vault_double.py", 8)):
            with self.subTest(name):
                self.passes(self.witness(python, "-B", "-m", "unittest", "discover", "-s", HERE, "-p", name), skipped)


class Mandatory(Platform):
    """Runs a copy of the example in which a harmless script is the recorded release. The
    script and the program that makes namespaces leave a file when they are started."""

    def setUp(self):
        super().setUp()
        self.example = self.scratch / "deploy/examples/openbao"
        shutil.copytree(HERE, self.example, ignore=shutil.ignore_patterns("__pycache__"))
        self.programs, self.bao = self.scratch / "programs", self.scratch / "bao"
        self.programs.mkdir()
        for path in (self.bao, *(self.programs / name for name in ("openssl", "mount", "umount", "unshare"))):
            path.write_text(f"#!/bin/sh\n: > '{self.scratch}/started-{path.name}'\nexit 1\n")
            path.chmod(0o700)
        record = self.example / "openbao-release.json"
        release = json.loads(record.read_text())
        release["binary_sha256"] = hashlib.sha256(self.bao.read_bytes()).hexdigest()
        record.write_text(json.dumps(release))

    def refuses(self, script, message, *missing, started=()):
        found = self.witness("/usr/bin/env", f"OPENBAO_BIN={self.bao}", self.python(*missing, path=self.programs),
                             "-B", self.example / script, "pinned")
        self.assertEqual((found["status"], found["left"]), (1, False), found["output"])
        self.assertRegex(found["output"], "^OpenBao .* qualification .*: NOT RUN, " + message)
        files = list(self.scratch.glob("started-*"))
        self.assertEqual([path.name for path in files], ["started-" + name for name in started])
        for path in files:
            path.unlink()

    def test_without_sealing(self):
        for name in ("os.memfd_create", *SEALING):
            for script in (DEV, PERSISTENT):
                with self.subTest(name, script=script):
                    self.refuses(script, "this Python cannot seal .* It lacks " + re.escape(name), name)

    def test_without_ownership(self):
        for name in OWNERSHIP:
            with self.subTest(name):
                self.refuses(PERSISTENT, "processes cannot be owned here. .*" + re.escape(name), name)

    def test_without_programs(self):
        (self.programs / "openssl").unlink()
        self.refuses(PERSISTENT, "these programs are missing: openssl")

    def test_without_namespaces(self):
        message = "private namespaces are unavailable"
        self.refuses(DEV, message, started=["unshare"])
        if supervision.lacking():  # This is checked first. test_persistence.py covers the rest.
            self.refuses(PERSISTENT, "processes cannot be owned here")
        else:
            self.refuses(PERSISTENT, message, started=["unshare"])
        (self.programs / "unshare").unlink()
        self.refuses(DEV, message)


if __name__ == "__main__":
    main("PLATFORMS (simulated systems that lack something)")
