# SPDX-License-Identifier: Apache-2.0
"""Offline evidence about the persistence check: what it refuses to run or to report.

No OpenBao is needed or started. Stand-in children play the isolated run, and
vault_double.py plays the server.

Only the tests in `Supervision` start processes that outlive their parent. They need a
system on which this process can own them, and elsewhere they are skipped with the name of
what is missing. All others give the same answer everywhere; test_platforms.py checks that.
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
from platform_double import ABSENT, SEALS, changed, seals_named
import qualification
import supervision
from synthetic import ENV, HERE, MARKERS, ROOT, main, run
from test_safety import Opens
import vault_double

VERDICT = "ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED"
SCRIPTS = ("integration_openbao.py", "integration_persistence.py")
REQUIRED = ["a", "b"]
LACKING = ", ".join(supervision.lacking())  # For owning processes, on this machine.
HANDLES = supervision.handles  # The real one, also where a test replaces it.

# A stand-in for the isolated run. The last arguments are its mode and what it reports
# as its server: a process that `runs`, one that has `ended`, or `none`.
CHILD = r'''
import ctypes, os, signal, subprocess, sys, time
sys.path.insert(0, sys.argv[1])
import supervision
def dies_with_us():
    # Stands in for the namespace, whose end ends the server.
    ctypes.CDLL(None).prctl(1, signal.SIGKILL)  # PR_SET_PDEATHSIG
def linger(**options):
    return subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"], start_new_session=True, **options)
def detach():
    # Orphaned, in a session of its own, and with nothing of the run in its environment.
    subprocess.run([sys.executable, "-c", "import subprocess; subprocess.Popen(['sleep', '60'], "
                    "start_new_session=True, env={})"], env={"PATH": os.defpath}, check=True)
def litter():
    open(os.path.join(sys.argv[2], "x-" + os.environ[supervision.RUN]), "w").close()
send = supervision.attach()
if sys.argv[3] == "interrupted":
    BEFORE
    server = None if sys.argv[4] == "none" else subprocess.Popen(
        ["sleep", "60" if sys.argv[4] == "runs" else "0"], preexec_fn=dies_with_us)
    if sys.argv[4] == "ended":
        os.waitid(os.P_PID, server.pid, os.WEXITED | os.WNOWAIT)
    send(supervision.READY, server=server and server.pid)
    time.sleep(60)
FINAL
'''

# Runs a script as the isolated child, with namespaces, network and launches intercepted.
ISOLATED = r'''
import fcntl, hashlib, json, os, runpy, socket, subprocess, sys
from pathlib import Path
here, scratch, content, *words = sys.argv[1:]
sys.path.insert(0, here)
import isolation, platform_double, qualification, supervision, synthetic
platform_double.name_seals()  # This build may lack them; the kernel seals all the same.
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
        # Everything is there, whatever this machine has. Each test takes one thing away.
        self.enterContext(mock.patch.object(qualification.shutil, "which", return_value="/synthetic"))
        self.enterContext(mock.patch.object(supervision, "lacking", return_value=[]))
        self.enterContext(seals_named())

    def ends(self, name, *words):
        """Runs a script and returns its message. Nothing may be sealed or started."""
        with mock.patch.object(sys, "argv", [name, *words]), \
                mock.patch.dict(os.environ, OPENBAO_BIN=sys.executable), \
                mock.patch.object(qualification, "pinned", return_value=True), \
                mock.patch.object(isolation, "launch") as launch, mock.patch.object(isolation, "command") as command, \
                mock.patch.object(supervision, "Child") as child, \
                mock.patch.object(qualification, "main") as tests, self.assertRaises(SystemExit) as end:
            runpy.run_path(str(HERE / name), run_name="__main__")
        for call in (launch, command, child, tests):
            call.assert_not_called()
        self.assertNotIn(VERDICT, str(end.exception.code))
        return str(end.exception.code)

    def test_python_without_sealing_is_named(self):
        self.enterContext(changed(os, memfd_create=mock.Mock()))
        self.assertEqual(qualification.lacking(), [])
        names = [(os, "memfd_create"), *((module, name) for module in SEALS for name in SEALS[module])]
        self.assertEqual(len(names), 9)
        for module, name in names:
            with self.subTest(name), changed(module, **{name: ABSENT}):
                for script in SCRIPTS:
                    for words in ((), ("pinned",)):
                        self.assertRegex(self.ends(script, *words), "NOT RUN, this Python cannot seal .* It lacks "
                                         + re.escape(f"{module.__name__}.{name}. "))
                    with mock.patch.object(qualification, "isolated", return_value=True), \
                            mock.patch.object(qualification, "sealed") as sealed:
                        self.assertIn("cannot seal", self.ends(script, "isolated", "pinned"))
                    sealed.assert_not_called()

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

    def test_processes_that_cannot_be_owned(self):
        with mock.patch.object(supervision, "lacking", return_value=["os.waitid"]):
            for words in ((), ("pinned",)):
                self.assertRegex(self.ends(SCRIPTS[1], *words), "NOT RUN, processes cannot be owned .* os.waitid$")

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
                mock.patch.object(qualification, "lacking", return_value=[]), \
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


class Machine:
    """Plays the kernel and the runs for supervision.py, whose decisions stay real.
    `leaves` is what the run in the given mode leaves; without `ends` the cleanup fails.
    `adopts` is whether this process adopted orphans before, and the kernel refuses to set
    that to a value in `denied`."""

    def __init__(self, status=0, passed=REQUIRED, ready=(supervision.READY,), serves=True, leaves=(),
                 mode="complete", ending=None, ends=True, namespaces=True, adopts=False, denied=()):
        self.status, self.reports = status, {"complete": list(passed), "interrupted": list(ready)}
        self.serves, self.leaves, self.mode, self.ending = serves, leaves, mode, ending
        self.ends, self.namespaces, self.adopts, self.denied = ends, namespaces, adopts, denied
        self.present, self.started, self.adopted = set(), [], []

    def command(self, mode="complete"):
        return mode if self.namespaces else None

    def adopt(self, enabled):
        self.adopted.append(enabled)
        if enabled in self.denied:
            raise PermissionError

    def child(self, mode, env):
        self.started.append(mode)
        self.present = {"processes"}

        def ended(how):
            left = mode == self.mode and self.ending in (None, how)
            self.present = set(self.leaves) if left else set()
            return self.status

        def close():
            if not self.ends:
                raise supervision.NotEnded("not ended")
            self.present = set()
        child = mock.Mock(close=close, abandon=lambda: ended("abandoned"))
        child.process.kill, child.process.wait = lambda: ended("killed"), lambda: ended("complete")
        child.report = lambda patience=0: self.reports[mode]
        child.serving.return_value = self.serves
        return child

    def supervise(self, required=REQUIRED):
        """Returns the parent's result and whether it gave the verdict."""
        output = io.StringIO()
        with mock.patch.multiple(
                supervision, lacking=lambda: [], adopting=lambda: self.adopts, adopt=self.adopt,
                Child=self.child, GRACE=0,
                remaining=lambda process=None: "processes" in self.present,
                files=lambda run: [run] * ("files" in self.present)), contextlib.redirect_stdout(output):
            result = supervision.supervise("TITLE", self.command, ENV, required, "VERDICT")
        return result, "VERDICT" in output.getvalue()


