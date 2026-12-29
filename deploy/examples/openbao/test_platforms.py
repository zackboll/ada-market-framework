# SPDX-License-Identifier: Apache-2.0
"""The offline tests and the mandatory checks on systems that lack something.

platform_double.py makes a Python without the given names, `/proc` entry or programs. The
unchanged files run in it as separate processes. The offline tests have to pass there,
skip only what needs real supervision, and leave no process. The mandatory checks have to
refuse and to print no verdict. No OpenBao is needed or started.

Whether a process is left can be told only where the kernel lets a process adopt orphans.
Elsewhere everything else is still checked, and the test ends as skipped and says so.

`os.memfd_create` is not optional: every file here holds its output in it until the output
has been checked.
"""

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import platform_double
import supervision
from synthetic import ENV, HERE, main
import test_persistence
from test_safety import Opens

VERDICTS = ("ACTUAL_OPENBAO_QUALIFIED", "ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED", "ACTUAL_OPENBAO_SYSTEMD_QUALIFIED",
            "ACTUAL_OPENBAO_NETWORK_QUALIFIED")
DEV, PERSISTENT = "integration_openbao.py", "integration_persistence.py"
CHILDREN = "/proc/self/task/*/children"
ADOPTION, QUESTION = "prctl(PR_SET_CHILD_SUBREAPER)", "prctl(PR_GET_CHILD_SUBREAPER)"
OWNERSHIP = (CHILDREN, "os.waitid", "os.pidfd_open", "os.P_PIDFD", "signal.pidfd_send_signal",
             "socket.send_fds", "socket.recv_fds", *platform_double.REQUESTS)
SEALING = ("os.MFD_CLOEXEC", "os.MFD_ALLOW_SEALING", "fcntl.F_ADD_SEALS", "fcntl.F_GET_SEALS",
           "fcntl.F_SEAL_WRITE", "fcntl.F_SEAL_GROW", "fcntl.F_SEAL_SHRINK", "fcntl.F_SEAL_SEAL")

# What the mandatory checks read before they refuse.
FIXTURE = ("integration_openbao.py", "integration_persistence.py", "isolation.py", "qualification.py",
           "provisioning.py", "supervision.py", "synthetic.py", "test_provisioning.py", "openbao-release.json")

# Runs a command and tells whether a descendant outlived it, or null if that cannot be told.
# It adopts them all, which needs only ADOPTION. Whatever it still has to wait for after the
# command has ended counts as left, even if it has ended by then, too: nobody could tell
# whether it was first. So no time matters, and a command has to wait for its own children.
# The output is in memory: a pipe would stay open until the last descendant ended.
# What is left ends by itself, and this process waits for that, so nothing outlives it.
WITNESS = r'''
import ctypes, json, os, subprocess, sys
adopts = not ctypes.CDLL(None).prctl(36, 1, 0, 0, 0)  # PR_SET_CHILD_SUBREAPER
streams = os.memfd_create("stdout"), os.memfd_create("stderr")
process = subprocess.Popen(sys.argv[1:], stdin=subprocess.DEVNULL, stdout=streams[0], stderr=streams[1])
left = False
while True:
    number, status = os.waitpid(-1, 0)
    if number == process.pid:
        break
    number, status = os.waitpid(process.pid, os.WNOHANG)
    if number:  # Both have ended.
        left = True
        break
try:
    while True:
        os.waitpid(-1, 0)
        left = True
except ChildProcessError:
    pass
output = b""
for stream in streams:
    os.lseek(stream, 0, os.SEEK_SET)
    with os.fdopen(stream, "rb") as file:
        output += file.read()
print(json.dumps({"status": os.waitstatus_to_exitcode(status), "output": output.decode(errors="replace"),
                  "left": left if adopts else None}))
'''

# Leaves a descendant that is alive when this process ends, and that ends by itself as soon
# as a process handle has told it so. It keeps the output streams that the first argument
# names. If `detached`, it is an orphan in a session of its own from the start.
LEAVES = r'''
import ctypes, os, select, sys, time
kept, detached = sys.argv[1], sys.argv[2] == "detached"
ready, tell = os.pipe()
ending = os.getpid()
if not os.fork():
    if detached:
        os.setsid()
        if os.fork():
            os._exit(0)
    for stream in (1, 2):
        if str(stream) not in kept:
            os.dup2(os.open(os.devnull, os.O_WRONLY), stream)
    handle = ctypes.CDLL(None).syscall(434, ending, 0)  # pidfd_open, also where Python lacks it.
    os.write(tell, b"x")
    if handle < 0:
        time.sleep(5)  # The kernel has no handles. The other process ends at once.
    else:
        select.select([handle], [], [])
    for stream in (1, 2):
        os.write(stream, b"late\n")
    os._exit(0)
if detached:
    os.wait()
os.read(ready, 1)
sys.exit(3)
'''


