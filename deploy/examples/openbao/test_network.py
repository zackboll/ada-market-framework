# SPDX-License-Identifier: Apache-2.0
"""Offline evidence about the network check: what it refuses to run, accept or report.

No machine, OpenBao, firewall or privilege is needed or used. network_double.py invents the
reports of a good run. Each test changes one fact, and network_evidence.py has to refuse it.
"""

import contextlib
import io
import json
import os
from pathlib import Path
import runpy
import socket
import sys
import tempfile
import types
import unittest
from unittest import mock

import disposable
from evidence import Invalid
import integration_network as network
import machine
import network_double as double
import network_evidence as evidence
from network_evidence import DENIALS, FIRST, ORDER, SECOND, SERVER
import network_guest as guest
import qualification
import supervision
from synthetic import HERE, ROOT, main, marker


class Reports(unittest.TestCase):
    def refuses(self, found, reason, **options):
        with self.assertRaises(Invalid) as caught:
            double.judge(found, **options)
        self.assertIn(reason, str(caught.exception))

    @staticmethod
    def changed(name, *path, to):
        """The good reports with another value at one place of one scenario."""
        found = double.reports()
        place = next(report["facts"] for report in found if report["facts"].get("name") == name)["observed"]
        for key in path[:-1]:
            place = place[key]
        place[path[-1]] = to
        return found

    def test_a_complete_run(self):
        self.assertEqual(sorted(double.judge(double.reports()).observed), sorted(FIRST + SECOND))
        double.judge(double.reports(failing=True), failing=True)
        double.judge(double.reports("startup"), last="startup")

    def test_missing_repeated_or_reordered_reports(self):
        good = double.reports()
        for index in range(len(good)):
            self.refuses(good[:index] + good[index + 1:], "")
            self.refuses(good[:index + 1] + good[index:], "")
            if index:
                self.refuses([*good[:index - 1], good[index], good[index - 1], *good[index + 1:]], "")
        for index, name in enumerate(ORDER):  # Also with numbers that fit, or as a prefix.
            shorter = good[:index] + good[index + 1:]
            self.refuses([{**report, "number": number} for number, report in enumerate(shorter)], "not exactly the expected ones")
            self.refuses(good[:index], "not exactly the expected ones")
        self.refuses(double.reports("startup"), "not exactly the expected ones")
        self.refuses(double.reports(failing=True), "the guest failed")
        self.refuses(double.reports(), "not exactly the expected ones", failing=True)

    def test_foreign_or_malformed_reports(self):
        for key, value, reason in (("run", "1" * 32, "another run"), ("number", 7, "not numbered"), ("number", True, "not numbered"), ("kind", "skipped", "invalid report"),
                                   ("boot", "x", "boot identity"), ("boot", double.BOOTS[1], "reboot sequence"), ("facts", None, "invalid report")):
            found = double.reports()
            found[1][key] = value
            self.refuses(found, reason)
        found = double.reports()
        for report in found:
            report["boot"] = double.BOOTS[0]
        self.refuses(found, "reboot sequence")
        good = [json.dumps(report).encode() for report in double.reports()]
        self.refuses([good[0][:-1] + b', "number": 0}', *good[1:]], "a member is repeated")
        self.refuses([b"{", *good[1:]], "cannot be read")
        for key, value, reason in (("virtualization", "none", "disposable guest"), ("interfaces", ["eth0", "lo"], "disposable guest"),
                                   ("debian", "12.1", "recorded system")):
            found = double.reports()
            found[0]["facts"][key] = value
            self.refuses(found, reason)

    def test_every_fact_is_needed(self):
        """Removing any single member of any observation is noticed."""
        unused = {("installation", "versions")}
        for name in FIRST + SECOND:
            for key in double.observations()[name]:
                if (name, key) not in unused:
                    found = double.reports()
                    del next(report["facts"] for report in found if report["facts"].get("name") == name)["observed"][key]
                    with self.subTest(name, key=key):
                        self.refuses(found, "")

    def test_disclosure(self):
        value = marker("alpaca-key", 1)
        self.refuses(self.changed("startup", "said", to=[value]), "a value left the guest")
        self.refuses(self.changed("startup", "said", to=["s." + "A" * 24]), "a token or key left the guest")
        self.refuses(double.reports(), "a value left the guest", console=value.encode())
        self.refuses(double.reports(), "a token or key left the guest", console=b"-----BEGIN PRIVATE KEY-----")
        for name in ("audit", "journal"):
            for index in (0, 1, 2):
                self.refuses(self.changed("leaks_and_cleanup", name, index, to=index != 2), "is in the " + name)
        for kind, extra in (("values", "/tmp/x"), ("tokens", "/srv/openbao-snapshots/x")):
            found = double.reports()
            found[-2]["facts"]["observed"]["files"][kind].append(extra)
            self.refuses(found, "file")

    def test_denials_are_the_firewalls(self):
        """A missing route or listener, a refusal, a wrong rule or silence earns no credit."""
        for index, (client, target, port, counter) in enumerate(DENIALS):
            for outcome in ("No route to host", "Network is unreachable", "Connection refused", "connected"):
                self.refuses(self.changed("network_denials", "under", index, 1, "outcome", to=outcome), f"{outcome} instead of no answer")
            for counters in ({}, {"denied_output": 1}, {counter: 0}, {counter: 2, "denied_x": 1}):
                self.refuses(self.changed("network_denials", "under", index, 1, "counters", to=counters), "counted by")
            self.refuses(self.changed("network_denials", "without", index, "outcome", to="no answer"), "no answer instead of connected")
            for place in (0, 2):  # The allowed client was not connected right before or after.
                self.refuses(self.changed("network_denials", "under", index, place, "outcome", to="no answer"), "instead of connected")
            other = "198.51.100.31" if ":" not in target else "2001:db8::31"
            for key, value in (("source", other), ("target", "198.51.100.11"), ("port", 8202), ("client", "restore")):
                self.refuses(self.changed("network_denials", "under", index, 1, key, to=value), "another source or destination")
        self.refuses(self.changed("network_denials", "quiet", to=[{}, {"denied_api": 1}]), "grew without a connection")
        self.refuses(self.changed("guest_reboot", "blocked", "outcome", to="connected"), "connected instead of no answer")

    def test_effective_configuration(self):
        rules = double.kernel()
        open_api = rules.replace("ip saddr @api_clients tcp dport 8200 accept", "tcp dport 8200 accept")
        for name, *path in (("effective_firewall", "rules", 0), ("effective_firewall", "rules", 1), ("network_denials", "rules"),
                            ("sealed_restart", "rules"), ("guest_reboot", "rules")):
            self.refuses(self.changed(name, *path, to=open_api), "other rules than the file")
            self.refuses(self.changed(name, *path, to=""), "exactly the one table")
            self.refuses(self.changed(name, *path, to=rules + "\ntable ip other {\n}"), "exactly the one table")
        for name in ("startup", "guest_reboot"):
            for path, value, reason in (
                    (("listening",), [["tcp", "0.0.0.0", 8200], ["tcp", "127.0.0.1", 8201]], "listener: "), (("listening",), [["tcp", SERVER, 8200]], "listener: "),
                    (("listening", 0, 1), SERVER, "listener: "), (("listening",), [*evidence.LISTENING, ["tcp6", "::", 8200]], "listener: "),
                    (("executable",), "other", "recorded executable"), (("namespace",), False, "another namespace"), (("dropins", "/etc/x"), "", "another drop-in"),
                    (("unit", "User"), "root", "sandbox"), (("unit", "Requires"), "", "does not need the firewall"), (("kernel", "CapEff"), "00000000000000ff", "privileges"),
                    (("kernel", "Uid"), "0", "privileges"), (("storage", "/var/lib/openbao"), "tmpfs", "data disks"), (("raft",), [], "single Raft node"),
                    (("audit",), {"file/": evidence.AUDITS["file/"]}, "effective destinations")):
                self.refuses(self.changed(name, "look", *path, to=value), reason)

    def test_tls_identities_and_policy(self):
        for name in ("another_ca", "another_name", "bare_address", "impostor", "tls12"):
            self.refuses(self.changed("trust", "attempts", name, to=[200, "TLSv1.3", "x"]), f"tls: {name} was not refused")
            self.refuses(self.changed("trust", "attempts", name, to=["certificate", "certificate has expired"]), f"tls: {name} was not refused")
        for path, value, reason in ((("attempts", "plain"), "HTTP/1.1 200 OK", "plain HTTP"), (("attempts", "accepted", 1), "TLSv1.2", "was not accepted"),
                                    (("attempts", "renewed", 2), "x", "was not accepted"), (("process", 1, "MainPID"), "701", "needed a restart")):
            self.refuses(self.changed("trust", *path, to=value), reason)
        for index in range(len(guest.DENIED)):
            self.refuses(self.changed("provisioning", "denied", index, 2, to=200), "was not refused")
        for key, value, reason in (("spent", {}, "worked twice"), ("blind", 200, "or can read"), ("sources", ["198.51.100.30"], "another client"),
                                   ("read", "permission_denied", "exact versions"), ("denied", [], "not every operation")):
            self.refuses(self.changed("provisioning", key, to=value), reason)
        swapped = double.observations()["provisioning"]["read"][::-1]
        self.refuses(self.changed("provisioning", "read", to=swapped), "exact versions")

    def test_persistence_audit_and_snapshots(self):
        for name, path, value, reason in (
                ("refused_starts", ("not_mounted", "started"), True, "the server started"), ("refused_starts", ("foreign_disk", "said"), [], "another reason"),
                ("startup", ("health",), [200, 200, 200], "one initialization"), ("startup", ("again",), 200, "one initialization"),
                ("sealed_restart", ("stopped",), {}, "served a record"), ("sealed_restart", ("sealed", 1), 200, "served a record"),
                ("sealed_restart", ("emptied", "started"), True, "emptied storage"), ("sealed_restart", ("offers", 1), [200, True, 2], "three different shares"),
                ("sealed_restart", ("health",), [200, 200, 200], "three different shares"), ("sealed_restart", ("kept", 1, "state"), "0" * 64, "changed"),
                ("audit", ("api",), 204, "API added"), ("audit", ("both",), [200, True, False], "both destinations"), ("audit", ("hashed", 0), False, "not hashed"),
                ("audit", ("rotated", 3), True, "rotation"), ("audit", ("full",), [[200, True, True]], "was not noticed"), ("audit", ("full",), [[500, False, False]], "stopped the server"),
                ("audit", ("freed", 1), False, "did not continue"), ("snapshot_and_restore", ("limits", 0), 200, "identity can read"),
                ("snapshot_and_restore", ("files", 2), double.saved(1, 2, 3), "retention"), ("snapshot_and_restore", ("files", 3), double.saved(3), "retention"),
                ("snapshot_and_restore", ("restored", "plain"), 0, "foreign keys"), ("snapshot_and_restore", ("restored", "token"), 200, "still work"),
                ("snapshot_and_restore", ("restored", "late"), 200, "not of the snapshot"), ("snapshot_and_restore", ("restored", "neighbours", "eth0"), [], "not isolated"),
                ("guest_reboot", ("active",), True, "not sealed"), ("guest_reboot", ("vault", "state"), "0" * 64, "changed"),
                ("guest_reboot", ("root",), [204, 200], "root token"), ("guest_reboot", ("administrator", 0), 200, "named administrator"), ("leaks_and_cleanup", ("left", "namespaces"), ["server"], "left in the guest"),
                ("leaks_and_cleanup", ("left", "processes"), ["openbao"], "left in the guest"), ("installation", ("access",), ["/x: not root"], "permissions"),
                ("installation", ("checks", "nft"), 1, "a tool refused"), ("installation", ("network", "server", "eth1"), [], "other interfaces"),
                ("installation", ("files", "server.hcl"), "x", "not the rendered one"), ("installation", ("packages",), {}, "other packages")):
            with self.subTest(name, path=path):
                self.refuses(self.changed(name, *path, to=value), reason)

    def test_each_remaining_condition(self):
        """Conditions that no other test isolates, each with everything else intact."""
        first, impostor, renewed = double.observations()["trust"]["issued"]
        attempts = double.observations()["trust"]["attempts"]
        private = {name: [digest, "0644", "openbao-snapshot", "openbao-snapshot"] for name, (digest, *_) in double.saved(2, 3)[0].items()}
        rest = ["deployment-id", "lost+found"]
        for name, changes, reason in (
                ("installation", {("network", ""): ["eth0", "lo"]}, "other namespaces"), ("installation", {("network", "other"): {}}, "other namespaces"),
                ("installation", {("network", "server", "eth0"): ["192.0.2.1"]}, "other addresses"),
                ("refused_starts", {("another",): {}}, "not exactly the expected ones"),
                ("trust", {("issued",): [first, first, renewed]}, "are not different"), ("trust", {("attempts",): {**attempts, "more": []}}, "another attempt"),
                ("trust", {("lifetime", 0): double.job()}, "end was not noticed"), ("trust", {("lifetime", 0): double.job(False)}, "end was not noticed"),
                ("trust", {("lifetime", 1): double.job()}, "identity was not checked"), ("trust", {("lifetime", 2): double.job(False)}, "identity was not checked"),
                ("network_denials", {("without",): [], ("under",): []}, "not every connection was tried"),
                ("sealed_restart", {("kept", 0): double.vault(1), ("kept", 1): double.vault(1)}, "a version is missing"),
                ("snapshot_and_restore", {("jobs", 3): double.job()}, "jobs did not end as expected"),
                ("snapshot_and_restore", {("files", 2): double.saved(1, 3), ("files", 3): double.saved(1, 3)}, "not the one removed"),
                ("snapshot_and_restore", {("files", 2): [private, rest], ("files", 3): [private, rest]}, "not private"),
                ("snapshot_and_restore", {("files", 3): [double.saved(2, 3)[0], [".partial", *rest]]}, "partial snapshot")):
            found = double.reports()
            for path, value in changes.items():
                place = next(report["facts"] for report in found if report["facts"].get("name") == name)["observed"]
                for key in path[:-1]:
                    place = place[key]
                place[path[-1]] = value
            with self.subTest(name, changes=list(changes)):
                self.refuses(found, reason)
        found = double.reports()
        found[ORDER.index("rebooting") + 1]["facts"]["uptime"] = 61.0
        self.refuses(found, "not a new one")
        for what, where in (("another", ["network_guest.py:9"]), ("on request", []), ("on request", ["guest.py:9"])):
            found = double.reports(failing=True)
            found[-1]["facts"].update(what=what, where=where)
            self.refuses(found, "unexpected guest failure", failing=True)