class Decisions(unittest.TestCase):
    """What the parent makes of a run, on every system: no process is started."""

    def test_complete_run(self):
        for passed in (REQUIRED, [*REQUIRED, "c"]):
            machine = Machine(passed=passed)
            self.assertEqual(machine.supervise(), (0, True))
            self.assertEqual(machine.started, ["interrupted", "interrupted", "complete"])
            self.assertEqual(machine.adopted, [True, False])
        self.assertEqual(Machine().supervise(required=None), (0, False))

    def test_incomplete_or_failed_run(self):
        for plan in ({"passed": []}, {"passed": ["a"]}, {"passed": ["a", "other"]}, {"passed": ["ab"]},
                     {"status": 1}, {"status": -9}):
            result, verdict = Machine(**plan).supervise()
            self.assertEqual((bool(result), verdict), (True, False), plan)
        result, verdict = Machine().supervise(required=[])
        self.assertEqual((bool(result), verdict), (True, False))

    def test_leftovers(self):
        for leaves in (("processes",), ("files",), ("processes", "files")):
            text = " and ".join(leaves)
            self.assertEqual(Machine(leaves=leaves).supervise(), ("TITLE: FAILED, the run left " + text, False))
            for ending in ("killed", "abandoned"):
                machine = Machine(leaves=leaves, mode="interrupted", ending=ending)
                self.assertEqual(machine.supervise(), (f"TITLE: FAILED, a run that was {ending} left {text}", False))
                self.assertNotIn("complete", machine.started)

    def test_a_failed_cleanup_is_reported(self):
        machine = Machine(ends=False)
        self.assertEqual(machine.supervise(), ("TITLE: FAILED, not ended", False))
        self.assertEqual(machine.adopted, [True, False])
        with mock.patch.multiple(supervision, remaining=lambda process=None: True, children=list, GRACE=0):
            self.assertRaisesRegex(supervision.NotEnded, "could not end every process", supervision.end)

    def test_the_setting_for_orphans(self):
        """It is refused, kept, or cannot be restored, which leaves no verdict."""
        machine = Machine(denied=(True,))
        self.assertEqual(machine.supervise(), (
            "TITLE: NOT RUN, processes cannot be owned here. The kernel refused prctl(PR_SET_CHILD_SUBREAPER)", False))
        self.assertEqual((machine.started, machine.adopted), ([], [True]))
        machine = Machine(adopts=True)
        self.assertEqual((machine.supervise(), machine.adopted), ((0, True), [True, True]))
        failure = "TITLE: FAILED, the setting for orphaned processes could not be restored"
        for required in (REQUIRED, None):
            self.assertEqual(Machine(denied=(False,)).supervise(required), (failure, False))
        for plan, result in (({"ends": False}, "TITLE: FAILED, not ended"), ({"status": 1}, 1)):
            self.assertEqual(Machine(denied=(False,), **plan).supervise(), (result, False))  # The first fault.

    def test_an_interruption_needs_a_running_server(self):
        for plan in ({"ready": ()}, {"ready": ("other",)}, {"serves": False}):
            machine = Machine(**plan)
            self.assertEqual(machine.supervise(), ("TITLE: FAILED, the run to interrupt did not start", False))
            self.assertEqual(machine.started, ["interrupted"])

    def test_unavailable_namespaces(self):
        machine = Machine(namespaces=False)
        self.assertEqual(machine.supervise(), ("TITLE: NOT RUN, private namespaces are unavailable", False))
        self.assertEqual((machine.started, machine.adopted), ([], [True, False]))

    def test_other_children(self):
        machine = Machine()
        machine.present = {"processes"}
        self.assertEqual(machine.supervise(), ("TITLE: NOT RUN, this process already has children of its own", False))
        self.assertEqual((machine.started, machine.adopted), ([], []))