def copied(source, target):
    """Copies the files in FIXTURE. Nothing else in the directory is opened or listed: it
    may hold private files. Raises OSError if one of them is not a regular file, which the
    opened file itself has to show. A symlink is not followed."""
    directory = os.open(source, os.O_RDONLY | os.O_DIRECTORY)
    try:
        for name in FIXTURE:
            # A FIFO without a writer would block.
            descriptor = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
            try:
                if not stat.S_ISREG(os.fstat(descriptor).st_mode):
                    raise OSError(name + " is not a regular file")
                with open(descriptor, "rb", closefd=False) as file:
                    (target / name).write_bytes(file.read())
            finally:
                os.close(descriptor)
    finally:
        os.close(directory)


def named(name):
    """What `lacking` names if this is taken away here. Without the question about orphans
    it does not try the change, which it could not undo."""
    return QUESTION if name == ADOPTION and QUESTION in supervision.lacking() else name


class Platform(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="secrets-003-")
        self.addCleanup(scratch.cleanup)
        self.scratch = Path(scratch.name)
        self.made = 0
        self.unknown = False

    def tearDown(self):
        if self.unknown:
            self.skipTest("everything else passed, but whether a process is left was not checked. "
                          "This system lacks " + ADOPTION)

    def python(self, *missing, path=os.defpath):
        self.made += 1
        return platform_double.python(self.scratch / f"python-{self.made}", missing, str(path))

    def witness(self, *command, by=sys.executable):
        result = subprocess.run([by, "-B", "-c", WITNESS, *map(str, command)],
                                env=ENV, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stderr)
        found = json.loads(result.stdout)
        for verdict in VERDICTS:
            self.assertNotIn(verdict, found["output"])
        return found

    def ended(self, found, status):
        """Requires this exit status and that nothing is left, as far as that is known."""
        self.assertEqual(found["status"], status, found["output"])
        self.assertIn(found["left"], (False, None), found["output"])
        self.unknown |= found["left"] is None


class Witness(Platform):
    """Controls for the witness itself."""

    def adopts(self):
        if self.witness("true")["left"] is None:
            self.skipTest("orphans cannot be adopted here. This system lacks " + ADOPTION)

    def test_nothing_is_left(self):
        self.adopts()
        script = ("import subprocess, sys; subprocess.run(['echo', 'child'])\n"
                  "print('output'); print('error', file=sys.stderr); sys.exit(3)")
        self.assertEqual(self.witness(sys.executable, "-c", script),
                         {"status": 3, "output": "child\noutput\nerror\n", "left": False})
        self.assertEqual(self.witness("sh", "-c", "kill -9 $$"), {"status": -9, "output": "", "left": False})

    def test_a_descendant_is_noticed(self):
        """Whichever output streams it has. What it writes later is still in the output."""
        self.adopts()
        for how in ("attached", "detached"):
            for kept in ("1", "2", "12", "none"):
                with self.subTest(how, kept=kept):
                    late = "late\n" * (0 if kept == "none" else len(kept))
                    self.assertEqual(self.witness(sys.executable, "-c", LEAVES, kept, how),
                                     {"status": 3, "output": late, "left": True})
        self.assertRaises(AssertionError, self.ended, {"status": 0, "output": "", "left": True}, 0)

    def test_without_adoption(self):
        """The command still runs, but nothing is claimed about descendants."""
        python = self.python(ADOPTION)
        self.assertEqual(self.witness("sh", "-c", "echo output; exit 3", by=python),
                         {"status": 3, "output": "output\n", "left": None})
        script = ("import sys, unittest; sys.path.insert(0, sys.argv.pop(1))\n"
                  "unittest.main('test_platforms', argv=sys.argv, verbosity=2)")
        for test, reason in (("Mandatory.test_without_programs", "everything else passed, but whether a process"),
                             ("Witness.test_a_descendant_is_noticed", "orphans cannot be adopted here")):
            found = self.witness(python, "-B", "-c", script, HERE, test)
            self.assertEqual(found["status"], 0, found["output"])
            self.assertRegex(found["output"], f"skipped .{reason}.* This system lacks " + re.escape(ADOPTION))
            self.assertIn("OK (skipped=1)", found["output"])


