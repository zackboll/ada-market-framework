# SPDX-License-Identifier: Apache-2.0
"""Optional check of the TrueNAS VM's configuration on an isolated network.

Set OPENBAO_BIN to the verified `bao`, GUEST_IMAGE to the recorded Debian image and
GUEST_PACKAGES to a directory with the packages in guest-packages.json, all as absolute
paths. The files of truenas-vm/ are rendered here with invented values and run in a
disposable virtual machine without a network device. network_guest.py makes the networks
inside it, and network_evidence.py judges its reports here.

With the argument `pinned` this is the mandatory qualification. Every test in SCENARIOS must
pass: the complete run, a run for each deliberate fault, which has to be noticed for the right
reason, and the cleanup. Only that prints ACTUAL_OPENBAO_NETWORK_QUALIFIED. Where no real
guest can be made, it ends with OPENBAO_NETWORK_QUALIFICATION_BLOCKED and status 1.

No TrueNAS system takes part, and no verdict here is about one.
"""

import errno
import hashlib
import json
import os
from pathlib import Path
import sys
import unittest

import machine
from network_evidence import FIRST, SECOND, Evidence, Invalid
import qualification
import supervision
from synthetic import HERE

sys.path.insert(0, str(HERE / "truenas-vm"))
import prepare  # noqa: E402

VERDICT = "ACTUAL_OPENBAO_NETWORK_QUALIFIED"
BLOCKED = "OPENBAO_NETWORK_QUALIFICATION_BLOCKED"
PACKAGES = json.loads((HERE / "guest-packages.json").read_text())["packages"]
DISKS = (256 << 20, 64 << 20, 64 << 20)  # Raft, audit and snapshots.
PAYLOAD = tuple(machine.EXAMPLE + name for name in (
    "adapter.py", "disposable.py", "guest.py", "integration_persistence.py", "isolation.py", "network_guest.py",
    "openbao-release.json", "policies/marketdata-provisioner.hcl", "provisioning.py", "qualification.py", "supervision.py",
    "synthetic.py", "test_provisioning.py", "test_systemd_creds.py", "truenas-vm/prepare.py",
    "truenas-vm/policies/administrator.hcl", "truenas-vm/policies/marketdata-writer.hcl", "truenas-vm/policies/openbao-snapshot.hcl")) + (
    "services/market_data/tests/test_data_access.py", "providers/alpaca/tests/https_fixture.py")
# Addresses that are reserved for documentation, and a name that nothing resolves.
WORKSHEET = """\
SERVER_NAME=vault.openbao.test
SERVER_IPV4=198.51.100.10
NODE_ID=synthetic-1
DEPLOYMENT_ID=synthetic-2026
API_CLIENTS=198.51.100.20
ADMIN_CLIENTS=198.51.100.20
DNS_SERVERS=198.51.100.53
NTP_SERVERS=198.51.100.123
SNAPSHOT_CALENDAR=*-*-* 03:15:00
SNAPSHOT_KEEP=2
AUDIT_ROTATIONS=90
CERTIFICATE_DAYS=30
"""
AUDIT = '\naudit "syslog" "journal" {\n  options {\n    facility = "AUTH"\n    tag      = "openbao-audit"\n  }\n}\n'
# A fault replaces one text in one file (or the name in the certificate) and ends after a scenario.
FAULTS = {
    "permissive_firewall": ("nftables.conf", "ip saddr @api_clients tcp dport 8200 accept", "tcp dport 8200 accept", "network_denials"),
    "wrong_certificate": (None, "vault.openbao.test", "other.openbao.test", "startup"),
    "missing_audit": ("server.hcl", AUDIT, "", "startup"),
    "broad_listener": ("server.hcl", 'address         = "198.51.100.10:8200"', 'address         = "[::]:8200"', "startup"),
}
# The qualification needs each of these to pass. Add new tests here as well.
SCENARIOS = (*("test_" + name for name in FIRST + SECOND), *("test_fault_" + name for name in FAULTS),
             "test_failed_guest", "test_disposable_storage")


def packages(directory):
    """Reads the recorded packages; raises OSError or Broken. Only these bytes are used."""
    found = {}
    for package in PACKAGES:
        name = os.path.basename(package["path"])
        found[name] = machine.regular(Path(directory) / name)
        if hashlib.sha256(found[name]).hexdigest() != package["sha256"]:
            raise machine.Broken(f"{name} is not the recorded package")
    return found


def lacking():
    found = machine.lacking(os.environ.get("GUEST_IMAGE", ""), programs=())
    directory = os.environ.get("GUEST_PACKAGES", "")
    try:
        if not os.path.isabs(directory):
            raise machine.Broken("no absolute path")
        packages(directory)
    except (OSError, machine.Broken):
        found.append("GUEST_PACKAGES, a directory with the packages of guest-packages.json")
    return found


def configuration(fault=None):
    """Renders the templates as an operator would. Returns the worksheet's values, the files and
    the plan for the guest. A fault is put in after the check that would refuse it."""
    values = prepare.site(WORKSHEET)
    files = prepare.render(values)
    refused = prepare.problems(files, values)
    if refused:
        raise machine.Broken("the templates are refused: " + "; ".join(refused))
    plan = {"deployment": values["DEPLOYMENT_ID"], "certificate": values["SERVER_NAME"], "last": None}
    if fault:
        name, good, bad, plan["last"] = FAULTS[fault]
        text = files[name] if name else plan["certificate"]
        if text.count(good) != 1:
            raise machine.Broken("the fault does not fit the template")
        if name:
            files[name] = text.replace(good, bad)
        else:
            plan["certificate"] = bad
    return values, files, plan