class Kernel:
    """Plays the C library with the kernel's setting for orphans, and nothing else of it. A
    request in `denied` fails, given as its number or as the number and the value to set.
    With `ignores`, setting it succeeds but has no effect."""

    def __init__(self, enabled, denied=(), ignores=False):
        self.enabled, self.denied, self.ignores = enabled, denied, ignores

    def prctl(self, option, argument, *rest):
        if option in self.denied or (option, getattr(argument, "value", None)) in self.denied:
            return -1
        if option == supervision.PR_GET_CHILD_SUBREAPER:
            argument._obj.value = self.enabled
        elif not self.ignores:
            self.enabled = bool(argument.value)
        return 0


class Ownership(unittest.TestCase):
    """What this process needs before it starts a run. No process is started here, except
    one that ends by itself."""

    NAMES = {os: ("waitid", "pidfd_open", "P_PIDFD"), signal: ("pidfd_send_signal",),
             supervision.socket: ("send_fds", "recv_fds")}
    GET, SET = supervision.PR_GET_CHILD_SUBREAPER, supervision.PR_SET_CHILD_SUBREAPER

    @contextlib.contextmanager
    def system(self, kernel=None, **answers):
        """Has all names, and the given answers of the kernel or else good ones."""
        self.kernel = kernel or Kernel(True)
        with contextlib.ExitStack() as stack:
            for module, names in self.NAMES.items():
                stack.enter_context(changed(module, **{name: mock.Mock() for name in names}))
            os.waitid.side_effect = ChildProcessError  # There is no child, so nothing waits for one.
            stack.enter_context(mock.patch.object(supervision.ctypes, "CDLL", return_value=self.kernel))
            stack.enter_context(mock.patch.multiple(supervision, **{
                name: lambda answer=answer: answer
                for name, answer in {"listed": True, "handles": True, **answers}.items()}))
            yield

    def refuses(self, *missing):
        """Requires that exactly this is named, that nothing starts, by any way, and that
        the setting for orphans stays."""
        before = self.kernel.enabled
        self.assertEqual(supervision.lacking(), list(missing))
        self.assertEqual(self.kernel.enabled, before)
        command = mock.Mock()
        with mock.patch.object(supervision.subprocess, "Popen") as start:
            self.assertEqual(supervision.supervise("TITLE", command, ENV, REQUIRED, "VERDICT"),
                             "TITLE: NOT RUN, processes cannot be owned here. This system lacks " + ", ".join(missing))
            command.assert_not_called()
            for part in (supervision.interrupt, supervision.complete):
                arguments = "TITLE", mock.Mock(return_value=["unused"]), {**ENV, supervision.RUN: "unused"}
                self.assertRaisesRegex(RuntimeError, "could not be owned", part, *arguments,
                                       *((REQUIRED,) if part is supervision.complete else ()))
        start.assert_not_called()
        self.assertEqual(self.kernel.enabled, before)

    def test_each_missing_name(self):
        with self.system():
            self.assertEqual(supervision.lacking(), [])
        for module, names in self.NAMES.items():
            for name in names:
                with self.subTest(name), self.system(), changed(module, **{name: ABSENT}):
                    self.refuses(f"{module.__name__}.{name}")

    def test_each_missing_answer_of_the_kernel(self):
        for answer, name in (({"listed": False}, "/proc/self/task/*/children"),
                             ({"handles": False}, "process handles in the kernel")):
            with self.subTest(name), self.system(**answer):
                self.refuses(name)

    def test_adoption_that_is_unavailable(self):
        for enabled in (False, True):
            for name, options in (("GET", {"denied": (self.GET,)}), ("GET", {"denied": (self.GET, self.SET)}),
                                  ("SET", {"denied": (self.SET,)}), ("SET", {"denied": ((self.SET, 1),)})):
                with self.subTest(name, enabled=enabled, **options), self.system(Kernel(enabled, **options)):
                    self.refuses(f"prctl(PR_{name}_CHILD_SUBREAPER)")
        with self.system(Kernel(False, ignores=True)):
            self.refuses("prctl(PR_SET_CHILD_SUBREAPER)")
        with self.system(Kernel(False, denied=((self.SET, 0),))):  # It could not be undone.
            self.assertEqual(supervision.lacking(), ["prctl(PR_SET_CHILD_SUBREAPER)"])
        with self.system(mock.Mock(spec=["enabled"])):  # A C library without prctl.
            self.refuses("prctl(PR_GET_CHILD_SUBREAPER)")

    def test_adoption_that_is_available(self):
        """The probe leaves the setting as it was, and never turns it off meanwhile."""
        for enabled in (False, True):
            kernel = Kernel(enabled)
            with self.system(kernel), mock.patch.object(supervision, "adopt", side_effect=supervision.adopt) as adopt:
                self.assertEqual(supervision.lacking(), [])
            self.assertEqual(kernel.enabled, enabled)
            self.assertEqual([call.args for call in adopt.call_args_list], [(True,), (enabled,)])

    def test_nothing_starts_before_orphans_are_adopted(self):
        with self.system(Kernel(False)), mock.patch.object(supervision.subprocess, "Popen") as start:
            self.assertEqual(supervision.lacking(), [])
            self.assertRaisesRegex(RuntimeError, "could not be owned", supervision.Child, ["unused"], {})
        start.assert_not_called()

    def test_the_list_of_children(self):
        with tempfile.TemporaryDirectory(prefix="secrets-003-") as scratch:
            file = Path(scratch, "children")
            with mock.patch.object(supervision, "Path", return_value=file):
                self.assertFalse(supervision.listed())
                file.touch()
                self.assertTrue(supervision.listed())

    def test_process_handles(self):
        for refusal, answer in ((ChildProcessError, True), (OSError, False), (None, False)):
            with self.system(), mock.patch.object(os, "waitid", side_effect=refusal), \
                    mock.patch.object(os, "pidfd_open", side_effect=lambda number: os.open(os.devnull, os.O_RDONLY)):
                self.assertEqual(HANDLES(), answer)
        with self.system(), mock.patch.object(os, "pidfd_open", side_effect=PermissionError):
            self.assertFalse(HANDLES())

    @staticmethod
    def works():
        """Does with a child what the supervision does, without asking `lacking`. The child
        ends when its input does, so it cannot stay."""
        libc, child, before = supervision.ctypes.CDLL(None), None, supervision.ctypes.c_int()
        try:
            if libc.prctl(supervision.PR_GET_CHILD_SUBREAPER, supervision.ctypes.byref(before), 0, 0, 0):
                return False
            child = subprocess.Popen([sys.executable, "-c", "input()"], stdin=subprocess.PIPE, stderr=subprocess.DEVNULL)
            handle = os.pidfd_open(child.pid)
            try:
                os.waitid(os.P_PIDFD, handle, os.WEXITED | os.WNOHANG | os.WNOWAIT)
                signal.pidfd_send_signal(handle, 0)
            finally:
                os.close(handle)
            listed = Path(f"/proc/self/task/{supervision.threading.get_native_id()}/children").read_text().split()
            for enabled in (1, before.value):
                if libc.prctl(supervision.PR_SET_CHILD_SUBREAPER, enabled, 0, 0, 0):
                    return False
            return str(child.pid) in listed and all(hasattr(supervision.socket, n) for n in ("send_fds", "recv_fds"))
        except (AttributeError, OSError):
            return False
        finally:
            if child:
                child.communicate()

    def test_support_is_recognized(self):
        """So the tests with real processes are skipped only where they cannot work."""
        self.assertEqual(not supervision.lacking(), self.works())
        self.assertEqual(getattr(Supervision, "__unittest_skip__", False), not self.works())


