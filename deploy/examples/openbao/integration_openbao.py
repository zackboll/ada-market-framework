# SPDX-License-Identifier: Apache-2.0
"""Optional check of the policy and rotation against a disposable OpenBao.

Set OPENBAO_BIN to the absolute path of a verified `bao` executable. There is no
address option: the script starts its own in-memory dev server inside a private
network namespace, where only that server is reachable, and ends it afterwards.
Imported or selected in any other way, the tests are skipped before any setup.

With the argument `pinned` this is the mandatory qualification. The isolated child
runs only an executable with the digest recorded in openbao-release.json, every test
in SCENARIOS must pass, and nothing may be skipped. Only that prints
ACTUAL_OPENBAO_QUALIFIED. Without the argument the run is exploratory: it takes any
executable, and its result always says UNQUALIFIED.
"""

import fcntl
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest

import isolation
from provisioning import KV_PATH, NAMES, Pair, Store, parse_response, provision
from synthetic import ENV, HERE, TOKENS, MemorySealer, leaked, main, marker, response
from test_provisioning import Case, snapshot

SETTING = " (disposable dev server, private namespaces)"
RELEASE = json.loads((HERE / "openbao-release.json").read_text())
EXPLORATION = "SUPPLIED bao executable, UNQUALIFIED" + SETTING
QUALIFICATION = f"OpenBao {RELEASE['version']} qualification" + SETTING
# The qualification needs each of these to pass. Add new tests here as well.
SCENARIOS = ("test_policy", "test_versioned_records", "test_rotation_deletion_and_revocation",
             "test_outage_keeps_the_generation", "test_approle_as_documented", "test_cleanup")
HIDDEN = ("/run",)
ISOLATED = isolation.verified(*HIDDEN) and [name for _, name in socket.if_nameindex()] == ["lo"]
MOUNT, RECORD = KV_PATH.split("/data/")
POLICY = "marketdata-provisioner"
BAO = None  # Descriptor of the sealed executable; set only in the isolated child.


def pinned(path):
    """Whether the file is the executable of the recorded release."""
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest() == RELEASE["binary_sha256"]


def sealed(path):
    """Copies the file into memory that can no longer change and returns its
    descriptor. The copy is what gets checked and run, so replacing the file
    between the check and a launch has no effect."""
    copy = os.memfd_create("bao", os.MFD_CLOEXEC | os.MFD_ALLOW_SEALING)
    with open(path, "rb") as source, open(copy, "wb", closefd=False) as target:
        shutil.copyfileobj(source, target, 1 << 20)
    fcntl.fcntl(copy, fcntl.F_ADD_SEALS, fcntl.F_SEAL_WRITE | fcntl.F_SEAL_GROW
                | fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_SEAL)
    return copy


def loopback_up():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        request = struct.pack("16sh14x", b"lo", 0x1)  # IFF_UP
        fcntl.ioctl(sock, 0x8914, request)  # SIOCSIFFLAGS


