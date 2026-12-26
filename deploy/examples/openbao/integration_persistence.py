# SPDX-License-Identifier: Apache-2.0
"""Optional check of a persistent OpenBao: TLS, Raft storage, unsealing, recovery.

Like integration_openbao.py it takes OPENBAO_BIN and no address, and runs the sealed
executable in private namespaces. The server is not a dev server: it has integrated
storage, a certificate from a throwaway CA, a declared audit device and Shamir shares.
Its files outlive the server process, but only in private memory, so nothing here is
evidence about a disk.

With the argument `pinned` this is the mandatory qualification. Every test in SCENARIOS
must pass, and the parent must find nothing left of this run or of two that it
interrupts. Only that prints ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED.
"""

import http.client
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import ssl
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest

from provisioning import KV_PATH, Store, parse_response, provision
import qualification
from qualification import MOUNT, POLICY, RECORD, ROLE
import supervision
from synthetic import ENV, TOKENS, MemorySealer, leaked, run

# The qualification needs each of these to pass. Add new tests here as well.
SCENARIOS = ("test_tls", "test_initialization_and_restart", "test_killed_server_recovers",
             "test_outage_keeps_the_generation", "test_restore_in_place",
             "test_restore_after_losing_the_server", "test_audit", "test_cleanup")
HOST = "vault.openbao.test"  # A reserved name. Nothing resolves it.
ADDRESS = ("127.0.0.1", 8200)
SHARES, THRESHOLD = 5, 3
CONFIG = """\
api_addr     = "https://{host}:8200"
cluster_addr = "https://127.0.0.1:8201"

storage "raft" {{
  path                   = "{base}/storage"
  node_id                = "synthetic-1"
  performance_multiplier = 1
}}

listener "tcp" {{
  address         = "127.0.0.1:8200"
  cluster_address = "127.0.0.1:8201"
  tls_cert_file   = "{base}/config/server.crt"
  tls_key_file    = "{base}/config/server.key"
  tls_min_version = "tls13"
}}

audit "file" "scratch" {{
  options {{ file_path = "{base}/audit/audit.log" }}
}}
"""
AUTHORITY = """\
[ca]
default_ca = this
[this]
database = {ca}/index
new_certs_dir = {ca}
rand_serial = yes
default_md = sha256
policy = names
unique_subject = no
x509_extensions = server
[names]
commonName = supplied
[server]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = DNS:{host}
"""
NEW_KEY = ("-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256", "-nodes")


def openssl(*arguments):
    if run(["openssl", *arguments]).returncode:
        raise RuntimeError("openssl failed")


class Authority:
    """A throwaway certificate authority, operated with the openssl command."""

    def __init__(self, directory):
        self.directory = directory
        directory.mkdir()
        (directory / "index").touch()
        (directory / "ca.cnf").write_text(AUTHORITY.format(ca=directory, host=HOST))
        self.certificate = directory / "ca.crt"
        openssl("req", "-x509", *NEW_KEY, "-subj", "/CN=Disposable CA", "-days", "2",
                "-addext", "keyUsage=critical,keyCertSign", "-keyout", directory / "ca.key",
                "-out", self.certificate)
        self._remember(directory / "ca.key")

    @staticmethod
    def _remember(key):
        TOKENS.update(line for line in key.read_text().splitlines() if not line.startswith("-"))

    def issue(self, name, start, end):
        """Issues a server certificate; the times are seconds relative to now."""
        key, request, certificate = (self.directory / (name + suffix) for suffix in (".key", ".csr", ".crt"))
        openssl("req", "-new", *NEW_KEY, "-subj", "/CN=" + HOST, "-keyout", key, "-out", request)
        self._remember(key)
        dates = [time.strftime("%Y%m%d%H%M%SZ", time.gmtime(time.time() + offset)) for offset in (start, end)]
        openssl("ca", "-batch", "-notext", "-config", self.directory / "ca.cnf", "-cert", self.certificate,
                "-keyfile", self.directory / "ca.key", "-in", request, "-out", certificate,
                "-startdate", dates[0], "-enddate", dates[1])
        return certificate, key


