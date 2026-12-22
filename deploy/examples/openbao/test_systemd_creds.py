# SPDX-License-Identifier: Apache-2.0
"""Actual systemd-creds evidence, using a throwaway host key.

The tests run as root of a new user namespace. Empty tmpfs mounts hide the
host's /var/lib/systemd (its credential key) and /run (its service manager), and
the network namespace has no usable interface. Nothing outlives the process.
"""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from provisioning import NAMES, ProvisioningError, Store, provision
from synthetic import ENV, leaked, main, marker, response, run

TITLE = "ACTUAL systemd-creds (disposable key, private namespaces)"
KEY_DIRECTORY = Path("/var/lib/systemd")
ISOLATE = ["unshare", "--user", "--map-root-user", "--mount", "--net", "--propagation", "private"]
HIDE = "mount -t tmpfs -o mode=0755 tmpfs /var/lib/systemd && mount -t tmpfs -o mode=0755 tmpfs /run"


class SystemdSealer:
    """Passes values on stdin and stdout only; keeps the tool's stderr out of errors."""

    def seal(self, name, value):
        return self._call("encrypt", "--with-key=host", name, value.encode(), "sealing_failed")

    def unseal(self, name, sealed):
        return self._call("decrypt", "--newline=no", name, sealed, "unsealing_failed").decode()

    def _call(self, command, option, name, data, category):
        result = run(["systemd-creds", command, option, "--name=" + name, "-", "-"], data)
        if result.returncode or leaked(result.stderr):
            raise ProvisioningError(category)
        return result.stdout


class SystemdCreds(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(dir="/run")
        self.addCleanup(scratch.cleanup)
        self.sealer = SystemdSealer()
        self.store = Store(scratch.name, self.sealer)

    def refuses(self, name, sealed):
        with self.assertRaises(ProvisioningError) as caught:
            self.sealer.unseal(name, sealed)
        self.assertEqual(caught.exception.category, "unsealing_failed")

    def test_round_trip_and_name_binding(self):
        for name, other in (NAMES, NAMES[::-1]):
            sealed = self.sealer.seal(name, marker(name, 1))
            self.assertFalse(leaked(sealed))
            self.assertTrue(self.sealer.unseal(name, sealed) == marker(name, 1))
            self.refuses(other, sealed)

    def test_damage_and_another_host_key(self):
        name = NAMES[0]
        sealed = self.sealer.seal(name, marker(name, 1))
        middle = len(sealed) // 2
        self.refuses(name, sealed[:middle] + (b"A" if sealed[middle:middle + 1] != b"A" else b"B")
                     + sealed[middle + 1:])
        key = KEY_DIRECTORY / "credential.secret"
        saved = key.rename(key.with_name("saved"))
        self.sealer.seal(name, marker(name, 2))  # Creates a different host key.
        self.refuses(name, sealed)
        saved.replace(key)
        self.assertTrue(self.sealer.unseal(name, sealed) == marker(name, 1))

    def test_pair_rotation_and_rollback(self):
        for version in (1, 2):
            provision(lambda path, wanted: response(wanted), version, self.store)
        self.assertEqual(self.store.verify(self.store.live)["version"], 2)
        self.store.rollback()
        self.assertEqual(self.store.verify(self.store.live)["version"], 1)
        for name in NAMES:
            sealed = (self.store.live / (name + ".cred")).read_bytes()
            self.assertTrue(self.sealer.unseal(name, sealed) == marker(name, 1))


if __name__ == "__main__":
    if sys.argv[1:] == ["isolated"]:
        # Refuse to continue unless the host's key directory is really hidden.
        if os.listdir(KEY_DIRECTORY) or os.listdir("/run") or not os.path.ismount(KEY_DIRECTORY):
            sys.exit(TITLE + ": FAILED, the host key directory is visible")
        main(TITLE)
    if not (shutil.which("systemd-creds") and shutil.which("unshare")):
        print(TITLE + ": NOT RUN, systemd-creds or unshare is missing")
    elif subprocess.run([*ISOLATE, "sh", "-c", HIDE], env=ENV, capture_output=True).returncode:
        print(TITLE + ": NOT RUN, private namespaces are unavailable")
    else:
        sys.exit(subprocess.run([*ISOLATE, "sh", "-c", HIDE + ' && exec "$@"', "sh", sys.executable, "-B",
                                 __file__, "isolated"], env=ENV).returncode)