WATCHED = []  # /proc and paths below /proc/<number> that this process opened or listed.


def watch(event, arguments):
    if event in ("open", "os.listdir", "os.scandir") and isinstance(arguments[0], (str, bytes)):
        path = os.fsdecode(arguments[0])
        if re.match(r"/proc(/\d+(/|$)|/?$)", path):
            WATCHED.append(path)


sys.addaudithook(watch)


@unittest.skipIf(LACKING, "processes cannot be owned here. This system lacks " + LACKING)
class Supervision(unittest.TestCase):
    """With real processes, some of which outlive their parent. Each test runs beside
    simulated unrelated processes, which have the run's name in their environment and
    `server` in their command line. They are files in a scratch directory that stands for
    /proc. Nobody may open or signal them, nor open anything of a process by its number in
    the real /proc."""

    NUMBERS = ("4194305", "4194306")  # Above the largest number that Linux gives.

    def setUp(self):
        self.name = supervision.secrets.token_hex(16)  # So that concurrent runs do not meet.
        self.simulate()
        scratch = tempfile.TemporaryDirectory(prefix="secrets-003-")
        self.addCleanup(scratch.cleanup)
        self.scratch = scratch.name
        patch = mock.patch.object(tempfile, "gettempdir", return_value=self.scratch)
        patch.start()
        self.addCleanup(patch.stop)
        self.assertFalse(supervision.remaining())
        self.addCleanup(supervision.adopt, supervision.adopting())
        supervision.adopt(True)  # For what a test starts itself.
        self.addCleanup(supervision.end)

    def simulate(self):
        processes = tempfile.TemporaryDirectory(prefix="secrets-003-")
        self.addCleanup(processes.cleanup)
        self.processes = Path(processes.name)
        paths = []
        for number in self.NUMBERS:
            (self.processes / number).mkdir()
            for name, content in (("environ", f"{supervision.RUN}={self.name}\0"), ("cmdline", "bao\0server\0")):
                paths.append(self.processes / number / name)
                paths[-1].write_text(content)
        self.opens = Opens(*paths)
        self.addCleanup(os.close, self.opens.descriptor)
        self.paths, self.signaled = paths, []

        def redirected(*parts):
            path = Path(*parts)
            if path.is_relative_to("/proc") and not path.is_relative_to("/proc/self"):
                return self.processes / path.relative_to("/proc")
            return path
        handle, kill = os.pidfd_open, os.kill

        def noted(real):
            def call(number, *arguments):
                if str(number) in self.NUMBERS:
                    self.signaled.append(number)
                return real(number, *arguments)
            return call
        for owner, name, new in ((supervision, "Path", redirected), (os, "pidfd_open", noted(handle)),
                                 (os, "kill", noted(kill)), (os, "killpg", noted(os.killpg))):
            patch = mock.patch.object(owner, name, new)
            patch.start()
            self.addCleanup(patch.stop)
        WATCHED.clear()

    @staticmethod
    def brief():
        """For runs that leave something. The others keep the time that a busy machine needs."""
        return mock.patch.object(supervision, "GRACE", 1)

    def supervise(self, final="send('a', 'b')", before="", required=REQUIRED, server="runs", whole=True):
        """Returns the parent's result, whether it gave the verdict, and its output.
        Unless `whole`, it omits the interrupted runs."""
        script = CHILD.replace("BEFORE", before or "pass").replace("FINAL", final)
        runs = []

        def command(*mode):
            runs.append(mode)
            return [sys.executable, "-B", "-c", script, str(HERE), self.scratch, *(mode or ("complete",)), server]
        output = io.StringIO()
        omitted = contextlib.nullcontext() if whole else mock.patch.object(supervision, "interrupt", return_value=None)
        with mock.patch.object(supervision.secrets, "token_hex", return_value=self.name):
            try:
                supervision.adopt(False)  # It has to do this itself.
                with contextlib.redirect_stdout(output), omitted:
                    result = supervision.supervise("TITLE", command, ENV, required, "VERDICT")
                self.assertIs(supervision.adopting(), False)  # And undo it.
            finally:
                supervision.adopt(True)
                for path in Path(self.scratch).iterdir():  # Left on purpose.
                    path.unlink()
        self.assertFalse(supervision.remaining())  # What it reports, it also ends.
        self.runs = runs
        return result, "VERDICT" in output.getvalue(), str(result) + output.getvalue()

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
        for what, left in (("linger()", "processes"), ("linger(env={})", "processes"), ("detach()", "processes"),
                           ("litter()", "files"), ("linger(); litter()", "processes and files")):
            with self.brief():
                result, verdict, _ = self.supervise(what + "; send('a', 'b')", whole=False)
            self.assertEqual((result, verdict), (f"TITLE: FAILED, the run left {left}", False))

    def test_leftovers_of_an_interrupted_run(self):
        for what, left in (("linger()", "processes"), ("detach()", "processes"), ("litter()", "files")):
            with self.brief():
                result, verdict, _ = self.supervise(before=what)
            self.assertEqual((result, verdict), (f"TITLE: FAILED, a run that was killed left {left}", False))
            self.assertEqual(self.runs, [("interrupted",)])  # The real run does not start.

    def test_an_interruption_needs_a_running_server(self):
        for options in ({"before": "sys.exit(1)"}, {"before": "send('other')"},
                        {"server": "none"}, {"server": "ended"}):
            result, verdict, _ = self.supervise(**options)
            self.assertEqual((result, verdict), ("TITLE: FAILED, the run to interrupt did not start", False))

    def test_exploration_has_no_verdict(self):
        self.assertEqual(self.supervise(required=None)[:2], (0, False))
        with self.brief():
            result, verdict, _ = self.supervise("litter()", required=None, whole=False)
        self.assertEqual((bool(result), verdict), (True, False))

    def test_unavailable_namespaces(self):
        self.assertEqual(supervision.supervise("TITLE", lambda *mode: None, {}, REQUIRED, "VERDICT"),
                         "TITLE: NOT RUN, private namespaces are unavailable")

    def test_a_run_ends_with_its_parent(self):
        """The parent is killed, so it can do nothing for its child."""
        parent = ("import os, sys; sys.path.insert(0, sys.argv[1]); import supervision; supervision.adopt(True)\n"
                  "child = supervision.Child([sys.executable, '-B', '-c', sys.argv[3], *sys.argv[1:3],"
                  " 'interrupted', 'runs'], dict(os.environ))\n"
                  "assert child.report(supervision.PATIENCE) == [supervision.READY]\n"
                  "print('ready', flush=True); sys.stdin.read()")
        script = CHILD.replace("BEFORE", "pass").replace("FINAL", "pass")
        with subprocess.Popen([sys.executable, "-B", "-c", parent, str(HERE), self.scratch, script],
                              env={**ENV, supervision.RUN: self.name}, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE) as process:
            self.assertEqual(process.stdout.readline(), b"ready\n")
            with self.brief():
                self.assertEqual(supervision.leftovers(self.name, process), ["processes"])
            process.kill()
        # The run is now a child of this process, if it still exists.
        self.assertEqual(supervision.leftovers(self.name), [])

    def test_another_child_prevents_a_verdict(self):
        with subprocess.Popen(["sleep", "60"], env=ENV) as process:
            result, verdict, _ = self.supervise_with_other_child()
            process.kill()
        self.assertEqual((result, verdict), ("TITLE: NOT RUN, this process already has children of its own", False))

    def supervise_with_other_child(self):
        command, output = mock.Mock(), io.StringIO()
        with contextlib.redirect_stdout(output):
            result = supervision.supervise("TITLE", command, ENV, REQUIRED, "VERDICT")
        command.assert_not_called()
        return result, "VERDICT" in output.getvalue(), output.getvalue()

    def tearDown(self):
        self.assertFalse(self.opens.any())
        self.assertEqual((self.signaled, WATCHED), ([], []))

    def test_control(self):
        """An open of a simulated process and of a real /proc/<number> are both noticed."""
        supervision.Path("/proc", self.NUMBERS[0], "environ").read_bytes()
        self.assertTrue(self.opens.any())
        Path(f"/proc/{os.getpid()}/stat").read_bytes()  # This process itself.
        os.listdir(b"/proc")
        self.assertEqual(WATCHED, [f"/proc/{os.getpid()}/stat", "/proc"])
        WATCHED.clear()
        self.assertRaises(ProcessLookupError, os.kill, int(self.NUMBERS[0]), 0)
        self.assertEqual(self.signaled, [int(self.NUMBERS[0])])
        self.signaled.clear()

    def test_a_number_is_not_enough(self):
        """A process that is not our child survives, even if its number is taken for one."""
        parent = ("import subprocess, sys; p = subprocess.Popen(['sleep', '60']); print(p.pid, flush=True)\n"
                  "sys.stdin.read(); p.kill(); p.wait()")
        with subprocess.Popen([sys.executable, "-c", parent], env=ENV, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE) as process:
            number = int(process.stdout.readline())
            other = os.pidfd_open(number)
            self.addCleanup(os.close, other)
            with mock.patch.object(supervision, "children", return_value=[number]) as children, \
                    mock.patch.object(signal, "pidfd_send_signal") as send, self.brief():
                self.assertRaises(supervision.NotEnded, supervision.end, process)
            children.assert_called()
            send.assert_not_called()
            self.assertEqual(supervision.select.select([other], [], [], 0)[0], [])  # It still runs.
            self.assertIn(process.pid, supervision.children())  # Control: this one is ours.


