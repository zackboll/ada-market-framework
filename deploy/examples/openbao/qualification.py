# SPDX-License-Identifier: Apache-2.0
"""What the three checks against a real OpenBao share.

`enter` is their entry point. It decides which executable may run, starts the
isolated child and names the result. `Vault` holds the requests and assertions that
do not depend on how the server runs. This module has no tests of its own.
"""

import fcntl
import hashlib
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time

import isolation
from provisioning import KV_PATH, NAMES, Pair, provision
import supervision
from synthetic import ENV, HERE, TOKENS, main, marker
from test_provisioning import Case, snapshot

RELEASE = json.loads((HERE / "openbao-release.json").read_text())
HIDDEN = ("/run",)
MOUNT, RECORD = KV_PATH.split("/data/")
POLICY = "marketdata-provisioner"
ROLE = "auth/approle/role/" + POLICY
BAO = None  # Descriptor of the sealed executable; set only in the isolated child.


def isolated():
    """Whether this process is in the private mounts and network of the child."""
    return isolation.verified(*HIDDEN) and [name for _, name in socket.if_nameindex()] == ["lo"]


def pinned(path):
    """Whether the file is the executable of the recorded release."""
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest() == RELEASE["binary_sha256"]


def lacking():
    """Names what this Python build does not offer for sealing an executable. Both
    modules omit names that the C library's headers did not define at build time."""
    return [f"{module.__name__}.{name}" for module, names in (
        (os, ("memfd_create", "MFD_CLOEXEC", "MFD_ALLOW_SEALING")),
        (fcntl, ("F_ADD_SEALS", "F_GET_SEALS", "F_SEAL_WRITE", "F_SEAL_GROW", "F_SEAL_SHRINK", "F_SEAL_SEAL")),
    ) for name in names if not hasattr(module, name)]


def sealed(path):
    """Copies the file into memory that can no longer change and returns its
    descriptor. The copy is what gets checked and run, so replacing the file
    between the check and a launch has no effect. Raises OSError rather than
    return a copy that the kernel does not report as sealed."""
    copy = os.memfd_create("bao", os.MFD_CLOEXEC | os.MFD_ALLOW_SEALING)
    try:
        with open(path, "rb") as source, open(copy, "wb", closefd=False) as target:
            shutil.copyfileobj(source, target, 1 << 20)
        seals = fcntl.F_SEAL_WRITE | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_SEAL
        fcntl.fcntl(copy, fcntl.F_ADD_SEALS, seals)
        if fcntl.fcntl(copy, fcntl.F_GET_SEALS) & seals != seals:
            raise OSError("the copy is not sealed")
        return copy
    except BaseException:
        os.close(copy)  # Ownership transfers only on success.
        raise


def loopback_up():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        request = struct.pack("16sh14x", b"lo", 0x1)  # IFF_UP
        fcntl.ioctl(sock, 0x8914, request)  # SIOCSIFFLAGS


def serve(arguments, log, env):
    """Starts a server from the sealed executable."""
    return subprocess.Popen([f"/proc/self/fd/{BAO}", "server", *arguments],
                            stdout=log, stderr=log, pass_fds=(BAO,), env=env)