class Host(unittest.TestCase):
    """What the host starts, and what it says when it cannot. Nothing is started here."""

    def ends(self, *words, **variables):
        output, name = io.StringIO(), "integration_network.py"
        with mock.patch.object(sys, "argv", [name, *words]), mock.patch.dict(os.environ, variables), contextlib.redirect_stdout(output), \
                mock.patch.object(supervision, "Child") as child, mock.patch.object(machine.subprocess, "Popen") as start, \
                self.assertRaises(SystemExit) as end:
            runpy.run_path(str(HERE / name), run_name="__main__")
        child.assert_not_called()
        start.assert_not_called()
        text = output.getvalue() + str(end.exception.code)
        self.assertNotIn(network.VERDICT, text)
        self.assertNotIn(end.exception.code, (0, None))
        return text

    def test_a_blocked_check_says_so(self):
        for words in ((), ("pinned",)):
            text = self.ends(*words, GUEST_IMAGE="", GUEST_PACKAGES="")
            self.assertRegex(text, "NOT RUN, a real guest needs: .*GUEST_IMAGE.*GUEST_PACKAGES.*\n" + network.BLOCKED + "$")
        with mock.patch.object(machine, "lacking", return_value=[]), tempfile.TemporaryDirectory(prefix="secrets-005-") as scratch:
            self.assertIn(network.BLOCKED, self.ends("pinned", GUEST_PACKAGES=scratch))
            for package in network.PACKAGES:  # The right names with other bytes.
                Path(scratch, os.path.basename(package["path"])).write_bytes(b"invented")
            self.assertIn(network.BLOCKED, self.ends("pinned", GUEST_PACKAGES=scratch))
        self.assertIn("FAILED, the private mounts", self.ends("isolated", "pinned"))

    def test_every_scenario_is_required(self):
        self.assertEqual(sorted(network.SCENARIOS), unittest.TestLoader().getTestCaseNames(network.Network))
        self.assertEqual((guest.FIRST, guest.SECOND), (FIRST, SECOND))
        with mock.patch.object(qualification, "enter") as enter, mock.patch.object(network, "lacking", return_value=[]), \
                mock.patch.object(sys, "argv", ["integration_network.py", "pinned"]):
            network.start()
        self.assertEqual(enter.call_args.args[2:6], ("Network", network.SCENARIOS, network.VERDICT, network.rehearsal))
        self.assertRegex((ROOT / "Makefile").read_text(), r"(?m)^qualify-openbao-network:\n\t.*\\\n\t\t.* deploy/examples/openbao/integration_network.py pinned$")

    def faulty(self, name):
        """The reports that a guest with this fault would send."""
        found = double.reports(network.FAULTS[name][3])
        seen = {report["facts"].get("name"): report["facts"].get("observed") for report in found}
        if name == "permissive_firewall":
            text = network.configuration(name)[1]["nftables.conf"]
            seen["effective_firewall"]["rules"] = [double.kernel(text)] * 2
            seen["network_denials"]["rules"] = double.kernel(text)
            seen["network_denials"]["under"][0][1] = double.tried("unauthorized", SERVER, 8200)
        elif name == "wrong_certificate":
            seen["startup"].clear()
            seen["startup"].update(double.job(False, evidence.IDENTITY, "openbao-preflight: REFUSED, the certificate cannot be used"))
        elif name == "missing_audit":
            del seen["startup"]["look"]["audit"]["journal/"]
        else:
            seen["startup"]["look"]["listening"] = [["tcp", "127.0.0.1", 8201], ["tcp6", "::", 8200]]
        return found

    def outcomes(self, change=lambda mode, fault, found: found, error=None, **ended):
        """Runs the unchanged tests on invented reports; returns the names that passed."""
        def observe(mode, fault=None):
            if error:
                raise error
            found = self.faulty(fault) if fault else double.reports(failing=mode == "failing")
            digests = dict(double.DIGESTS)
            for name, text in network.configuration(fault)[1].items():
                digests["network/files/" + name] = double.digest(text)
                if fault:
                    found[1]["facts"]["observed"]["files"].update({name: double.digest(text)} if evidence.prepare.INVENTORY[name] else {})
            lines = [json.dumps(line).encode() for line in change(mode, fault, found)]
            made = {"lines": lines, "name": double.RUN, "digests": digests, "links": 0, "held": [], "disks": [(-1, -1)] * 4,
                    "process": types.SimpleNamespace(returncode=0), "channel": mock.Mock(fileno=mock.Mock(return_value=-1)), **ended}
            return types.SimpleNamespace(**made), b""
        enabled = type("Enabled", (network.Network,), {"__unittest_skip__": False})
        passed = []
        with mock.patch.object(network, "observe", observe), mock.patch.multiple(network.Network, guest=None, evidence=None, failure=None), \
                mock.patch.dict(qualification.RELEASE, binary_sha256=double.RELEASE), contextlib.redirect_stdout(io.StringIO()):
            for name in network.SCENARIOS:
                result = unittest.TestResult()
                enabled(name).run(result)
                passed += [name] * (result.wasSuccessful() and not result.skipped)
        return passed

    def test_only_good_evidence_passes(self):
        everything = list(network.SCENARIOS)
        self.assertEqual(self.outcomes(), everything)
        self.assertEqual(self.outcomes(error=machine.Broken("invented")), [])
        faults = {name for name in everything if name.startswith("test_fault_")}
        # A fault that goes unnoticed, or that something else hides, fails its own test.
        good = double.reports
        self.assertEqual(set(everything) - set(self.outcomes(lambda mode, fault, found: good(network.FAULTS[fault][3]) if fault else found)), faults)

        def broken(mode, fault, found):
            if fault:
                found[2]["facts"]["observed"]["placeholder"]["started"] = True
            return found
        self.assertEqual(set(everything) - set(self.outcomes(broken)), faults)
        self.assertLessEqual(set(self.outcomes(lambda mode, fault, found: found[:-1])), {"test_disposable_storage"})

    def test_failed_cleanup(self):
        own = {name for name in network.SCENARIOS if name.startswith(("test_fault_", "test_failed", "test_disposable"))}
        with tempfile.TemporaryFile() as disk:
            info = os.fstat(disk.fileno())
            for ended in ({"links": 1}, {"held": [3]}, {"process": types.SimpleNamespace(returncode=1)}, {"disks": [(-1, -1)]},
                          {"disks": [(-1, -1)] * 3 + [(info.st_dev, info.st_ino)]}):
                self.assertEqual(set(network.SCENARIOS) - set(self.outcomes(**ended)), own)

    def test_deadline(self):
        """A guest that says nothing more never becomes a denial or a verdict."""
        made = machine.Machine.__new__(machine.Machine)
        made.lines, made.process = [], mock.Mock()
        made.channel, other = socket.socketpair()
        with made.channel, other:
            other.sendall(b'{"kind": "started"}\n')
            self.assertRaisesRegex(machine.Broken, "did not end in time", list, made.reports(0.2))
        clock = mock.Mock(side_effect=[0, 1, 61])
        with mock.patch.object(guest.time, "monotonic", clock), mock.patch.object(guest, "counted", return_value=(None, {"denied_api": 1})):
            self.assertEqual(guest.quiet(), {"denied_api": 1})  # Bounded, and still reported as noise.

    def test_the_guest_gets_only_named_files(self):
        for name in network.PAYLOAD:
            self.assertTrue((ROOT / name).is_file(), name)
        content = {"network/plan.json": b"{}"}
        with tempfile.TemporaryFile() as bao:
            memory, _, digests = machine.pack(bao.fileno(), names=network.PAYLOAD, extra=content)
            os.close(memory)
        self.assertEqual(sorted(digests), sorted([*network.PAYLOAD, *content, "bao"]))
        line = " ".join(machine.arguments(3, 4, 5, 6, 7, {}, "0" * 32, (8, 9)))
        self.assertIn("-nic none", line)
        self.assertNotRegex(line, "virtfs|fsdev|9p|virtiofs|vhost|netdev|hostfwd|vfio|usb")
        self.assertIn("serial=data-1", line)

    def test_only_known_scripts_start(self):
        with tempfile.TemporaryDirectory(prefix="secrets-005-") as scratch:
            plan = Path(scratch, "plan")
            with mock.patch.object(disposable, "PLAN", str(plan)):
                for name in disposable.ENTRIES:
                    plan.write_text(json.dumps({"entry": name}))
                    self.assertEqual(disposable.entry(), name)
                for bad in ({}, {"entry": "adapter.py"}, {"entry": "../guest.py"}, {"entry": None}):
                    plan.write_text(json.dumps(bad))
                    self.assertRaises(disposable.Refused, disposable.entry)

    def test_nothing_runs_outside_the_guest(self):
        with mock.patch.object(guest, "build", side_effect=AssertionError("changed before the guard")), \
                mock.patch.object(guest, "command", side_effect=AssertionError("changed before the guard")):
            self.assertRaises(disposable.Refused, guest.main)
        with mock.patch.object(guest.os, "listdir", return_value=["eth0", "lo"]), mock.patch.object(guest, "command") as command:
            self.assertRaisesRegex(guest.Failed, "another network", guest.build)
        command.assert_not_called()

    def test_faults_are_refused_before_they_are_used(self):
        """prepare.py would not have let an operator install any of them."""
        for name, (file, *_) in network.FAULTS.items():
            values, files, plan = network.configuration(name)
            self.assertEqual(bool(evidence.prepare.problems(files, values)), file is not None, name)
            self.assertEqual(plan["certificate"] != values["SERVER_NAME"], file is None)


if __name__ == "__main__":
    main("NETWORK HARNESS (invented reports, nothing started)")