def sockets(kind):
    """Yields the state, local and remote address of each socket in this namespace."""
    with open("/proc/self/net/" + kind, encoding="ascii") as table:
        for line in list(table)[1:]:
            _, local, remote, state = line.split()[:4]
            yield state, local, remote


@unittest.skipUnless(qualification.isolated(), "needs the isolated child that running this file starts")
class Persistence(qualification.Vault):
    def setUp(self):
        name = os.environ.get(supervision.RUN, "unsupervised")
        scratch = tempfile.TemporaryDirectory(prefix=f"secrets-003-{name}-")
        self.addCleanup(scratch.cleanup)
        self.addCleanup(os.umask, os.umask(0o077))
        self.scratch = Path(scratch.name)
        self.base, self.home = self.scratch / "vault", self.scratch / "home"
        self.log = self.scratch / "server.log"
        self.server = self.root = None
        self.covered = set()
        self.addCleanup(self.stop, signal.SIGKILL)
        self.home.mkdir()
        self.authority = Authority(self.scratch / "ca")
        self.certificate = self.authority.issue("server", -3600, 86400)
        self.context = self.trust(self.authority)
        self.install()
        self.start()
        self.fresh = self.health()
        self.root, self.shares = self.initialize()
        self.unseal(self.shares[:THRESHOLD])
        self.prepare()
        self.token = self.issue()
        (self.scratch / "collector").mkdir()
        self.store = Store(self.scratch / "collector", MemorySealer())

    def tearDown(self):
        """Inspects every file of the scenario, once the server has written its last."""
        self.stop()
        self.assertIn(self.log, self.inspect(self.scratch))

    def inspect(self, directory):
        """Requires every file of the server, and every snapshot, to be private and free
        of values, tokens, shares and TLS keys. The TLS keys' own files and the
        administrator's token file are the exceptions. Returns the files. It cannot see
        what a mount hides; `cover` and `uncover` take care of that."""
        files = [path for path in directory.rglob("*") if path.is_file()]
        for path in files:
            self.assertEqual(stat.S_IMODE(path.stat().st_mode) & 0o077, 0, path.name)
            if path.suffix != ".key" and path != self.home / ".vault-token":
                self.clean(path.read_bytes(), path.name)
        return files

    def clean(self, content, name):
        self.assertFalse(leaked(content), "a value is in " + name)
        self.assertFalse(any(token.encode() in content for token in TOKENS), "a token, share or key is in " + name)

    # The server process and its files.

    def install(self):
        """Creates the three directories with the configuration and an empty storage."""
        for name in ("config", "storage", "audit"):
            (self.base / name).mkdir(parents=True)
        self.configuration = self.base / "config/server.hcl"
        self.configuration.write_text(CONFIG.format(host=HOST, base=self.base))
        self.present(self.certificate)

    def present(self, certificate):
        for source, name in zip(certificate, ("server.crt", "server.key")):
            shutil.copyfile(source, self.base / "config" / name)

    def launch(self):
        with open(self.log, "ab") as log:
            self.server = qualification.serve([f"-config={self.configuration}"], log, {
                **ENV, "HOME": str(self.scratch)})

    def start(self):
        self.launch()
        self.until(lambda: self.health() is not None)

    def stop(self, number=signal.SIGTERM):
        """Ends the server and returns its exit status."""
        if self.server:
            self.server.send_signal(number)
            return self.server.wait(30)

    def cover(self, path, size):
        """Stops the server and mounts an empty file system over a directory. The files
        there are inspected first, because nothing sees them afterwards. Returns them."""
        self.stop()
        files = self.inspect(path)
        self.assertEqual(run(["mount", "-t", "tmpfs", "-o", f"mode=0700,size={size}", "scratch", path]).returncode, 0)
        self.covered.add(path)
        self.addCleanup(self.uncover, path)  # For a scenario that fails before its own call.
        return files

    def uncover(self, path):
        """Stops the server, inspects what it wrote there to the last and removes the mount."""
        if path in self.covered:
            try:
                self.stop()
                self.inspect(path)
            finally:
                self.stop(signal.SIGKILL)  # A server that did not stop has a file open there.
                self.assertEqual(run(["umount", path]).returncode, 0)
                self.covered.remove(path)

    def until(self, condition):
        deadline = time.monotonic() + 30
        while not condition():
            self.assertIsNone(self.server.poll(), "the server ended")
            self.assertLess(time.monotonic(), deadline, "the server did not get there")
            time.sleep(0.02)

    # Requests. Each one verifies the server's certificate and name.

    @staticmethod
    def trust(authority):
        return ssl.create_default_context(cafile=str(authority.certificate))

    def call(self, method, path, body=None, token=None, headers=(), context=None, host=HOST):
        connection = http.client.HTTPConnection(*ADDRESS)
        plain = socket.create_connection(ADDRESS, timeout=10)
        try:
            connection.sock = (context or self.context).wrap_socket(plain, server_hostname=host)
            connection.request(method, "/v1/" + path, None if body is None else json.dumps(body),
                               {**({"X-Vault-Token": token} if token else {}), **dict(headers)})
            reply = connection.getresponse()
            return reply.status, reply.read()
        finally:
            connection.close()
            plain.close()

    def health(self):
        """200 active, 429 standby, 501 not initialized, 503 sealed; None if closed."""
        try:
            return self.call("GET", "sys/health")[0]
        except ConnectionRefusedError:
            return None

    def cli(self, *arguments, **env):
        """Runs the sealed `bao` as the administrator, whose token is in a private file.
        Returns the exit status and the output."""
        (self.home / ".vault-token").write_text(self.root or "")
        arguments = [f"/proc/self/fd/{qualification.BAO}", *map(str, arguments)]
        env = {**ENV, "HOME": str(self.home), "BAO_ADDR": "https://127.0.0.1:8200", "BAO_TLS_SERVER_NAME": HOST,
               "BAO_CACERT": str(self.authority.certificate), **env}
        shown = json.dumps([arguments, env])
        self.assertFalse(leaked(shown) or any(token in shown for token in TOKENS))
        result = subprocess.run(arguments, env=env, capture_output=True, timeout=60,
                                pass_fds=(qualification.BAO,))
        return result.returncode, result.stdout + result.stderr

    # Initialization and unsealing.

    def initialize(self):
        """Initializes the storage; returns the root token and the shares."""
        status, reply = self.call("PUT", "sys/init", {"secret_shares": SHARES, "secret_threshold": THRESHOLD})
        self.assertEqual(status, 200)
        reply = json.loads(reply)
        TOKENS.update((reply["root_token"], *reply["keys"], *reply["keys_base64"]))
        self.assertEqual(len(set(reply["keys_base64"])), SHARES)
        return reply["root_token"], reply["keys_base64"]

    def offer(self, share):
        """Offers one share and returns the status and the resulting seal state."""
        status, reply = self.call("PUT", "sys/unseal", {"key": share})
        reply = json.loads(reply)
        return status, reply.get("sealed"), reply.get("progress")

    def unseal(self, shares):
        """Requires exactly these shares to unseal the server and make it active."""
        for count, share in enumerate(shares, 1):
            self.assertEqual(self.health(), 503)
            self.assertEqual(self.offer(share), (200, True, count) if count < THRESHOLD else (200, False, 0))
        self.until(lambda: self.health() == 200)

    def state(self):
        """What must survive a restart: policies, mounts, authentication, versions."""
        listed = self.admin("GET", "sys/policies/acl?list=true")["data"]["keys"]
        paths = ["sys/mounts", "sys/auth", f"{MOUNT}/config", f"{MOUNT}/metadata/{RECORD}",
                 *("sys/policies/acl/" + name for name in listed if name != "root")]
        if "approle/" in self.admin("GET", "sys/auth")["data"]:
            paths += [ROLE, ROLE + "/role-id"]
        return {path: self.admin("GET", path)["data"] for path in paths}

    def configured(self):
        """The state of a server with an AppRole, none of which may be missing."""
        state = self.state()
        self.assertLessEqual({"sys/mounts", "sys/auth", f"{MOUNT}/metadata/{RECORD}", "sys/policies/acl/" + POLICY,
                              ROLE, ROLE + "/role-id"}, set(state))
        return state

    def pair(self, version, values=None):
        self.holds(parse_response(*self.fetch(KV_PATH, version), version), values or version)

    def save(self, name):
        path = self.scratch / name
        self.assertEqual(self.cli("operator", "raft", "snapshot", "save", path)[0], 0)
        with tarfile.open(path, "r:gz") as archive:  # Compression would hide a value.
            members = {member.name: archive.extractfile(member).read() for member in archive}
        self.assertTrue(members["state.bin"])
        for member, content in members.items():
            self.clean(content, member)
        return path

    def restore(self, path, *options):
        return self.cli("operator", "raft", "snapshot", "restore", *options, path)

    # Scenarios.

    def test_tls(self):
        self.assertTrue(self.context.check_hostname and self.context.verify_mode == ssl.CERT_REQUIRED)
        self.assertEqual((self.health(), self.cli("status")[0]), (200, 0))
        other = Authority(self.scratch / "other-ca")

        def rejected(reason, message, env, **options):
            with self.assertRaises(ssl.SSLCertVerificationError) as caught:
                self.call("GET", "sys/health", **options)
            self.assertIn(reason, caught.exception.verify_message)
            status, output = self.cli("status", **env)
            self.assertEqual((status, message in output), (1, True))
        rejected("unable to get local issuer certificate", b"unknown authority", {"BAO_CACERT": str(other.certificate)}, context=self.trust(other))
        rejected("Hostname mismatch", b"not other.openbao.test", {"BAO_TLS_SERVER_NAME": "other.openbao.test"},
                 host="other.openbao.test")
        rejected("IP address mismatch", b"any IP SANs", {"BAO_TLS_SERVER_NAME": ""}, host=ADDRESS[0])
        # The running server takes a replaced certificate on SIGHUP: an expired one, one
        # that is not valid yet, and then a renewed one.
        for name, start, end, reason in (("expired", -7200, -3600, "expired"), ("early", 3600, 7200, "not yet valid")):
            self.present(self.authority.issue(name, start, end))
            self.server.send_signal(signal.SIGHUP)
            self.until(lambda: self.presented() == name)
            rejected(reason, b"expired or is not yet valid", {})
        self.present(self.authority.issue("renewed", -60, 86400))
        self.server.send_signal(signal.SIGHUP)
        self.until(lambda: self.presented() == "renewed")
        self.assertEqual((self.health(), self.cli("status")[0]), (200, 0))

        # No plain HTTP, no older protocol, and nothing but loopback.
        with socket.create_connection(ADDRESS, timeout=10) as plain:
            plain.sendall(b"GET /v1/sys/health HTTP/1.0\r\n\r\n")
            reply = plain.makefile("rb").read()
        self.assertTrue(reply.startswith(b"HTTP/1.0 400 ") and b"initialized" not in reply)
        status, output = self.cli("status", BAO_ADDR="http://127.0.0.1:8200")
        self.assertEqual((status, b"HTTP request to an HTTPS server" in output), (1, True))
        old = self.trust(self.authority)
        old.maximum_version = ssl.TLSVersion.TLSv1_2
        self.assertRaisesRegex(ssl.SSLError, "(?i)protocol.version", self.call, "GET", "sys/health", context=old)
        self.assertEqual([name for _, name in socket.if_nameindex()], ["lo"])
        found = list(sockets("tcp"))
        self.assertEqual({local for state, local, _ in found if state == "0A"}, {"0100007F:2008", "0100007F:2009"})
        for _, local, remote in found:
            self.assertTrue(local.startswith("0100007F:") and remote.startswith(("0100007F:", "00000000:0000")))
        self.assertEqual([*sockets("tcp6"), *sockets("udp"), *sockets("udp6")], [])

        # Without its certificate the server does not start, rather than serve plain HTTP.
        self.assertEqual(self.stop(), 0)
        (self.base / "config/server.crt").unlink()
        self.launch()
        self.assertNotEqual(self.server.wait(30), 0)
        self.assertIsNone(self.health())

    def presented(self):
        """Names the issued certificate that the server presents. It is only compared, so
        this handshake verifies nothing and sends no request."""
        shown = ssl.get_server_certificate(ADDRESS, timeout=10).split()
        for path in self.authority.directory.glob("*.crt"):
            if path.read_text().split() == shown:
                return path.stem

    def test_initialization_and_restart(self):
        self.assertEqual(self.fresh, 501)  # What setUp saw before it initialized the server.
        self.assertEqual(self.call("PUT", "sys/init", {"secret_shares": 1, "secret_threshold": 1})[0], 400)
        role = self.create_role()
        for version in (1, 2):
            self.write(version)
        self.settings(max_versions=5, custom_metadata={"note": "invented"})
        provision(self.fetch, 1, self.store)
        before = self.state()
        self.assertIn("sys/policies/acl/" + POLICY, before)
        for shares in (self.shares[2:], self.shares[:THRESHOLD]):  # Any three of the five.
            self.assertEqual(self.stop(), 0)
            self.assertIsNone(self.health())
            self.assertTrue((self.base / "storage/raft/raft.db").stat().st_size)
            self.start()
            self.assertEqual(self.health(), 503)
            self.assertEqual(self.call("PUT", "sys/init", {"secret_shares": 1, "secret_threshold": 1})[0], 400)
            # Too few shares, or one share repeated, leave it sealed.
            for share, count in ((shares[0], 1), (shares[0], 1), (shares[1], 2)):
                self.assertEqual(self.offer(share), (200, True, count))
            self.assertEqual(self.call("GET", "sys/mounts", token=self.root)[0], 503)
            self.refused("vault_unavailable", 2)
            self.assertEqual(self.offer(shares[2]), (200, False, 0))
            self.until(lambda: self.health() == 200)
            self.assertEqual(self.state(), before)
            for version in (1, 2):
                self.pair(version)
        self.assertEqual(self.fetch(KV_PATH + "-other", 1)[0], 403)
        self.token = self.login(role)  # The role is as it was, including its limits.
        provision(self.fetch, 2, self.store)
        self.serves(2)
        self.refused("permission_denied", 1)

    def test_killed_server_recovers(self):
        """The process is killed; the kernel keeps every write. This is not a power loss."""
        role = self.create_role()
        self.write(1)
        provision(self.fetch, 1, self.store)
        self.write(2)
        for version in (1, 2):
            self.pair(version)
        before = self.configured()
        self.assertEqual(self.stop(signal.SIGKILL), -signal.SIGKILL)
        self.refused("vault_unavailable", 2)
        self.start()
        self.unseal(self.shares[1:1 + THRESHOLD])
        self.assertEqual(self.state(), before)
        for version in (1, 2):  # The metadata alone does not show that the values are there.
            self.pair(version)
        self.token = self.login(role)  # With the RoleID from before.
        provision(self.fetch, 2, self.store)
        self.serves(2)
        self.refused("permission_denied", 1)  # The role still limits a token to one use.

    def test_outage_keeps_the_generation(self):
        self.write(1)
        provision(self.fetch, 1, self.store)
        self.write(2)
        self.admin("PUT", "sys/seal")
        self.assertEqual(self.health(), 503)
        self.refused("vault_unavailable", 2)
        self.assertEqual(self.stop(), 0)
        self.refused("vault_unavailable", 2)
        self.start()
        self.refused("vault_unavailable", 2)
        self.serves(1)
        self.unseal(self.shares[:THRESHOLD])
        provision(self.fetch, 2, self.store)
        self.serves(2)
        self.serves(1, self.store.previous)

    def test_restore_in_place(self):
        role = self.create_role()
        for version in (1, 2):
            self.write(version)
        before = self.configured()
        snapshot = self.save("in-place.snap")
        self.write(3)
        self.change("destroy", 1)
        self.settings(custom_metadata={"note": "after the snapshot"})
        # A damaged file is refused, also with -force, and changes nothing. Each refusal is
        # followed by a comparison, so that a later one cannot hide what an earlier one did.
        kept = self.configured()
        self.assertNotEqual(kept, before)
        content = snapshot.read_bytes()
        middle = len(content) // 2
        damaged = self.scratch / "damaged.snap"
        for bad in (content[:middle], content[:middle] + bytes([content[middle] ^ 1]) + content[middle + 1:]):
            damaged.write_bytes(bad)
            for options in ((), ("-force",)):
                status, output = self.restore(damaged, *options)
                self.assertEqual((status, b"failed to read snapshot file" in output), (2, True))
                self.assertEqual(self.state(), kept)
                for version in (2, 3):
                    self.pair(version)
                self.rejects("version_destroyed", parse_response, *self.fetch(KV_PATH, 1), 1)
        # The same server still has the right keys: no -force, and it stays unsealed.
        self.assertEqual(self.restore(snapshot)[0], 0)
        self.until(lambda: self.health() == 200)
        self.until(lambda: self.fetch(KV_PATH, 3)[0] == 404)
        self.assertEqual(self.state(), before)
        for version in (1, 2):
            self.pair(version)
        self.token = self.login(role)
        self.pair(2)

    def test_restore_after_losing_the_server(self):
        role = self.create_role()
        for version in (1, 2):
            self.write(version)
        early = self.token
        before = self.state()
        began = time.monotonic()
        snapshot = self.save("backup.snap")
        saving = time.monotonic() - began
        # After the snapshot: a third version, which the collector gets, a changed and an
        # additional policy, a new token and a revoked one.
        self.write(3)
        provision(self.fetch, 3, self.store)
        self.admin("PUT", "sys/policies/acl/" + POLICY, {"policy": f'path "{MOUNT}/*" {{ capabilities = ["list"] }}'})
        self.admin("PUT", "sys/policies/acl/late", {"policy": 'path "late" { capabilities = ["read"] }'})
        self.token = late = self.issue()
        self.admin("POST", "auth/token/revoke", {"token": early})
        self.assertEqual(self.stop(), 0)
        self.base.rename(self.scratch / "lost")
        root, shares = self.root, self.shares

        # Recovery begins with a new, empty server that has the same configuration.
        began = time.monotonic()
        self.install()
        self.start()
        self.assertEqual(self.health(), 501)
        self.root, replacement = self.initialize()
        self.unseal(replacement[:THRESHOLD])
        self.assertEqual(self.fetch(KV_PATH, 2)[0], 403)
        status, output = self.restore(snapshot)
        self.assertEqual((status, b"different set of unseal keys" in output), (2, True))
        self.assertNotIn(MOUNT + "/", self.admin("GET", "sys/mounts")["data"])  # Still empty.
        installing = time.monotonic()
        self.assertEqual(self.restore(snapshot, "-force")[0], 0)
        installing = time.monotonic() - installing
        # Now it is sealed, and only the original shares open it.
        sealing = time.monotonic()
        self.until(lambda: json.loads(self.call("GET", "sys/seal-status")[1])["sealed"])
        sealing = time.monotonic() - sealing
        self.assertEqual([self.offer(share)[0] for share in replacement[:THRESHOLD]], [200, 200, 400])
        self.unseal(shares[SHARES - THRESHOLD:])
        self.assertEqual(self.call("GET", "sys/mounts", token=self.root)[0], 403)  # The new root token is gone.
        self.root = root
        self.assertEqual(self.state(), before)  # So `late` is gone and the policy is back.
        self.token = early  # Its revocation is undone as well.
        for version in (1, 2):
            self.pair(version)
        recovery = time.monotonic() - began

        # The collector is ahead of the vault, keeps its generation and can follow it.
        self.refused("version_not_found", 3)
        self.serves(3)
        self.token = late
        self.refused("permission_denied", 2)
        self.token = early
        self.write(3, values=1)  # The number 3 now names another pair.
        self.pair(3, values=1)
        self.token = self.login(role)
        provision(self.fetch, 2, self.store)
        self.serves(2)
        # The restored state is persistent too.
        self.assertEqual(self.stop(), 0)
        self.start()
        self.unseal(shares[:THRESHOLD])
        self.token = early
        self.pair(2)
        print(f"\nEVIDENCE snapshot {snapshot.stat().st_size} bytes, saved in {saving:.2f} s; recovery "
              f"{recovery:.2f} s from no server to verified records, of which installing took {installing:.2f} s "
              f"and waiting for the server to seal itself {sealing:.2f} s", flush=True)

    def test_audit(self):
        log = self.base / "audit/audit.log"
        self.write(1)
        self.pair(1)
        # By default the API may not add a device; only the configuration does.
        device = {"type": "file", "options": {"file_path": str(self.scratch / "second.log")}}
        self.assertEqual(self.call("PUT", "sys/audit/second", device, self.root)[0], 400)
        devices = self.admin("GET", "sys/audit")["data"]
        self.assertEqual(list(devices), ["scratch/"])
        first = log.read_bytes()
        self.assertEqual(self.stop(), 0)
        self.start()
        self.unseal(self.shares[:THRESHOLD])
        self.pair(1)
        self.assertEqual(self.admin("GET", "sys/audit")["data"], devices)
        both = log.read_bytes()
        self.assertTrue(both.startswith(first))
        for part in (first, both[len(first):]):
            entries = [json.loads(line) for line in part.splitlines()]
            reads = [entry for entry in entries if entry["type"] == "response"
                     and (entry["request"]["path"], entry["request"]["operation"]) == (KV_PATH, "read")]
            self.assertTrue(reads)
            for value in reads[-1]["response"]["data"]["data"].values():
                self.assertTrue(value.startswith("hmac-sha256:"))

        # Rotation: rename the file, then SIGHUP makes the server open a new one.
        log.rename(self.base / "audit/audit.1")
        self.server.send_signal(signal.SIGHUP)
        self.until(log.exists)
        self.pair(1)
        self.assertIn(KV_PATH.encode(), log.read_bytes())

        # A device cannot be changed: with another path the server is unsealed but does
        # not become active, until the old path is back.
        self.assertEqual(self.stop(), 0)
        text = self.configuration.read_text()
        self.configuration.write_text(text.replace("audit.log", "moved.log"))
        self.start()
        for share in self.shares[:THRESHOLD]:
            self.offer(share)
        self.until(lambda: b"modifications to audit devices are not allowed" in self.log.read_bytes())
        for _ in range(20):
            self.assertNotEqual(self.health(), 200)
            time.sleep(0.05)
        self.configuration.write_text(text)

        # A full audit file system stops the vault, not the collector.
        size = 256 * 1024
        audit = self.base / "audit"
        self.assertLessEqual({"audit.log", "audit.1"}, {path.name for path in self.cover(audit, size)})
        self.start()
        self.unseal(self.shares[:THRESHOLD])
        provision(self.fetch, 1, self.store)
        ballast = audit / "ballast"
        with open(ballast, "wb", buffering=0) as output:
            with self.assertRaises(OSError):
                while True:
                    output.write(bytes(4096))
        self.until(lambda: self.fetch(KV_PATH, 1)[0] == 500)
        self.refused("vault_unavailable", 1)
        ballast.unlink()
        self.pair(1)
        self.assertIn(KV_PATH.encode(), log.read_bytes())
        self.uncover(audit)
        self.assertTrue((audit / "audit.1").exists())  # So tearDown sees the older files again.

    def test_cleanup(self):
        self.write(1)
        self.save("cleanup.snap")
        self.tearDown()
        self.doCleanups()
        self.assertIsNotNone(self.server.returncode)
        self.assertRaises(ConnectionRefusedError, socket.create_connection, ADDRESS)
        self.assertEqual(list(Path(tempfile.gettempdir()).glob("secrets-*")), [])
        self.setUp()  # Nothing survives into the next server.
        self.assertEqual(self.fresh, 501)
        self.rejects("version_not_found", parse_response, *self.fetch(KV_PATH, 1), 1)


def rehearsal(ready):
    """Prepares a run with every kind of sensitive file, reports it and then goes on
    writing and saving until the parent ends it."""
    try:
        case = Persistence()
        case.setUp()
        version = 0
        while True:
            version += 1
            case.write(version, values=version % 3 + 1)
            case.save("interrupted.snap")
            if version == 1:
                ready(supervision.READY, server=case.server.pid)
    except Exception:
        sys.exit("the run to interrupt failed (details withheld)")


if __name__ == "__main__":
    qualification.enter(__file__, "disposable TLS and Raft server, private namespaces", "Persistence", SCENARIOS,
                        "ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED", rehearsal, tools=("openssl", "mount", "umount"))