class Scenarios(unittest.TestCase):
    """Runs unchanged scenarios against a double of the server that loses or leaks
    something. Each fault alone has to fail the scenario."""

    def fails(self, scenario, fault, message=""):
        case, failure = vault_double.outcome(scenario, fault)
        self.assertIsNotNone(failure)
        self.assertIn(message, failure)
        self.assertNotIn("the double does not know", failure)
        return case

    def test_without_a_fault(self):
        for scenario in ("test_audit", "test_killed_server_recovers", "test_restore_in_place"):
            self.assertIsNone(vault_double.outcome(scenario)[1], scenario)

    def test_the_double_runs_only_with_its_interceptions(self):
        result = unittest.TestResult()
        with mock.patch.object(vault_double.Double, "setUp") as prepared:
            unittest.defaultTestLoader.loadTestsFromModule(vault_double).run(result)
        prepared.assert_not_called()
        self.assertEqual(len(result.skipped), len(persistence.SCENARIOS))

    def test_every_audit_file_is_inspected(self):
        """The server writes a value, or opens a file to others, as the last thing before
        it ends. The third stop is the last one before the mount hides the older files,
        and the fourth is the last one on the mount."""
        for stop, name in ((3, "audit.1"), (3, "audit.log"), (3, "moved.log"), (4, "audit.log")):
            def marked(event, case):
                if (event, case.events[event]) == ("stop", stop):
                    with open(case.audit.parent / name, "a", encoding="ascii") as file:
                        file.write(MARKERS[0])

            def shared(event, case):
                if (event, case.events[event]) == ("stop", stop):
                    (case.audit.parent / name).chmod(0o644)
            with self.subTest(stop=stop, name=name):
                case = self.fails("test_audit", marked, "a value is in " + name)
                self.assertEqual((case.events["stop"], case.hidden), (stop, {}))
                self.fails("test_audit", shared, name)

    def test_a_killed_server_may_lose_nothing(self):
        def lost(*path):
            def fault(held):
                for key in path[:-1]:
                    held = held[key]
                del held[path[-1]]
            return fault

        def changed(path, **values):
            return lambda held: held["read"][path].update(values)
        role = vault_double.ROLE
        for name, change in {
            "values of version 1": lost("values", 1), "values of version 2": lost("values", 2),
            "version 1": lost("read", vault_double.METADATA, "versions", "1"),
            "AppRole mount": lost("read", "sys/auth", "approle/"), "AppRole": lost("read", role),
            "AppRole limit": changed(role, token_num_uses=0), "RoleID": changed(role + "/role-id", role_id="other"),
            "policy": changed("sys/policies/acl/" + vault_double.POLICY, policy=""),
            "mount": lost("read", "sys/mounts", vault_double.MOUNT + "/"),
        }.items():
            def fault(event, case):
                if (event, case.events[event]) == ("start", 2):
                    change(case.held)
            with self.subTest(name):
                self.assertEqual(self.fails("test_killed_server_recovers", fault).events["start"], 2)

        def unusable(event, case):  # Its settings can be read, but nobody can log in.
            if (event, case.events[event]) == ("start", 2):
                answer = case.answer
                case.answer = lambda method, path, *rest: (400, {}) if path == "auth/approle/login" \
                    else answer(method, path, *rest)
        self.fails("test_killed_server_recovers", unusable, "in login")

    def test_a_refused_restore_may_change_nothing(self):
        """Also not for a moment: the next refusal undoes each change."""
        read = (vault_double.METADATA, vault_double.ROLE, "sys/policies/acl/" + vault_double.POLICY,
                "sys/mounts", "sys/auth")
        changes = [lambda held, path=path: held["read"][path].update(added={}) for path in read]
        changes += [lambda held: held["values"].pop(2), lambda held: held["values"].pop(3),
                    lambda held: held["read"][vault_double.METADATA]["versions"]["1"].update(destroyed=False)]
        for number in range(1, 5):  # Two damaged files, each without and with -force.
            for index, change in enumerate(changes):
                kept = []

                def fault(event, case):
                    if event == "refused" and case.events[event] == number:
                        kept.append(vault_double.copy.deepcopy(case.held))
                        change(case.held)
                    elif event == "refused" and kept:
                        case.held = kept.pop()
                with self.subTest(number=number, change=index):
                    self.assertEqual(self.fails("test_restore_in_place", fault).events["refused"], number)


if __name__ == "__main__":
    main("PERSISTENCE HARNESS (stand-in children, intercepted launches)")
