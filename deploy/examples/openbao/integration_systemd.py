# SPDX-License-Identifier: Apache-2.0
"""Optional check of the whole delivery: OpenBao, systemd-creds, systemd and the collector.

Set OPENBAO_BIN to the verified `bao` and GUEST_IMAGE to the recorded Debian image, both as
absolute paths. The check starts a disposable virtual machine (machine.py) in private
namespaces. guest.py goes through the scenarios there, with one reboot, and evidence.py
judges its reports here.

With the argument `pinned` this is the mandatory qualification. Every test in SCENARIOS must
pass, and the parent must find nothing left of this run or of two that it interrupts. Only
that prints ACTUAL_OPENBAO_SYSTEMD_QUALIFIED. Where no real guest can be made, it ends with
OPENBAO_SYSTEMD_QUALIFICATION_BLOCKED and status 1. There is no substitute for the guest.
"""

import errno
import json
import os
import sys
import unittest

from evidence import Evidence, Invalid
import machine
import qualification
import supervision

VERDICT = "ACTUAL_OPENBAO_SYSTEMD_QUALIFIED"
BLOCKED = "OPENBAO_SYSTEMD_QUALIFICATION_BLOCKED"
# The qualification needs each of these to pass. Add new tests here as well.
SCENARIOS = ("test_initial_provisioning", "test_encrypted_collection", "test_credential_rotation",
             "test_vault_outage_and_sealed_restart", "test_rollback", "test_guest_reboot", "test_rejected_refreshes",
             "test_interrupted_provisioning", "test_audit_isolation_and_cleanup", "test_failed_guest",
             "test_disposable_storage")


def observe(mode):
    """Runs one guest to its end; returns the closed machine and what its console showed."""
    guest = machine.Machine(os.environ.get("GUEST_IMAGE", ""), qualification.BAO, mode)
    try:
        for _ in guest.reports():
            pass
        return guest, guest.output()
    finally:
        guest.close()


def judge(guest, console, *, failing=False):
    return Evidence(guest.lines, guest.name, guest.digests, qualification.RELEASE["binary_sha256"], console, failing=failing)


@unittest.skipUnless(qualification.isolated(), "needs the isolated child that running this file starts")
class Systemd(unittest.TestCase):
    """All scenarios share one guest, because each continues where the one before ended."""

    guest = evidence = failure = None

    def setUp(self):
        if Systemd.failure:
            self.fail(Systemd.failure)
        if Systemd.evidence is None:
            try:
                Systemd.guest, console = observe("complete")
                Systemd.evidence = judge(Systemd.guest, console)
            except (machine.Broken, Invalid) as error:  # Another guest would not do better.
                Systemd.failure = str(error)
                raise
            print("\nEVIDENCE " + json.dumps({
                "systems": self.evidence.systems, "boots": self.evidence.boots, "seconds": self.evidence.seconds,
                "image": machine.IMAGE["version"], "files": self.guest.digests, "storage": machine.filesystem()}), flush=True)

    def test_initial_provisioning(self):
        self.evidence.check("initial_provisioning")

    def test_encrypted_collection(self):
        self.evidence.check("encrypted_collection")

    def test_credential_rotation(self):
        self.evidence.check("credential_rotation")

    def test_vault_outage_and_sealed_restart(self):
        self.evidence.check("vault_outage_and_sealed_restart")

    def test_rollback(self):
        self.evidence.check("rollback")

    def test_guest_reboot(self):
        self.evidence.check("guest_reboot")

    def test_rejected_refreshes(self):
        self.evidence.check("rejected_refreshes")

    def test_interrupted_provisioning(self):
        self.evidence.check("interrupted_provisioning")

    def test_audit_isolation_and_cleanup(self):
        self.evidence.check("audit_isolation_and_cleanup")

    def test_failed_guest(self):
        """A guest that fails midway ends by itself, leaves nothing and proves nothing."""
        guest, console = observe("failing")
        judge(guest, console, failing=True)
        self.released(guest)

    def test_disposable_storage(self):
        self.released(self.guest)

    def released(self, guest):
        """The machine has ended, and nobody has its disk open, which never had a name."""
        self.assertEqual((guest.links, guest.held, guest.process.returncode), (0, [], 0))
        self.assertEqual(guest.channel.fileno(), -1)
        for number in os.listdir("/proc/self/fd"):
            try:
                info = os.fstat(int(number))
            except OSError as error:
                if error.errno == errno.EBADF:  # The listing's own descriptor is gone.
                    continue
                raise
            self.assertNotEqual((info.st_dev, info.st_ino), guest.disk, "guest disk still open")


def rehearsal(ready):
    """Runs a guest that provisions again and again until the parent ends this process."""
    guest = machine.Machine(os.environ["GUEST_IMAGE"], qualification.BAO, "interrupted")
    try:
        for line in guest.reports():
            if json.loads(line)["kind"] == "ready":
                ready(supervision.READY, server=guest.process.pid)
    except machine.Broken:
        pass
    finally:
        guest.close()


def start():
    if sys.argv[1:] in ([], ["pinned"]):
        missing = machine.lacking(os.environ.get("GUEST_IMAGE", ""))
        if missing:
            sys.exit(f"OpenBao and systemd qualification: NOT RUN, a real guest needs: {', '.join(missing)}\n{BLOCKED}")
    qualification.enter(__file__, "disposable Debian 13 guest with systemd", "Systemd", SCENARIOS, VERDICT, rehearsal,
                        inputs=("GUEST_IMAGE",))


if __name__ == "__main__":
    start()