def observe(mode, fault=None):
    """Runs one guest to its end; returns the closed machine and what its console showed."""
    _, files, plan = configuration(fault)
    extra = {**{"network/files/" + name: text.encode() for name, text in files.items()},
             **{"network/packages/" + name: content for name, content in packages(os.environ["GUEST_PACKAGES"]).items()},
             "network/plan.json": json.dumps(plan).encode()}
    guest = machine.Machine(os.environ.get("GUEST_IMAGE", ""), qualification.BAO, mode, "network_guest.py", PAYLOAD, extra, DISKS)
    try:
        for line in guest.reports():
            if mode == "interrupted" and json.loads(line)["kind"] == "ready":
                observe.ready(guest)
        return guest, guest.output()
    finally:
        guest.close()


def judge(guest, console, fault=None, *, failing=False):
    values, files, plan = configuration(fault)
    return Evidence(guest.lines, guest.name, guest.digests, qualification.RELEASE["binary_sha256"], console, files, values,
                    last=plan["last"], failing=failing)


def released(test, guest):
    """The machine has ended, and nobody has one of its disks open, which never had a name."""
    test.assertEqual((guest.links, guest.held, guest.process.returncode, guest.channel.fileno()), (0, [], 0, -1))
    test.assertEqual(len(guest.disks), 1 + len(DISKS))
    for number in os.listdir("/proc/self/fd"):
        try:
            info = os.fstat(int(number))
        except OSError as error:
            if error.errno == errno.EBADF:  # The listing's own descriptor is gone.
                continue
            raise
        test.assertNotIn((info.st_dev, info.st_ino), guest.disks, "guest disk still open")


@unittest.skipUnless(qualification.isolated(), "needs the isolated child that running this file starts")
class Network(unittest.TestCase):
    """The scenarios share one guest, because each continues where the one before ended. Each
    fault has a guest of its own."""

    guest = evidence = failure = None

    def scenario(self, name):
        if Network.failure:
            self.fail(Network.failure)
        if Network.evidence is None:
            try:
                Network.guest, console = observe("complete")
                Network.evidence = judge(Network.guest, console)
            except (machine.Broken, Invalid) as error:  # Another guest would not do better.
                Network.failure = str(error)
                raise
            print("\nEVIDENCE " + json.dumps({
                "systems": self.evidence.systems, "boots": self.evidence.boots, "seconds": self.evidence.seconds,
                "image": machine.IMAGE["version"], "files": self.guest.digests, "storage": machine.filesystem(),
                "resources": self.evidence.observed["snapshot_and_restore"]["resources"],
                "denials": self.evidence.observed["network_denials"]}), flush=True)
        self.evidence.check(name)

    def fault(self, name, scenario, reason):
        """The run is good up to the fault, which is then refused for exactly this reason."""
        guest, console = observe("complete", name)
        found = judge(guest, console, name)
        for before in FIRST[:FIRST.index(scenario)]:
            if before != "effective_firewall" or name != "permissive_firewall":
                found.check(before)
        with self.assertRaises(Invalid) as caught:
            found.check(scenario)
        self.assertIn(reason, str(caught.exception))
        released(self, guest)
        print(f"\nFAULT {name}: {caught.exception}", flush=True)
        return found

    def test_installation(self):
        self.scenario("installation")

    def test_refused_starts(self):
        self.scenario("refused_starts")

    def test_startup(self):
        self.scenario("startup")

    def test_trust(self):
        self.scenario("trust")

    def test_provisioning(self):
        self.scenario("provisioning")

    def test_effective_firewall(self):
        self.scenario("effective_firewall")

    def test_network_denials(self):
        self.scenario("network_denials")

    def test_sealed_restart(self):
        self.scenario("sealed_restart")

    def test_audit(self):
        self.scenario("audit")

    def test_snapshot_and_restore(self):
        self.scenario("snapshot_and_restore")

    def test_guest_reboot(self):
        self.scenario("guest_reboot")

    def test_leaks_and_cleanup(self):
        self.scenario("leaks_and_cleanup")

    def test_fault_permissive_firewall(self):
        """Both the rules and the connection itself show it."""
        found = self.fault("permissive_firewall", "network_denials",
                           "unauthorized to 198.51.100.10 port 8200: connected instead of no answer")
        with self.assertRaisesRegex(Invalid, "firewall: the API is open to "):
            found.check("effective_firewall")

    def test_fault_wrong_certificate(self):
        self.fault("wrong_certificate", "startup", "certificate identity: not issued for vault.openbao.test")

    def test_fault_missing_audit(self):
        self.fault("missing_audit", "startup", "audit: the effective destinations are ['file/']")

    def test_fault_broad_listener(self):
        self.fault("broad_listener", "startup", "listener: the server listens on")

    def test_failed_guest(self):
        """A guest that fails midway ends by itself, leaves nothing and proves nothing."""
        guest, console = observe("failing")
        found = judge(guest, console, failing=True)
        for name in FIRST[:FIRST.index("startup") + 1]:
            found.check(name)
        released(self, guest)

    def test_disposable_storage(self):
        released(self, self.guest)


def rehearsal(ready):
    """Runs a guest that writes again and again until the parent ends this process."""
    observe.ready = lambda guest: ready(supervision.READY, server=guest.process.pid)
    try:
        observe("interrupted")
    except machine.Broken:
        pass


def start():
    if sys.argv[1:] in ([], ["pinned"]):
        missing = lacking()
        if missing:
            sys.exit(f"OpenBao network qualification: NOT RUN, a real guest needs: {', '.join(missing)}\n{BLOCKED}")
    qualification.enter(__file__, "disposable Debian 13 guest with isolated networks", "Network", SCENARIOS, VERDICT, rehearsal,
                        inputs=("GUEST_IMAGE", "GUEST_PACKAGES"))


if __name__ == "__main__":
    start()