@unittest.skipUnless(ISOLATED, "needs the isolated child that running this file starts")
class OpenBao(Case):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="secrets-001-")
        self.addCleanup(scratch.cleanup)
        self.scratch = Path(scratch.name)
        self.root = secrets.token_hex(16)
        TOKENS.add(self.root)
        # By default the API may not create audit devices, so the configuration does.
        self.audit = self.scratch / "audit.log"
        (self.scratch / "audit.hcl").write_text(
            f'audit "file" "scratch" {{\n  options {{ file_path = "{self.audit}" }}\n}}\n')
        with open(self.scratch / "server.log", "wb") as log:
            self.server = subprocess.Popen(
                [f"/proc/self/fd/{BAO}", "server", "-dev", "-dev-no-store-token",
                 "-dev-listen-address=127.0.0.1:8200", f"-config={self.scratch / 'audit.hcl'}"],
                stdout=log, stderr=log, pass_fds=(BAO,),
                env={**ENV, "HOME": scratch.name, "BAO_DEV_ROOT_TOKEN_ID": self.root})
        self.addCleanup(self.stop)
        self.ready("sys/health")
        self.admin("POST", "sys/mounts/" + MOUNT, {"type": "kv", "options": {"version": "2"}})
        self.ready(MOUNT + "/config")  # A new KV v2 mount can refuse requests briefly.
        policy = (HERE / "policies/marketdata-provisioner.hcl").read_text()
        self.admin("PUT", "sys/policies/acl/" + POLICY, {"policy": policy})
        self.token = self.issue()
        self.store = Store(self.scratch, MemorySealer())

    def tearDown(self):
        """Requires the server's own files to be free of values and client tokens."""
        log = (self.scratch / "server.log").read_bytes()
        # The dev server prints its root token and unseal key into this file.
        TOKENS.update(key.decode() for key in re.findall(rb"Unseal Key: (\S+)", log))
        audit = self.audit.read_bytes()
        self.assertIn(KV_PATH.encode(), audit)
        self.assertFalse(leaked(log) or leaked(audit))
        for token in TOKENS:
            self.assertFalse(token.encode() in audit, "a token is in the audit log")
        self.assertFalse(self.token.encode() in log, "the client token is in the server log")

    def stop(self):
        self.server.kill()
        self.server.wait()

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

    def call(self, method, path, body=None, token=None, headers=()):
        connection = http.client.HTTPConnection("127.0.0.1", 8200, timeout=10)
        try:
            connection.request(method, "/v1/" + path, None if body is None else json.dumps(body),
                               {**({"X-Vault-Token": token} if token else {}), **dict(headers)})
            reply = connection.getresponse()
            return reply.status, reply.read()
        finally:
            connection.close()

    def admin(self, method, path, body=None, headers=()):
        status, reply = self.call(method, path, body, self.root, headers)
        self.assertIn(status, (200, 204), path)
        return json.loads(reply) if reply else None

    def issue(self):
        """Issues a token that has only the example policy."""
        reply = self.admin("POST", "auth/token/create", {
            "policies": [POLICY], "no_default_policy": True, "ttl": "5m", "renewable": False})
        TOKENS.add(reply["auth"]["client_token"])
        self.assertEqual(reply["auth"]["policies"], [POLICY])
        return reply["auth"]["client_token"]

    def write(self, version, values=None):
        """Writes one version with check-and-set; both fields travel together."""
        reply = self.admin("POST", KV_PATH, {
            "options": {"cas": version - 1},
            "data": {name: marker(name, values or version) for name in NAMES}})
        self.assertEqual(reply["data"]["version"], version)

    def change(self, operation, version):
        self.admin("POST", f"{MOUNT}/{operation}/{RECORD}", {"versions": [version]})

    def settings(self, **settings):
        self.admin("POST", f"{MOUNT}/metadata/{RECORD}", settings)

    def fetch(self, path, version):
        return self.call("GET", f"{path}?version={version}", token=self.token)

    def holds(self, pair, values):
        """Requires both fields to come from one written pair."""
        for name in NAMES:
            self.assertTrue(pair.value(name) == marker(name, values))

    def refused(self, category, version):
        """Requires a failed refresh that changes no byte of the store."""
        before = snapshot(self.store.live)
        self.rejects(category, provision, self.fetch, version, self.store)
        self.assertEqual(snapshot(self.store.live), before)
        self.assertFalse(self.store.staging.exists())

    def serves(self, version, directory=None):
        pair = Pair(version, *(marker(name, version) for name in NAMES))
        self.assertEqual(self.store.verify(directory or self.store.live, pair)["version"], version)

    def test_policy(self):
        self.write(1)
        other = {"data": {"x": "invented"}}
        unrelated = [KV_PATH + "-other", KV_PATH + "/child", *(f"{MOUNT}/data/{record}" for record in (
            "unrelated", "marketdata/other/synthetic-paper", "marketdata/alpaca/synthetic-live",
            "trading/alpaca/synthetic-paper"))]
        for path in unrelated:
            self.admin("POST", path, other)
        self.assertEqual(self.fetch(KV_PATH, 1)[0], 200)
        data = {"data": {name: "x" for name in NAMES}}
        versions = {"versions": [1]}
        parent = RECORD.rpartition("/")[0]
        merge = {"Content-Type": "application/merge-patch+json"}
        for method, path, body, *headers in (
            ("POST", KV_PATH, data), ("PUT", KV_PATH, data), ("DELETE", KV_PATH, None),
            ("PATCH", KV_PATH, data, merge), ("LIST", KV_PATH, None), ("GET", KV_PATH + "?list=true", None),
            *(("GET", path, None) for path in unrelated), ("GET", KV_PATH.upper(), None),
            ("GET", f"{MOUNT}/metadata/{RECORD}", None), ("DELETE", f"{MOUNT}/metadata/{RECORD}", None),
            ("LIST", f"{MOUNT}/metadata/{parent}", None), ("POST", f"{MOUNT}/metadata/{RECORD}", {}),
            ("SCAN", f"{MOUNT}/metadata/", None), ("GET", f"{MOUNT}/subkeys/{RECORD}", None),
            ("POST", f"{MOUNT}/delete/{RECORD}", versions), ("POST", f"{MOUNT}/undelete/{RECORD}", versions),
            ("POST", f"{MOUNT}/destroy/{RECORD}", versions), ("GET", MOUNT + "/config", None),
            ("GET", "sys/mounts", None), ("GET", "sys/policies/acl/" + POLICY, None),
            ("POST", "sys/capabilities-self", {"paths": [KV_PATH]}), ("GET", "cubbyhole/x", None),
            ("GET", "auth/token/lookup-self", None), ("POST", "auth/token/revoke-self", None),
            ("POST", "auth/token/renew-self", {}), ("POST", "auth/token/create", {}),
        ):
            with self.subTest(method=method, path=path):
                self.assertEqual(self.call(method, path, body, self.token, *headers)[0], 403)
        self.holds(parse_response(*self.fetch(KV_PATH, 1), 1), 1)  # Nothing above had an effect.
        # The tested default: not even the administrator adds an audit device this way.
        device = {"type": "file", "options": {"file_path": str(self.scratch / "second.log")}}
        status, reply = self.call("PUT", "sys/audit/second", device, self.root)
        self.assertEqual((status, b"via API" in reply), (400, True))
        self.assertEqual(list(self.admin("GET", "sys/audit")["data"]), ["scratch/"])
        # Known disclosure: any token with access to a mount can read its settings.
        status, reply = self.call("GET", "sys/internal/ui/mounts", token=self.token)
        self.assertEqual((status, list(json.loads(reply)["data"]["secret"])), (200, [MOUNT + "/"]))

    def test_versioned_records(self):
        self.assertEqual(self.admin("GET", "sys/mounts")["data"][MOUNT + "/"]["options"], {"version": "2"})
        self.rejects("version_not_found", parse_response, *self.fetch(KV_PATH, 1), 1)  # No record yet.
        for version in (1, 2):
            self.write(version)
        stale = {"options": {"cas": 1}, "data": {name: marker(name, 3) for name in NAMES}}
        self.assertEqual(self.call("POST", KV_PATH, stale, self.root)[0], 400)
        for version in (1, 2):
            self.holds(parse_response(*self.fetch(KV_PATH, version), version), version)
        found, mock = (json.loads(reply[1]) for reply in (self.fetch(KV_PATH, 2), response(2)))
        for part in (lambda reply: reply, lambda reply: reply["data"], lambda reply: reply["data"]["metadata"]):
            self.assertEqual(sorted(part(found)), sorted(part(mock)))  # The fixture has the real members.
        # These select the latest version, so provision() must not send them.
        for version in (0, -1):
            status, reply = self.fetch(KV_PATH, version)
            self.assertEqual((status, json.loads(reply)["data"]["metadata"]["version"]), (200, 2))
        self.assertEqual(self.fetch(KV_PATH, 2**63 - 1)[0], 404)
        self.assertEqual(self.fetch(KV_PATH, 2**63)[0], 500)

        self.settings(delete_version_after="1h", custom_metadata={"note": "invented"})
        self.write(3)
        status, reply = self.fetch(KV_PATH, 3)
        self.assertEqual((status, json.loads(reply)["data"]["metadata"]["custom_metadata"]),
                         (200, {"note": "invented"}))
        self.rejects("version_deleted", parse_response, status, reply, 3)  # Scheduled.
        self.settings(delete_version_after="0s", max_versions=1)
        self.write(4, values=1)
        self.holds(parse_response(*self.fetch(KV_PATH, 4), 4), 1)
        for version in (1, 2, 3):  # Removed by max_versions, without a trace.
            self.rejects("version_not_found", parse_response, *self.fetch(KV_PATH, version), version)
        # Deleting the metadata restarts the numbers: 1 now names another pair.
        self.admin("DELETE", f"{MOUNT}/metadata/{RECORD}")
        self.rejects("version_not_found", parse_response, *self.fetch(KV_PATH, 4), 4)
        self.write(1, values=2)
        self.holds(parse_response(*self.fetch(KV_PATH, 1), 1), 2)

    def test_rotation_deletion_and_revocation(self):
        self.write(1)
        provision(self.fetch, 1, self.store)
        self.write(2)
        provision(self.fetch, 1, self.store)  # An old version stays readable by number.
        self.serves(1)
        provision(self.fetch, 2, self.store)
        self.serves(2)
        self.serves(1, self.store.previous)
        self.refused("version_not_found", 3)
        self.change("delete", 1)
        self.refused("version_deleted", 1)
        self.change("undelete", 1)
        self.holds(parse_response(*self.fetch(KV_PATH, 1), 1), 1)
        self.change("destroy", 1)  # Never deleted: no deletion time.
        self.refused("version_destroyed", 1)
        self.write(3)
        self.change("delete", 3)
        self.change("destroy", 3)
        self.refused("version_destroyed", 3)
        self.change("undelete", 3)
        self.refused("version_destroyed", 3)
        self.admin("POST", "auth/token/revoke", {"token": self.token})
        self.refused("permission_denied", 2)
        self.store.rollback()  # Needs no server.
        self.serves(1)

    def test_outage_keeps_the_generation(self):
        self.write(1)
        provision(self.fetch, 1, self.store)
        self.write(2)
        self.admin("PUT", "sys/seal")
        self.refused("vault_unavailable", 2)
        self.stop()
        self.refused("vault_unavailable", 2)
        self.serves(1)

    def test_approle_as_documented(self):
        self.write(1)
        self.admin("POST", "sys/auth/approle", {"type": "approle"})
        role = "auth/approle/role/" + POLICY
        self.admin("POST", role, {
            "token_policies": POLICY, "token_no_default_policy": True, "token_ttl": "5m",
            "token_max_ttl": "5m", "token_num_uses": 1, "secret_id_ttl": "10m", "secret_id_num_uses": 1})
        role_id = self.admin("GET", role + "/role-id")["data"]["role_id"]

        def login():
            wrapped = self.admin("POST", role + "/secret-id", {}, {"X-Vault-Wrap-TTL": "60s"})
            self.assertIsNone(wrapped["data"])
            wrapper = wrapped["wrap_info"]["token"]
            TOKENS.add(wrapper)
            status, reply = self.call("POST", "sys/wrapping/unwrap", {}, wrapper)
            self.assertEqual(status, 200)
            secret_id = json.loads(reply)["data"]["secret_id"]
            TOKENS.add(secret_id)
            self.assertEqual(self.call("POST", "sys/wrapping/unwrap", {}, wrapper)[0], 400)
            credentials = {"role_id": role_id, "secret_id": secret_id}
            status, reply = self.call("POST", "auth/approle/login", credentials)
            self.assertEqual(status, 200)
            auth = json.loads(reply)["auth"]
            TOKENS.add(auth["client_token"])
            self.assertEqual((auth["policies"], auth["num_uses"], auth["lease_duration"]), ([POLICY], 1, 300))
            self.assertEqual(self.call("POST", "auth/approle/login", credentials)[0], 400)
            return auth["client_token"]
        self.token = login()
        provision(self.fetch, 1, self.store)
        self.refused("permission_denied", 1)  # The one use is spent.
        self.token = login()
        self.assertEqual(self.fetch(KV_PATH + "-other", 1)[0], 403)
        self.refused("permission_denied", 1)  # A denied request spends it too.

    def test_cleanup(self):
        self.write(1)
        provision(self.fetch, 1, self.store)
        self.tearDown()
        self.doCleanups()
        self.assertIsNotNone(self.server.returncode)
        self.assertRaises(ConnectionRefusedError, self.call, "GET", "sys/health")
        self.assertFalse(self.scratch.exists())
        self.setUp()  # Nothing survives into the next server.
        self.rejects("version_not_found", parse_response, *self.fetch(KV_PATH, 1), 1)