def enter(script, setting, case, scenarios, verdict, rehearsal=None, tools=(), inputs=()):
    """Runs the check in `script`, whose tests are in the class named `case`.

    Without `rehearsal` the child prints the verdict. With it the parent does, after
    it has also interrupted two runs that `rehearsal` prepares; see supervision.py.
    `tools` names other programs that the tests need, and `inputs` other variables that the
    child gets.
    """
    global BAO
    words = sys.argv[1:]
    mandatory = words[-1:] == ["pinned"]
    mode = words[:-1] if mandatory else words
    setting = f" ({setting})"
    title = f"OpenBao {RELEASE['version']} qualification" if mandatory \
        else "SUPPLIED bao executable, UNQUALIFIED"
    title += setting
    other = f": NOT RUN, it is not the recorded OpenBao {RELEASE['version']} executable"
    binary = os.environ.get("OPENBAO_BIN", "")
    required = [f"__main__.{case}.{name}" for name in scenarios]
    if mode not in ([], ["isolated"], *([["isolated", "interrupted"]] if rehearsal else [])):
        sys.exit(title + ": NOT RUN, the only argument is `pinned`")
    if mode and not isolated():
        sys.exit(title + ": FAILED, the private mounts or network are missing")
    if lacking():
        sys.exit(f"{title}: NOT RUN, this Python cannot seal the executable in memory. It lacks "
                 + ", ".join(lacking()) + ". Use a build for Linux whose C library has them")
    missing = [tool for tool in tools if not shutil.which(tool, path=ENV["PATH"])]
    if missing:
        sys.exit(f"{title}: NOT RUN, these programs are missing: {', '.join(missing)}")
    if mode:
        try:
            BAO = sealed(binary)
        except OSError:
            sys.exit(title + ": NOT RUN, the executable could not be sealed in memory")
        # The parent's check does not count: the file may have changed since.
        if mandatory and not pinned(f"/proc/self/fd/{BAO}"):
            sys.exit(title + other)
        send = supervision.attach() if rehearsal else None
        loopback_up()
        # Private memory: it disappears with the namespace, even if the run is killed.
        tempfile.tempdir = HIDDEN[0]
        if mode[1:]:
            rehearsal(send)
            sys.exit(title + ": FAILED, the run to interrupt ended by itself")
        elif mandatory:
            main(f"ACTUAL OpenBao {RELEASE['version']}{setting}", required, None if send else verdict, send)
        else:
            main(title)
    if not (os.path.isabs(binary) and os.access(binary, os.X_OK)):
        sys.exit(title + ": NOT RUN, set OPENBAO_BIN to an absolute path")
    if mandatory and not pinned(binary):
        sys.exit(title + other)
    options = "--pid", "--fork", "--kill-child"
    env = {**ENV, **{name: os.environ.get(name, "") for name in inputs}, "OPENBAO_BIN": binary}
    if rehearsal:
        def command(*mode):
            return isolation.command(script, HIDDEN, *options, words=(*mode, *words))
        sys.exit(supervision.supervise(title, command, env, required if mandatory else None, verdict))
    status = isolation.launch(script, HIDDEN, *options, env=env, words=words)
    sys.exit(title + ": NOT RUN, private namespaces are unavailable" if status is None else status)


class Vault(Case):
    """Requests to a server and assertions about them.

    A subclass provides `call`, which sends one request and returns the status and
    body, and sets `root`, `token`, `store` and `server`.
    """

    def ready(self, path):
        deadline = time.monotonic() + 20
        while True:
            try:
                if self.call("GET", path, token=self.root)[0] == 200:
                    return
            except OSError:
                pass
            self.assertIsNone(self.server.poll(), "the server ended")
            self.assertLess(time.monotonic(), deadline, "the server is not ready")
            time.sleep(0.1)

    def admin(self, method, path, body=None, headers=()):
        status, reply = self.call(method, path, body, self.root, headers)
        self.assertIn(status, (200, 204), path)
        return json.loads(reply) if reply else None

    def prepare(self):
        """Adds the mount and the example policy, as an administrator would."""
        self.admin("POST", "sys/mounts/" + MOUNT, {"type": "kv", "options": {"version": "2"}})
        self.ready(MOUNT + "/config")  # A new KV v2 mount can refuse requests briefly.
        policy = (HERE / "policies/marketdata-provisioner.hcl").read_text()
        self.admin("PUT", "sys/policies/acl/" + POLICY, {"policy": policy})

    def issue(self):
        """Issues a token that has only the example policy."""
        reply = self.admin("POST", "auth/token/create", {
            "policies": [POLICY], "no_default_policy": True, "ttl": "5m", "renewable": False})
        TOKENS.add(reply["auth"]["client_token"])
        self.assertEqual(reply["auth"]["policies"], [POLICY])
        return reply["auth"]["client_token"]

    def create_role(self):
        """Creates the documented AppRole and returns its RoleID."""
        self.admin("POST", "sys/auth/approle", {"type": "approle"})
        self.admin("POST", ROLE, {
            "token_policies": POLICY, "token_no_default_policy": True, "token_ttl": "5m",
            "token_max_ttl": "5m", "token_num_uses": 1, "secret_id_ttl": "10m", "secret_id_num_uses": 1})
        return self.admin("GET", ROLE + "/role-id")["data"]["role_id"]

    def login(self, role_id):
        """Uses one wrapped SecretID and returns the token. Neither works twice."""
        wrapped = self.admin("POST", ROLE + "/secret-id", {}, {"X-Vault-Wrap-TTL": "60s"})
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
