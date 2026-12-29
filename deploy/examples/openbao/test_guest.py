# SPDX-License-Identifier: Apache-2.0
"""Offline evidence about the systemd check: what it refuses to run, accept or report.

No machine, OpenBao, systemd or privilege is needed or used. guest_double.py invents the
reports of a good run. Each test changes one fact, and evidence.py has to refuse the whole.
"""

import contextlib
import io
import json
import os
from pathlib import Path
import re
import runpy
import socket
import stat
import sys
import tarfile
import tempfile
import threading
import types
import unittest
from unittest import mock

import adapter
import disposable
import evidence
from evidence import Invalid
import guest
import guest_double as double
import integration_systemd as systemd
import machine
from provisioning import KV_PATH, NAMES, ProvisioningError, provision
import qualification
import supervision
from synthetic import ENV, HERE, ROOT, leaked, main, marker, response, run
from test_provisioning import BEFORE_RENAME, Case
from test_safety import Opens

NONCE = "0123456789abcdef" * 2


class Disposable(unittest.TestCase):
    """The guard, against files that stand for a whole system."""

    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="secrets-004-")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.device = os.makedev(254, 1)
        disk = self.root / "sys/devices/vda"
        (disk / "vda1").mkdir(parents=True)
        (self.root / "sys/dev/block").mkdir(parents=True)
        (self.root / "sys/dev/block/254:1").symlink_to(disk / "vda1")
        (self.root / "sys/class/net/lo").mkdir(parents=True)
        for path, text in (("proc/1/comm", "systemd\n"), ("sys/class/dmi/id/sys_vendor", "QEMU\n"),
                           ("etc/os-release", 'ID=debian\nVERSION_ID="13"\n'), (disposable.NONCE, NONCE),
                           ("sys/devices/vda/serial", disposable.serial(NONCE)),
                           ("proc/self/mountinfo", "1 0 254:1 / / rw - ext4 /dev/vda1 rw\n")):
            self.write(path, text)

    def write(self, path, text):
        (self.root / path).parent.mkdir(parents=True, exist_ok=True)
        (self.root / path).write_text(text)

    def problems(self, fresh=True, uid=0):
        return disposable.problems(fresh, self.root, uid, self.device)

    def test_only_the_whole_answer_counts(self):
        self.assertEqual(self.problems(), [])
        self.assertEqual(self.problems(uid=1000), ["not root"])
        for path, text, reason in (
                ("proc/1/comm", "init\n", "process 1"), ("sys/class/dmi/id/sys_vendor", "ASUS\n", "QEMU"),
                ("etc/os-release", 'ID=debian\nVERSION_ID="12"\n', "Debian 13"), (disposable.NONCE, "", "no run name"),
                (disposable.NONCE, "f" * 32, "disposable disk"), ("sys/devices/vda/serial", "", "disposable disk"),
                ("proc/self/mountinfo", "", "shared directory"),
                ("proc/self/mountinfo", "1 0 0:9 / /mnt rw - virtiofs host rw\n", "shared directory")):
            with self.subTest(path, text=text):
                before = (self.root / path).read_text()
                self.write(path, text)
                self.assertIn(reason, " ".join(self.problems()))
                self.write(path, before)
        self.assertEqual(self.problems(), [])
        (self.root / "sys/class/net/eth0").mkdir()
        self.assertIn("network interface", " ".join(self.problems()))
        (self.root / "sys/class/net/eth0").rmdir()
        self.write("run/systemd/container", "podman")
        self.assertEqual(self.problems(), ["a container"])

    def test_an_existing_installation_is_refused(self):
        for path in disposable.FOREIGN:
            with self.subTest(path):
                (self.root / path).parent.mkdir(parents=True, exist_ok=True)
                (self.root / path).symlink_to("nowhere")  # Even that is something.
                self.assertEqual(self.problems(), [f"/{path} exists already"])
                (self.root / path).unlink()

    def test_only_the_installation_of_this_run_continues(self):
        self.assertEqual(self.problems(fresh=False), ["not installed by this run"])
        self.write(disposable.INSTALLED + "/ready", "f" * 32)
        self.assertEqual(self.problems(fresh=False), ["not installed by this run"])
        self.write(disposable.INSTALLED + "/ready", NONCE)
        self.assertEqual(self.problems(fresh=False), [])

    def test_this_system_is_refused_whatever_it_is_told(self):
        """Also by an optimizing Python, and before anything is written or started."""
        variables = {**ENV, "DISPOSABLE_MARKETDATA_GUEST": "yes", "QUALIFICATION_NONCE": NONCE}
        for options in ((), ("-O",), ("-OO",)):
            for script, words in (("disposable.py", ("installed",)), ("guest.py", ()), ("guest.py", ("serve",)),
                                  ("adapter.py", ("refresh", "1")), ("adapter.py", ("rollback",))):
                with self.subTest(script, options=options, words=words):
                    with mock.patch.dict("synthetic.ENV", variables):
                        found = run([sys.executable, "-B", *options, HERE / script, *words])
                    self.assertEqual((found.returncode, found.stdout), (1, b""))
                    self.assertIn(b"REFUSED, this is not the disposable guest: ", found.stderr)

    def test_the_guard_is_no_assertion(self):
        for name in ("disposable.py", "guest.py", "adapter.py", "evidence.py", "machine.py"):
            self.assertNotRegex((HERE / name).read_text(), r"(?m)^\s*assert\b", name)


def at(value, path):
    for key in path:
        value = value[key]
    return value