if __name__ == "__main__":
    words = sys.argv[1:]
    mandatory = words[-1:] == ["pinned"]
    title = QUALIFICATION if mandatory else EXPLORATION
    other = f": NOT RUN, it is not the recorded OpenBao {RELEASE['version']} executable"
    binary = os.environ.get("OPENBAO_BIN", "")
    if words not in ([], ["pinned"], ["isolated"], ["isolated", "pinned"]):
        sys.exit(title + ": NOT RUN, the only argument is `pinned`")
    if words[:1] == ["isolated"]:
        if not ISOLATED:
            sys.exit(title + ": FAILED, the private mounts or network are missing")
        BAO = sealed(binary)
        # The parent's check does not count: the file may have changed since.
        if mandatory and not pinned(f"/proc/self/fd/{BAO}"):
            sys.exit(title + other)
        loopback_up()
        # Private memory: it disappears with the namespace, even if the run is killed.
        tempfile.tempdir = HIDDEN[0]
        if mandatory:
            main(f"ACTUAL OpenBao {RELEASE['version']}{SETTING}",
                 [f"__main__.OpenBao.{name}" for name in SCENARIOS], "ACTUAL_OPENBAO_QUALIFIED")
        else:
            main(title)
    if not (os.path.isabs(binary) and os.access(binary, os.X_OK)):
        sys.exit(title + ": NOT RUN, set OPENBAO_BIN to an absolute path")
    if mandatory and not pinned(binary):
        sys.exit(title + other)
    status = isolation.launch(__file__, HIDDEN, "--pid", "--fork", "--kill-child",
                              env={**ENV, "OPENBAO_BIN": binary}, words=words)
    sys.exit(title + ": NOT RUN, private namespaces are unavailable" if status is None else status)
