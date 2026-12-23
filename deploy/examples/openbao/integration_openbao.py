# SPDX-License-Identifier: Apache-2.0
"""Optional check of the policy and rotation against a disposable OpenBao.

Set OPENBAO_BIN to the absolute path of a reviewed `bao` executable. There is no
address option: the script starts its own in-memory dev server inside a private
network namespace, where only that server is reachable, and ends it afterwards.
Imported or selected in any other way, the tests are skipped before any setup.

The result says that the supplied executable passed. Whether that was OpenBao is
for whoever supplied it to establish.
"""

import fcntl
import http.client
import json
import os
from pathlib import Path
import secrets
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest

import isolation
from provisioning import KV_PATH, NAMES, ProvisioningError, Store, provision
from synthetic import ENV, HERE, MemorySealer, leaked, main, marker

TITLE = "SUPPLIED bao executable (disposable dev server, private namespaces)"
HIDDEN = ("/run",)
ISOLATED = isolation.verified(*HIDDEN) and [name for _, name in socket.if_nameindex()] == ["lo"]
MOUNT, RECORD = KV_PATH.split("/data/")
POLICY = "marketdata-provisioner"


def loopback_up():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        request = struct.pack("16sh14x", b"lo", 0x1)  # IFF_UP
        fcntl.ioctl(sock, 0x8914, request)  # SIOCSIFFLAGS


@unittest.skipUnless(ISOLATED, "needs the isolated child that running this file starts")
class OpenBao(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="secrets-001-")
        self.addCleanup(scratch.cleanup)
        self.scratch = Path(scratch.name)
        self.root = secrets.token_hex(16)
        with open(self.scratch / "server.log", "wb") as log:
            server = subprocess.Popen(
                [os.environ["OPENBAO_BIN"], "server", "-dev", "-dev-no-store-token",
                 "-dev-listen-address=127.0.0.1:8200"], stdout=log, stderr=log,
                env={**ENV, "HOME": scratch.name, "BAO_DEV_ROOT_TOKEN_ID": self.root})
        self.addCleanup(server.wait)
        self.addCleanup(server.kill)
        self.server = server
        self.ready("sys/health")
        self.admin("POST", "sys/mounts/" + MOUNT, {"type": "kv", "options": {"version": "2"}})
        self.ready(MOUNT + "/config")  # A new KV v2 mount can refuse requests briefly.
        policy = (HERE / "policies/marketdata-provisioner.hcl").read_text()
        self.admin("PUT", "sys/policies/acl/" + POLICY, {"policy": policy})
        reply = self.admin("POST", "auth/token/create", {
            "policies": [POLICY], "no_default_policy": True, "ttl": "5m", "renewable": False})
        self.assertEqual(reply["auth"]["policies"], [POLICY])
        self.token = reply["auth"]["client_token"]

    def ready(self, path):
        deadline = time.monotonic() + 20
        while True:
            try:
                if self.call("GET", path, token=self.root)[0] == 200:
                    return
            except OSError:
                pass
            self.assertIsNone(self.server.poll(), "the dev server ended")
            self.assertLess(time.monotonic(), deadline, "the dev server is not ready")
            time.sleep(0.1)

    def call(self, method, path, body=None, token=None):
        connection = http.client.HTTPConnection("127.0.0.1", 8200, timeout=10)
        try:
            connection.request(method, "/v1/" + path, None if body is None else json.dumps(body),
                               {"X-Vault-Token": token} if token else {})
            reply = connection.getresponse()
            return reply.status, reply.read()
        finally:
            connection.close()

    def admin(self, method, path, body=None):
        status, reply = self.call(method, path, body, self.root)
        self.assertIn(status, (200, 204), path)
        return json.loads(reply) if reply else None

    def write(self, version):
        """Writes one version with check-and-set; both fields travel together."""
        self.admin("POST", KV_PATH, {"options": {"cas": version - 1},
                                     "data": {name: marker(name, version) for name in NAMES}})

    def fetch(self, path, version):
        return self.call("GET", f"{path}?version={version}", token=self.token)

    def rejects(self, category, version, store):
        with self.assertRaises(ProvisioningError) as caught:
            provision(self.fetch, version, store)
        self.assertEqual(caught.exception.category, category)

    def test_policy(self):
        self.write(1)
        self.admin("POST", KV_PATH + "-other", {"data": {"x": "invented"}})
        self.assertEqual(self.fetch(KV_PATH, 1)[0], 200)
        data = {"data": {name: "x" for name in NAMES}}
        versions = {"versions": [1]}
        parent = RECORD.rpartition("/")[0]
        for method, path, body in (
            ("POST", KV_PATH, data), ("DELETE", KV_PATH, None),
            ("GET", KV_PATH + "-other", None), ("GET", KV_PATH + "/child", None),
            ("GET", f"{MOUNT}/metadata/{RECORD}", None), ("DELETE", f"{MOUNT}/metadata/{RECORD}", None),
            ("LIST", f"{MOUNT}/metadata/{parent}", None), ("POST", f"{MOUNT}/metadata/{RECORD}", {}),
            ("POST", f"{MOUNT}/delete/{RECORD}", versions), ("POST", f"{MOUNT}/undelete/{RECORD}", versions),
            ("POST", f"{MOUNT}/destroy/{RECORD}", versions), ("GET", MOUNT + "/config", None),
            ("GET", "sys/mounts", None), ("GET", "auth/token/lookup-self", None),
            ("POST", "auth/token/create", {}),
        ):
            with self.subTest(method=method, path=path):
                self.assertEqual(self.call(method, path, body, self.token)[0], 403)

    def test_rotation_deletion_and_revocation(self):
        store = Store(self.scratch, MemorySealer())
        self.write(1)
        provision(self.fetch, 1, store)
        self.write(2)
        provision(self.fetch, 1, store)  # An old version stays readable by number.
        provision(self.fetch, 2, store)
        self.assertEqual(store.verify(store.live)["version"], 2)
        self.rejects("version_not_found", 3, store)
        self.admin("POST", f"{MOUNT}/delete/{RECORD}", {"versions": [1]})
        self.rejects("version_deleted", 1, store)
        self.admin("POST", f"{MOUNT}/destroy/{RECORD}", {"versions": [1]})
        self.rejects("version_destroyed", 1, store)
        self.admin("POST", "auth/token/revoke", {"token": self.token})
        self.rejects("permission_denied", 2, store)
        self.assertEqual(store.verify(store.live)["version"], 2)
        self.assertFalse(leaked((self.scratch / "server.log").read_bytes()))


if __name__ == "__main__":
    binary = os.environ.get("OPENBAO_BIN", "")
    if sys.argv[1:] == ["isolated"]:
        if not ISOLATED:
            sys.exit(TITLE + ": FAILED, the private mounts or network are missing")
        loopback_up()
        main(TITLE)
    if not (os.path.isabs(binary) and os.access(binary, os.X_OK)):
        sys.exit(TITLE + ": NOT RUN, set OPENBAO_BIN to an absolute path")
    status = isolation.launch(__file__, HIDDEN, "--pid", "--fork", "--kill-child",
                              env={**ENV, "OPENBAO_BIN": binary})
    sys.exit(TITLE + ": NOT RUN, private namespaces are unavailable" if status is None else status)