class Reports(unittest.TestCase):
    """Which reports qualify."""

    def refuses(self, found, reason="", **options):
        with self.assertRaises(Invalid) as caught:
            double.judge(found, **options)
        self.assertIn(reason, str(caught.exception))
        self.assertFalse(leaked(str(caught.exception)))

    def changed(self, name, *path, to):
        """The reports with one fact of a scenario set; `to` may be a function of the old one."""
        found = double.reports()
        facts = next(report["facts"] for report in found if report["facts"].get("name") == name)["observed"]
        place = at(facts, path[:-1])
        place[path[-1]] = to(place[path[-1]]) if callable(to) else to
        return found

    def test_a_complete_run(self):
        self.assertEqual(sorted(double.judge(double.reports()).seconds), sorted(evidence.FIRST + evidence.SECOND))

    def test_missing_repeated_or_reordered_reports(self):
        for index, name in enumerate(evidence.ORDER):
            with self.subTest(name):
                found = double.reports()
                self.refuses(found[:index] + found[index + 1:])
                self.refuses(found[:index + 1] + found[index:])
                self.refuses(found[:index])  # The run ended there.
        found = double.reports()
        found[2], found[3] = found[3], found[2]
        self.refuses(found, "not exactly the expected ones")
        self.refuses([], "not exactly the expected ones")
        self.refuses([*double.reports()[:-1], b'{"run": "' + double.RUN.encode() + b'", "kind": '], "cannot be read")
        self.refuses([b'{"run": 1, "run": 2}'], "repeated")

    def test_stale_or_failed_reports(self):
        self.refuses(double.reports(), "another run", run="1" * 32)
        found = double.reports()
        found[4]["run"] = "1" * 32
        self.refuses(found, "another run")
        found = double.reports()
        found[4]["number"] = 3
        self.refuses(found, "numbered")
        found = double.reports()
        found.append({"run": double.RUN, "kind": "failed", "facts": {"what": "invented"}})
        self.refuses(found, "the guest failed")

    def test_a_reboot_is_needed(self):
        found = double.reports()
        for report in found:
            report["boot"] = double.BOOTS[0]
        self.refuses(found, "reboot")
        found = double.reports()
        found[-1]["boot"] = double.BOOTS[0]
        self.refuses(found, "reboot")
        found = double.reports()
        found[evidence.ORDER.index("rebooting") + 1]["facts"]["uptime"] = 300.0
        self.refuses(found, "second boot")
        for name in ("kept", "generations", "host_key", "vault"):
            found = double.reports()
            found[evidence.ORDER.index("rebooting")]["facts"]["durable"][name] = "other"
            self.refuses(found)

    def test_another_system(self):
        for key, value in (("virtualization", "docker"), ("virtualization", "none"), ("init", "sh"), ("interfaces", ["eth0", "lo"]),
                           ("debian", "12.9"), ("root", ["overlay", "overlay", "rw"])):
            for index in (0, evidence.ORDER.index("rebooting") + 1):
                found = double.reports()
                found[index]["facts"][key] = value
                self.refuses(found, "not the ")

    def test_every_fact_is_needed(self):
        """Removes each member of each observation, one level deep."""
        for name in evidence.FIRST + evidence.SECOND:
            for key in list(next(r for r in double.reports() if r["facts"].get("name") == name)["facts"]["observed"]):
                with self.subTest(name, key=key):
                    found = double.reports()
                    del next(r for r in found if r["facts"].get("name") == name)["facts"]["observed"][key]
                    self.refuses(found)

    def test_observed_http_headers(self):
        def pair(version):
            return [header + b": " + marker(name, version).encode() for name, header in guest.HEADERS.items()]

        def collect(lines):
            provider = types.SimpleNamespace(requests=[])

            def answer(*args):
                provider.requests.append(b"GET / HTTP/1.1\r\n" + b"\r\n".join(lines) + b"\r\n\r\n")
                return types.SimpleNamespace(stdout="{}", returncode=0)
            with mock.patch.object(guest, "as_user", answer), mock.patch.object(guest, "kept"):
                return guest.Collector(provider).collect()["received"]

        one, two = pair(1), pair(2)
        varied = [line.partition(b":")[0].lower() + b":\t" + line.partition(b":")[2] for line in one]
        self.assertEqual(collect(varied), [evidence.values(1)])
        for index in (0, 1):
            for lines, reason in ((one + two, "duplicate"), (two + one, "duplicate"), (one + [one[index]], "duplicate"),
                                  (one + [varied[index]], "duplicate"), ([one[index]], "missing"),
                                  (one + [one[index].replace(b":", b" :")], "malformed"),
                                  (one + [b" folded"], "malformed"), ([one[index].split(b":")[0] + b": "], "malformed")):
                with self.assertRaisesRegex(guest.Failed, reason) as caught:
                    collect(lines)
                self.assertFalse(leaked(str(caught.exception)))
            mixed = one.copy()
            mixed[index] = two[index]
            self.refuses(self.changed("encrypted_collection", "collected", "received", to=collect(mixed)), "exactly the pair")

    def test_another_version_or_a_mixed_pair(self):
        key, secret = NAMES
        mixed = {key: evidence.values(1)[key], secret: evidence.values(2)[secret]}
        collections = [("encrypted_collection", "collected"), ("credential_rotation", "collected"), ("rollback", "collected"),
                       ("vault_outage_and_sealed_restart", "stopped", "running"), ("vault_outage_and_sealed_restart", "sealed", "restarted"),
                       ("interrupted_provisioning", "collected"), ("guest_reboot", "collected"), ("guest_reboot", "final")]
        for path in collections:
            for received in ([mixed], [evidence.values(3 if path[-1] != "final" else 1)], [], None):
                with self.subTest(path, received=received):
                    self.refuses(self.changed(*path, "received", to=received))
            self.refuses(self.changed(*path, "received", to=lambda old: old * 2), "exactly the pair")
        for path in (("initial_provisioning", "after", "live"), ("credential_rotation", "generations", "live"),
                     ("credential_rotation", "generations", "previous"), ("guest_reboot", "provisioned", "live")):
            self.refuses(self.changed(*path, "values", to=mixed), "not that of version")
            self.refuses(self.changed(*path, "version", to=7), "not that of version")

    def test_plain_credentials_or_another_unit(self):
        plain = [["alpaca-key", "/etc/marketdata/credentials/alpaca-key"]]
        looks = [("initial_provisioning", "look"), ("encrypted_collection", "look"), ("guest_reboot", "production"),
                 ("vault_outage_and_sealed_restart", "sealed", "look"), ("guest_reboot", "look"), ("audit_isolation_and_cleanup", "look"),
                 ("credential_rotation", "look"), ("rollback", "look"), ("interrupted_provisioning", "look"),
                 ("vault_outage_and_sealed_restart", "stopped", "look"), ("guest_reboot", "after_collection"), ("guest_reboot", "final_look")]
        for path in looks:
            for key, value, reason in (
                    ("plain", plain, "plain text"), ("encrypted", evidence.CREDENTIALS[:1], "not the two"), ("encrypted", [], "not the two"),
                    ("executable", "other", "another executable"), ("unit", "other", "not the production one"),
                    ("dropins", {"/etc/systemd/system/marketdata.service.d/x.conf": ""}, "drop-in"),
                    ("sandbox", lambda old: {**old, "ProtectHome": "no"}, "sandbox"),
                    ("variables", lambda old: old + ["BAO_ADDR"], "knows of a vault"),
                    ("variables", lambda old: old + ["role_id"], "knows of a vault"),
                    ("variables", ["APCA_API_KEY_ID"], "knows of a vault"), ("access", lambda old: {}, "permissions")):
                with self.subTest(path, key=key):
                    self.refuses(self.changed(*path, key, to=value), reason)
        for line in ("LoadCredentialEncrypted=\n", "LoadCredential=alpaca-key:/x\n", "ProtectSystem=no\n"):
            self.refuses(self.changed("encrypted_collection", "look", "dropins", evidence.DROPIN, to=lambda old: old + line), "more than")

    def test_refusals(self):
        for name in evidence.REJECTED:
            path = "rejected_refreshes", "rejected", name
            with self.subTest(name):
                self.refuses(self.changed(*path, "result", to="done"), "instead of")
                self.refuses(self.changed(*path, "after", "live", "files", "alpaca-key.cred", to="other"), "changed a generation")
                self.refuses(self.changed(*path, "after", "staging", to={"files": {}}), "changed a generation")
                self.refuses(self.changed(*path, "status", "ok", to=False), "not ready")
                self.refuses(self.changed("rejected_refreshes", "rejected", to=lambda old: {k: v for k, v in old.items() if k != name}),
                             "exactly the expected")
        for part, category in (("publication", "done"), ("rollback", "done")):
            self.refuses(self.changed("credential_rotation", part, "result", to=category), "service_running")
        self.refuses(self.changed("vault_outage_and_sealed_restart", "sealed", "health", to=200), "not sealed")
        self.refuses(self.changed("vault_outage_and_sealed_restart", "stopped", "health_after", to=200), "not stopped")

    def test_interruptions(self):
        for index, stage in enumerate(evidence.KILLED):
            path = "interrupted_provisioning", "stages", index
            with self.subTest(stage):
                self.refuses(self.changed(*path, "exit", to=0), "not interrupted")
                self.refuses(self.changed(*path, "recovery", to="incomplete_generation"), "not interrupted")
                self.refuses(self.changed(*path, "recovered", "staging", to={"files": {}}))
                self.refuses(self.changed(*path, "recovered", "previous", to=None))
                self.refuses(self.changed(*path, "killed", "staging", to=lambda old: None if old else {"files": {"x": ""}}), "another point")
                self.refuses(self.changed("interrupted_provisioning", "stages", to=lambda old: old[:index] + old[index + 1:]), "exactly the expected")
        self.assertEqual(tuple(evidence.KILLED), (*BEFORE_RENAME, "after_publication"))

    def test_lost_archives_or_attempts(self):
        def lost(kept):
            return {**kept, "archives": dict(list(kept["archives"].items())[1:])}

        def reset(kept):
            return {**kept, "ledger": {**kept["ledger"], "attempts": 1}}
        for path in (("credential_rotation",), ("vault_outage_and_sealed_restart", "sealed"), ("rollback",), ("rejected_refreshes",),
                     ("interrupted_provisioning",)):
            path += ("running" if "sealed" in path else "collected", "kept")
            self.refuses(self.changed(*path, to=lost))
            self.refuses(self.changed(*path, to=reset), "does not continue")
        for path in (("credential_rotation", "kept", 1), ("rollback", "kept", 1)):
            self.refuses(self.changed(*path, to=lost), "changed the collector's state")
        self.refuses(self.changed("guest_reboot", "kept", to=lost), "the reboot changed")
        self.refuses(self.changed("guest_reboot", "early", "reply", to={"ok": True}))

    def test_each_restart_must_prove_encrypted_delivery(self):
        for name in ("credential_rotation", "rollback", "interrupted_provisioning"):
            with self.subTest(name):
                reports = self.changed(name, "look", "plain", to=[["extra", "/etc/hostname"]])
                self.refuses(reports, "loaded in plain text")
                self.assertEqual(set(systemd.SCENARIOS) - set(Host().outcomes(reports)), {"test_" + name})

    def test_permanent_loss_from_a_boundary(self):
        """Rewrite every later snapshot, not merely one side of a comparison."""
        def damage(item):
            if isinstance(item, list):
                for part in item:
                    damage(part)
            elif isinstance(item, dict):
                if "archives" not in item:
                    for part in item.values():
                        damage(part)
                elif fault == "ledger":
                    ledger = item["ledger"]
                    if ledger["boot"] == double.BOOTS[0]:
                        ledger["ticks"].pop(0)
                        ledger["attempts"] -= 1
                else:
                    for path in list(item["archives"]):
                        if path.startswith("run-000001/"):
                            if fault == "delete":
                                del item["archives"][path]
                            else:
                                item["archives"][path] = double.digest("altered")

        for boundary, reason in (("credential_rotation", "before rotation"), ("rollback", "before rollback")):
            for fault in ("delete", "change", "ledger"):
                with self.subTest(boundary, fault=fault):
                    reports = double.reports()
                    damage(reports[evidence.ORDER.index(boundary):])
                    self.refuses(reports, reason)
        self.refuses(self.changed("audit_isolation_and_cleanup", "kept", "archives", to={}), "state changed at cleanup")

    def test_reboot_and_client_consistency(self):
        for invalid in ("", None, "not-a-boot", "0" * 36):
            found = json.loads(json.dumps(double.reports()).replace(json.dumps(double.BOOTS[1]), json.dumps(invalid)))
            self.refuses(found, "kernel boot identity")
        for invalid in (None, "", "x" * 64, "a" * 63):
            found = self.changed("guest_reboot", "host_key", to=invalid)
            found[evidence.ORDER.index("rebooting")]["facts"]["durable"]["host_key"] = invalid
            self.refuses(found, "host key digest")
        for step, status, ok, disposition, category, reason in (
                ("early", 0, True, "completed", "other", "old ledger"),
                ("collected", 1, False, "failed", "rate_limited", "did not complete")):
            self.refuses(self.changed("guest_reboot", step, "exit", to=status), reason)
            for key, value in (("ok", ok), ("disposition", disposition), ("category", category)):
                self.refuses(self.changed("guest_reboot", step, "reply", key, to=value), reason)
        self.refuses(self.changed("guest_reboot", "collected", "kept", "ledger", "boot", to=double.BOOTS[0]), "does not continue")
        self.refuses(self.changed("guest_reboot", "collected", "interval_ms", 0, to=59_999), "reboot ledger transition")

    def test_ledger_expiry_during_a_slow_run(self):
        state = double.State()
        before = state.collect(1)["kept"]
        found = state.collect(2)
        ledger = found["kept"]["ledger"]
        check = evidence.Evidence.collected
        # First stamp is 1,000. Reservation and finish straddle its expiry.
        found["interval_ms"] = [61_000, 61_002]
        ledger["ticks"] = [1000, 61_002]
        check(found, 2, before)
        found["interval_ms"][0] = 61_001
        self.assertRaisesRegex(Invalid, "window", check, found, 2, before)
        ledger.update(attempts=1, ticks=[61_002])
        check(found, 2, before)
        found["interval_ms"][0] = 61_000
        check(found, 2, before)
        ledger["ticks"] = [61_000]
        self.assertRaisesRegex(Invalid, "window", check, found, 2, before)
        ledger.update(attempts=2, ticks=[999, 61_002])
        self.assertRaisesRegex(Invalid, "changed an attempt", check, found, 2, before)

    def test_disclosure_and_cleanup(self):
        value, token = marker(NAMES[0], 1), "s." + "invented0" * 3
        for text in (value, value.encode().hex(), token, "-----BEGIN EC " + "PRIVATE KEY-----"):
            self.refuses(double.reports(), "withheld", console=text.encode())
            found = double.reports()
            found[3]["facts"]["note"] = text
            self.refuses(found, "withheld")
        name = "audit_isolation_and_cleanup"
        for place in ("journal", "audit"):
            for index in range(4):
                self.refuses(self.changed(name, place, index, to=lambda old: not old), "is in the " + place)
        for found in ([], ["/run/control", "/var/log/x"]):
            self.refuses(self.changed(name, "files", "values", to=found), "a value is in a file")
        self.refuses(self.changed(name, "files", "tokens", to=lambda old: [*old, "/var/lib/marketdata/x"]), "unexpected file")
        for index in range(len(evidence.PRIVATE)):
            self.refuses(self.changed(name, "denied", index, 2, to=False), "can be read")
        self.refuses(self.changed(name, "denied", to=lambda old: old[1:]), "not every private file")
        for key, value in (("left", ["/run/provisioner"]), ("stopped", False), ("health", 200), ("delivered", [0, 0]), ("outside", [0, "{}"])):
            self.refuses(self.changed(name, key, to=value))

    def test_the_executable_of_the_vault(self):
        self.refuses(self.changed("initial_provisioning", "vault", to="other"), "not the recorded executable")
        self.refuses(self.changed("initial_provisioning", "host_key", 0, to=["0400", "root", "root"]), "not a new one")
        self.refuses(self.changed("initial_provisioning", "accepted", to=1), "made a request")