class Offline(Platform):
    NATIVE = unittest.defaultTestLoader.getTestCaseNames(test_persistence.Supervision)

    def passes(self, found, skipped):
        self.ended(found, 0)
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
            self.assertIn(repr(named(name)), lines[0])
        if not supervision.lacking():  # Control: it hides nothing else.
            self.assertEqual(self.witness(self.python(), "-B", "-c", script, HERE)["output"], "[] []\n")

    def test_the_offline_tests_pass_and_leave_nothing(self):
        """Without one part of ownership alone, and without everything that is optional."""
        programs = self.scratch / "programs"
        programs.mkdir()
        (programs / "git").symlink_to(shutil.which("git", path=os.defpath))
        for python, reason in ((self.python(CHILDREN), CHILDREN), (self.python(ADOPTION), named(ADOPTION)),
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
                              ("integration_*.py", 43), ("vault_double.py", 8)):
            with self.subTest(name):
                self.passes(self.witness(python, "-B", "-m", "unittest", "discover", "-s", HERE, "-p", name), skipped)


class Mandatory(Platform):
    """Runs a copy of the example in which a harmless script is the recorded release. The
    script and the program that makes namespaces leave a file when they are started."""

    def setUp(self):
        super().setUp()
        self.example = self.scratch / "deploy/examples/openbao"
        self.example.mkdir(parents=True)
        copied(HERE, self.example)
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
        self.ended(found, 1)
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
                self.refuses(PERSISTENT, "processes cannot be owned here. .*" + re.escape(named(name)), name)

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


class Fixture(Platform):
    """What `Mandatory` may touch in a directory where a developer works. All files here are
    invented."""

    def setUp(self):
        super().setUp()
        self.source, self.target = self.scratch / "source", self.scratch / "target"
        self.outside = self.scratch / "outside"
        for path in (self.source, self.target, self.outside):
            path.mkdir()
        copied(HERE, self.source)
        (self.outside / "file").write_text("invented")

    def watch(self, *paths):
        opens = Opens(*paths)
        self.addCleanup(os.close, opens.descriptor)
        return opens

    def test_unrelated_files_are_never_opened(self):
        private = [self.source / name for name in (
            ".env", "local.db", "untracked.py", "openbao-release.json.bak", "private/.env", "__pycache__/x.pyc")]
        for path in private:
            path.parent.mkdir(exist_ok=True)
            path.write_text("invented")
        (self.source / "link").symlink_to(self.outside / "file")
        (self.source / "directory").symlink_to(self.outside)
        opens = self.watch(*private, self.source / "private", self.outside, self.outside / "file")
        case = Mandatory("test_without_programs")
        self.addCleanup(case.doCleanups)
        with mock.patch.object(sys.modules[__name__], "HERE", self.source):
            case.setUp()
            self.assertEqual(sorted(os.listdir(case.example)), sorted(FIXTURE))
            case.test_without_programs()
        self.assertFalse(opens.any())
        for path in (*private, self.source / "link"):  # Control: each open is noticed.
            path.read_text()
            self.assertTrue(opens.any(), path.name)
        # The release record was replaced in the copy only.
        self.assertEqual((self.source / "openbao-release.json").read_bytes(),
                         (HERE / "openbao-release.json").read_bytes())

    def test_only_regular_files_are_copied(self):
        opens = self.watch(self.outside, self.outside / "file")
        for name in (FIXTURE[0], FIXTURE[-1]):
            path = self.source / name
            content = path.read_bytes()
            for kind, make in (("symlink", lambda: path.symlink_to(self.outside / "file")),
                               ("dangling", lambda: path.symlink_to("nowhere")), ("directory", path.mkdir),
                               ("fifo", lambda: os.mkfifo(path)), ("missing", lambda: None)):
                with self.subTest(name, kind=kind):
                    path.unlink()
                    make()
                    try:
                        self.assertRaises(OSError, copied, self.source, self.target)
                        self.assertFalse((self.target / name).exists())
                    finally:  # A FIFO that stayed would block the next one.
                        if kind == "directory":
                            path.rmdir()
                        path.unlink(missing_ok=True)
                        path.write_bytes(content)
                        for file in self.target.iterdir():
                            file.unlink()
        self.assertFalse(opens.any())
        copied(self.source, self.target)  # Control: they are regular files again.
        self.assertEqual(sorted(os.listdir(self.target)), sorted(FIXTURE))


if __name__ == "__main__":
    main("PLATFORMS (simulated systems that lack something)")