class Host(unittest.TestCase):
    """What the host starts, and what it says when it cannot. Nothing is started here."""

    def ends(self, *words, **variables):
        output, name = io.StringIO(), "integration_systemd.py"
        with mock.patch.object(sys, "argv", [name, *words]), mock.patch.dict(os.environ, variables), \
                contextlib.redirect_stdout(output), mock.patch.object(supervision, "Child") as child, \
                mock.patch.object(machine.subprocess, "Popen") as start, self.assertRaises(SystemExit) as end:
            runpy.run_path(str(HERE / name), run_name="__main__")
        child.assert_not_called()
        start.assert_not_called()
        text = output.getvalue() + str(end.exception.code)
        self.assertNotIn(systemd.VERDICT, text)
        self.assertNotIn(end.exception.code, (0, None))
        return text

    def test_missing_prerequisites(self):
        with tempfile.TemporaryDirectory(prefix="secrets-004-") as scratch:
            image = Path(scratch, "image")
            image.write_bytes(b"invented")
            good = {"access": lambda path, mode: True, "which": lambda name, path: "/synthetic", "recorded": lambda path: True,
                    "nameless": lambda: os.open(os.devnull, os.O_RDONLY), "filesystem": lambda: "ext4"}

            def refused():
                raise PermissionError

            def lacking(path=image, **bad):
                has = {**good, **bad}
                with mock.patch.object(machine.os, "access", has["access"]), mock.patch.object(machine.shutil, "which", has["which"]), \
                        mock.patch.multiple(machine, **{name: has[name] for name in ("recorded", "nameless", "filesystem")}):
                    return machine.lacking(str(path))
            self.assertEqual(lacking(), [])
            for name in ("/dev/kvm", str(machine.FIRMWARE), *machine.PROGRAMS):
                self.assertEqual(lacking(access=lambda path, mode: not str(path).endswith(name)), [name])
            for name in machine.TOOLS:
                self.assertEqual(lacking(which=lambda tool, path: None if tool == name else "/synthetic"), [name])
            for options, reason in (({"recorded": lambda path: False}, "recorded digest"), ({"nameless": refused}, "without a name"),
                                    ({"filesystem": lambda: "tmpfs"}, "on a disk"), ({"path": "image"}, "absolute path"), ({"path": ""}, "absolute path")):
                self.assertIn(reason, " ".join(lacking(**options)))
            self.assertFalse(machine.recorded(image))

    def test_a_blocked_check_says_so(self):
        with mock.patch.object(machine, "lacking", return_value=["/dev/kvm"]):
            for words in ((), ("pinned",)):
                text = self.ends(*words)
                self.assertRegex(text, "NOT RUN, a real guest needs: /dev/kvm\n" + systemd.BLOCKED + "$")
        with mock.patch.object(machine, "lacking", return_value=[]), mock.patch.object(qualification, "lacking", return_value=[]):
            self.assertIn("it is not the recorded OpenBao", self.ends("pinned", OPENBAO_BIN=sys.executable))
            self.assertIn("the only argument is `pinned`", self.ends("mock"))
            self.assertIn("FAILED, the private mounts", self.ends("isolated", "pinned"))

    def test_every_scenario_is_required(self):
        self.assertEqual(sorted(systemd.SCENARIOS), unittest.TestLoader().getTestCaseNames(systemd.Systemd))
        for name in evidence.FIRST + evidence.SECOND:
            self.assertIn("test_" + name, systemd.SCENARIOS)
        self.assertEqual((guest.FIRST, guest.SECOND), (evidence.FIRST, evidence.SECOND))
        with mock.patch.object(qualification, "enter") as enter, mock.patch.object(machine, "lacking", return_value=[]), \
                mock.patch.object(sys, "argv", ["integration_systemd.py", "pinned"]):
            systemd.start()
        self.assertEqual(enter.call_args.args[2:6], ("Systemd", systemd.SCENARIOS, systemd.VERDICT, systemd.rehearsal))

    def outcomes(self, found=None, error=None, failed=None):
        """Runs the unchanged tests on invented reports; returns the names that passed."""
        ended = types.SimpleNamespace(lines=[json.dumps(line).encode() for line in found or ()], name=double.RUN, digests=double.DIGESTS,
                                      links=0, held=[], process=types.SimpleNamespace(returncode=0), disk=(-1, -1),
                                      channel=mock.Mock(fileno=mock.Mock(return_value=-1)))
        failure = double.failed() if failed is None else failed
        bad = types.SimpleNamespace(**{**vars(ended), "lines": [json.dumps(line).encode() for line in failure]})
        enabled = type("Enabled", (systemd.Systemd,), {"__unittest_skip__": False})
        passed = []
        observe = mock.Mock(side_effect=error or (lambda mode: (ended if mode == "complete" else bad, b"")))
        with mock.patch.object(systemd, "observe", observe), mock.patch.multiple(systemd.Systemd, guest=None, evidence=None, failure=None), \
                mock.patch.dict(qualification.RELEASE, binary_sha256=double.RELEASE), contextlib.redirect_stdout(io.StringIO()):
            for name in systemd.SCENARIOS:
                result = unittest.TestResult()
                enabled(name).run(result)
                passed += [name] * (result.wasSuccessful() and not result.skipped)
        return passed

    def test_only_good_evidence_passes(self):
        self.assertEqual(self.outcomes(double.reports()), list(systemd.SCENARIOS))
        found = double.reports()
        found[2]["facts"]["observed"]["look"]["plain"] = [["alpaca-key", "/x"]]
        self.assertEqual(self.outcomes(found), [name for name in systemd.SCENARIOS if name != "test_encrypted_collection"])
        self.assertLessEqual(set(self.outcomes(double.reports()[:-1])), {"test_failed_guest"})
        self.assertEqual(self.outcomes(error=machine.Broken("invented")), [])

    def test_failure_must_follow_provisioning(self):
        failed = double.failed()
        good = double.reports()
        self.assertEqual(self.outcomes(good, failed=failed), list(systemd.SCENARIOS))
        altered = double.failed()
        altered[1]["facts"]["observed"]["result"] = "failed"
        wrong = double.failed()
        wrong[2]["facts"]["what"] = "not on request"
        for invalid in ([], failed[2:], failed[:1] + failed[2:], failed[:2], failed[::-1], altered, wrong, failed * 2):
            self.assertEqual(set(systemd.SCENARIOS) - set(self.outcomes(good, failed=invalid)), {"test_failed_guest"})

    def test_snapshot_waits_for_the_collector_to_discard_its_stage(self):
        with tempfile.TemporaryDirectory(prefix="secrets-004-") as scratch, mock.patch.object(guest, "STATE", Path(scratch)):
            archives = guest.STATE / "archives"
            stage = archives / ".work"
            stage.mkdir(parents=True)
            (stage / "reply").write_text("temporary")
            (archives / "published").write_text("keep")

            def discard(_):
                (stage / "reply").unlink()
                stage.rmdir()

            with mock.patch.object(guest.time, "sleep", side_effect=discard):
                self.assertEqual(list(guest.kept()["archives"]), ["published"])
            stage.mkdir()
            with mock.patch.object(guest.time, "monotonic", side_effect=[0, 21]):
                self.assertRaisesRegex(guest.Failed, "staging directory", guest.kept)

    def test_the_machine_has_no_way_out(self):
        line = machine.arguments(3, 4, 5, 6, 7, {"name": "value"}, NONCE)
        self.assertEqual(line[line.index("-nic") + 1], "none")
        self.assertEqual(line[line.index("-machine") + 1].split(",")[1], "accel=kvm")
        self.assertNotRegex(" ".join(line), "virtfs|fsdev|9p|virtiofs|vhost|netdev|hostfwd|vfio|usb|snapshot=on")
        disks = [part for part in line if part.startswith("driver=file,node-name=")]
        self.assertEqual([part.rpartition("=")[2] for part in disks if "fdset" in part], ["on", "off", "on"])
        self.assertIn("serial=" + disposable.serial(NONCE), " ".join(line))
        self.assertLessEqual(len(disposable.serial(NONCE)), 20)

    def test_only_named_regular_files_are_staged(self):
        with tempfile.TemporaryDirectory(prefix="secrets-004-") as scratch:
            root, outside = Path(scratch, "root"), Path(scratch, "outside")
            outside.write_text("private")
            for name in (*machine.PAYLOAD, ".env", "deploy/examples/openbao/local.db"):
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(name)
            bao = os.open(outside, os.O_RDONLY)
            self.addCleanup(os.close, bao)
            memory, _, digests = machine.pack(bao, root)
            self.addCleanup(os.close, memory)
            with open(machine.reading(memory), "rb") as stream, tarfile.open(fileobj=stream, mode="r:") as archive:
                self.assertEqual(archive.getnames(), [*machine.PAYLOAD, "bao"])
            self.assertEqual(sorted(digests), sorted([*machine.PAYLOAD, "bao"]))
            path = root / machine.PAYLOAD[-1]
            for make in (lambda: path.symlink_to(outside), path.mkdir, lambda: os.mkfifo(path), lambda: None):
                path.unlink() if not path.is_dir() and os.path.lexists(path) else path.is_dir() and path.rmdir()
                make()
                self.assertRaises((OSError, machine.Broken), machine.pack, bao, root)

    def test_no_open_outside_payload_and_no_failed_pack_leak(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryFile() as bao:
            root = Path(directory, "repo")
            outside = Path(directory, "elsewhere")
            for name in (*machine.PAYLOAD, "build/bin/untracked"):
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text("invented")
            watch = Opens(root / "build/bin/untracked")
            self.addCleanup(os.close, watch.descriptor)
            fd, _, _ = machine.pack(bao.fileno(), root)
            os.close(fd)
            self.assertFalse(watch.any())
            for name in ("build", "build/bin", machine.PROGRAMS[0]):
                with self.subTest(name):
                    original = root / name
                    original.rename(outside)
                    original.symlink_to(outside)
                    try:
                        watch = Opens(outside, root / machine.PROGRAMS[0])
                        self.addCleanup(os.close, watch.descriptor)
                        before = sorted(os.listdir("/proc/self/fd"))
                        with self.assertRaises((NotADirectoryError, machine.Broken)):
                            # If a regression accepts a symlink, do not retain its payload.
                            fd, _, _ = machine.pack(bao.fileno(), root)
                            os.close(fd)
                        self.assertFalse(watch.any())
                        self.assertEqual(sorted(os.listdir("/proc/self/fd")), before)
                    finally:
                        original.unlink()
                        outside.rename(original)
            path = root / machine.PROGRAMS[0]
            path.unlink()
            for make, remove in ((path.mkdir, path.rmdir), (lambda: os.mkfifo(path), path.unlink)):
                make()
                watch = Opens(path)
                self.addCleanup(os.close, watch.descriptor)
                self.assertRaisesRegex(machine.Broken, "not a regular file", machine.pack, bao.fileno(), root)
                self.assertFalse(watch.any())
                remove()
            before = sorted(os.listdir("/proc/self/fd"))
            self.assertRaises(FileNotFoundError, machine.pack, bao.fileno(), root)
            if not qualification.lacking():
                self.assertRaises(FileNotFoundError, qualification.sealed, path)
            self.assertEqual(sorted(os.listdir("/proc/self/fd")), before)

    def test_failed_sealing_releases_copy(self):
        before = sorted(os.listdir("/proc/self/fd"))
        with mock.patch.object(qualification.os, "MFD_ALLOW_SEALING", 2, create=True), \
                mock.patch.object(qualification.os, "MFD_CLOEXEC", 1, create=True), \
                mock.patch.object(qualification.shutil, "copyfileobj", side_effect=OSError("copy failed")):
            self.assertRaisesRegex(OSError, "copy failed", qualification.sealed, os.devnull)
        self.assertEqual(sorted(os.listdir("/proc/self/fd")), before)

    def test_exceptional_descriptor_ownership(self):
        create = os.memfd_create
        before = sorted(os.listdir("/proc/self/fd"))
        with mock.patch.object(machine.os, "MFD_CLOEXEC", 1, create=True), \
                mock.patch.object(machine.os, "memfd_create", side_effect=[create("first"), OSError("second")]):
            self.assertRaisesRegex(OSError, "second", machine.Machine, "unused", 0, "complete")
        self.assertEqual(sorted(os.listdir("/proc/self/fd")), before)
        with mock.patch.object(machine, "nameless", side_effect=lambda: create("disk")), \
                mock.patch.object(qualification, "sealed", side_effect=lambda path: create("image")), \
                mock.patch.object(machine, "recorded", return_value=True), \
                mock.patch.object(machine, "pack", side_effect=lambda bao, **_: (create("payload"), "digest", {})), \
                mock.patch.object(machine.subprocess, "run", return_value=mock.Mock(returncode=0)), \
                mock.patch.object(machine, "reading", side_effect=OSError("no duplicate")), \
                mock.patch.object(machine.subprocess, "Popen") as launch:
            self.assertRaisesRegex(OSError, "no duplicate", machine.Machine, "unused", 0, "complete")
            launch.assert_not_called()
        self.assertEqual(sorted(os.listdir("/proc/self/fd")), before)

    def test_disk_identity_not_a_path_prefix(self):
        with tempfile.TemporaryDirectory() as directory, mock.patch.object(machine, "STORAGE", directory), \
                tempfile.TemporaryFile(dir=directory), tempfile.TemporaryFile(dir=directory) as disk:
            self.assertEqual(self.outcomes(double.reports()), list(systemd.SCENARIOS))
            info = os.fstat(disk.fileno())
            ended = types.SimpleNamespace(links=0, held=[], disk=(info.st_dev, info.st_ino),
                                          channel=mock.Mock(fileno=lambda: -1), process=mock.Mock(returncode=0))
            duplicate = os.dup(disk.fileno())
            disk.close()
            try:
                self.assertRaisesRegex(AssertionError, "guest disk still open", systemd.Systemd().released, ended)
            finally:
                os.close(duplicate)
            systemd.Systemd().released(ended)

    def test_reports_of_a_machine_that_does_not_end_well(self):
        """A cut line, a failed process and silence are never the end of a good run."""
        for sent, status, closed in ((b'{"a": 1}\n{"b"', 0, True), (b'{"a": 1}\n', 1, True), (b'{"a": 1}\n', 0, False)):
            made = machine.Machine.__new__(machine.Machine)
            made.lines, made.held, made.errors = [], [], os.memfd_create("errors")
            made.channel, other = socket.socketpair()
            made.process = mock.Mock(wait=mock.Mock(return_value=status))
            with made.channel, other:
                other.sendall(sent)
                if closed:
                    other.shutdown(socket.SHUT_RDWR)
                self.assertRaises(machine.Broken, list, made.reports(0.2))
            self.assertEqual(made.lines, [b'{"a": 1}'])
            os.close(made.errors)

    def test_deadline_even_with_readable_input(self):
        for at, expected in ((901, []), (0, [b"first"])):
            made = machine.Machine.__new__(machine.Machine)
            made.lines, made.process = [], mock.Mock(wait=mock.Mock(return_value=0))
            made.channel, other = socket.socketpair()
            clock = mock.Mock(return_value=0)
            with made.channel, other, mock.patch.object(machine.time, "monotonic", clock):
                other.sendall(b"first\nsecond\n")
                other.shutdown(socket.SHUT_WR)
                stream = made.reports()
                clock.side_effect = [0, at, at, 901, 901, 901, 901, 901]
                self.assertRaisesRegex(machine.Broken, "did not end in time", list, stream)
                self.assertEqual(made.lines, expected)
                made.process.wait.assert_not_called()
        made.channel = mock.Mock(recv=mock.Mock(return_value=b""))
        with mock.patch.object(machine.time, "monotonic", side_effect=[0, 895, 897, 901]):
            self.assertRaisesRegex(machine.Broken, "did not end in time", list, made.reports())
        made.process.wait.assert_called_once_with(3)

    def test_target(self):
        make = (ROOT / "Makefile").read_text()
        self.assertRegex(make, r"(?m)^qualify-openbao-systemd:\n\tOPENBAO_BIN=.* GUEST_IMAGE=.* deploy/examples/openbao/integration_systemd.py pinned$")
        # test_safety.Published checks workflows in Git without opening local entries.
        self.assertRegex(machine.IMAGE["url"], "^https://cloud.debian.org/images/cloud/trixie/[0-9-]+/" + re.escape(machine.IMAGE["name"]) + "$")


class Adapter(Case):
    """The client against stand-in peers on a socket pair. It cannot reach a server here."""

    def answer(self, reply, hold=False):
        ours, theirs = socket.socketpair()

        # A broken deadline must fail this test rather than leave both ends
        # waiting forever. EOF from this backstop is not a successful timeout.
        backstop = threading.Event()

        def serve():
            with theirs:
                theirs.recv(65_536)
                try:
                    theirs.sendall(reply)
                    if hold:
                        theirs.settimeout(2)
                        theirs.recv(1)
                except TimeoutError:
                    backstop.set()
                except OSError:
                    pass
        worker = threading.Thread(target=serve)
        worker.start()
        try:
            return adapter.exchange(ours, "GET", "x")
        finally:
            worker.join()
            self.assertFalse(backstop.is_set(), "the operation deadline did not close the socket")

    def test_exchange_is_bounded(self):
        status, body = self.answer(b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n" + b"x" * 200_000)
        self.assertEqual((status, len(body)), (200, adapter.MAX_RESPONSE + 1))
        self.assertEqual(self.answer(b"HTTP/1.1 307 X\r\nLocation: https://other.invalid/\r\nContent-Length: 0\r\n\r\n"), (307, b""))
        for reply in (b"", b"invented\r\n\r\n", b"HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nx"):
            self.assertRaises(ConnectionError, self.answer, reply)
        with mock.patch.object(adapter, "OPERATION", 0.2):
            for reply in (b"", b"HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nx"):
                self.assertRaises(ConnectionError, self.answer, reply, hold=True)

    def test_trust(self):
        with mock.patch.object(adapter.ssl.SSLContext, "load_verify_locations") as load:
            context = adapter.trust("ca.crt")
        load.assert_called_once_with(cafile="ca.crt")
        self.assertTrue(context.check_hostname and context.verify_mode == adapter.ssl.CERT_REQUIRED)
        self.assertEqual(context.minimum_version, adapter.ssl.TLSVersion.TLSv1_3)

    def client(self, *replies):
        scratch = tempfile.TemporaryDirectory(prefix="secrets-004-")
        self.addCleanup(scratch.cleanup)
        for name in ("wrapped", "role-id", "ca.crt"):
            Path(scratch.name, name).write_text(name)
        with mock.patch.object(adapter, "trust"):
            client = adapter.Client(Path(scratch.name))
        client.call = mock.Mock(side_effect=replies)
        return client

    def test_login_and_one_read(self):
        unwrapped, login = (200, b'{"data": {"secret_id": "one"}}'), (200, b'{"auth": {"client_token": "two"}}')
        client = self.client(unwrapped, login, response(2))
        with contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(client.fetch(KV_PATH, 2), response(2))
        self.assertEqual([call.args[1] for call in client.call.call_args_list],
                         ["sys/wrapping/unwrap", "auth/approle/login", KV_PATH + "?version=2"])
        self.assertEqual(client.call.call_args.args[-1], "two")
        self.assertFalse((client.files / "wrapped").exists())
        self.assertEqual([json.loads(line) for line in output.getvalue().splitlines()], [{"withhold": ["one"]}, {"withhold": ["two"]}])
        for replies, category in (([(400, b"")], "authentication_refused"), ([(403, b"")], "authentication_refused"),
                                  ([(503, b"")], "vault_unavailable"), ([(302, b"")], "unexpected_status"), ([(200, b"{}")], "malformed_response"),
                                  ([unwrapped, (400, b"")], "authentication_refused"), ([unwrapped, (200, b'{"auth": []}')], "malformed_response")):
            with contextlib.redirect_stdout(io.StringIO()):
                self.rejects(category, self.client(*replies).fetch, KV_PATH, 2)
        client, store = self.client(), mock.Mock()
        self.rejects("invalid_requested_version", provision, client.fetch, 0, store)
        self.assertTrue((client.files / "wrapped").exists())  # Nothing was used up.

    def test_the_collector_counts_as_stopped_only_without_any_trace(self):
        with tempfile.TemporaryDirectory(prefix="secrets-004-") as scratch:
            there = Path(scratch)
            for state, pid, workers, sock, wanted in (("inactive", 0, "", "none", True), ("failed", 0, "", "none", True), ("active", 0, "", "none", False),
                                                      ("deactivating", 0, "", "none", False), ("inactive", 7, "", "none", False),
                                                      ("inactive", 0, "7\n", "none", False), ("inactive", 0, "", ".", False)):
                shown = mock.Mock(returncode=0, stdout=f"ActiveState={state}\nMainPID={pid}\n")
                with mock.patch.object(adapter.subprocess, "run", return_value=shown), mock.patch.object(adapter, "SOCKET", there / sock), \
                        mock.patch.object(Path, "read_text", return_value=workers):
                    self.assertEqual(adapter.stopped(), wanted)

    def test_nothing_connects_outside_the_guest(self):
        client = self.client()
        del client.call
        with mock.patch.object(adapter.socket, "create_connection", side_effect=AssertionError("connect before guard")) as connect:
            self.assertRaises(disposable.Refused, client.call, "GET", "x")
        connect.assert_not_called()
        self.assertTrue(issubclass(ProvisioningError, Exception))


if __name__ == "__main__":
    main("GUEST HARNESS (invented reports, nothing started)")
