# SPDX-License-Identifier: Apache-2.0
"""Qualification only: the provisioning identity, as a process of its own.

It connects the unchanged rules of provisioning.py to the disposable OpenBao, to the real
systemd-creds and to the directories that the production unit reads. It refuses to run
outside the disposable guest, has no option for an address, and is not a client for real
use.

The administrator hands it three files: the CA, the RoleID and one response-wrapped
SecretID, which it deletes as it reads it. It never sees the root token or a share.

    adapter.py refresh VERSION [STAGE ACTION] | recover | rollback

ACTION is a fault that the qualification needs at a stage of provisioning.py: `pause` waits
there to be killed, `damage` and `replace` change the staged key.

Each line of its output is a JSON object. `withhold` lists tokens for the caller's leak
check, `reached` names the stage of a pause, and `result` is `done` or the category of the
failure. The caller reads this through a pipe and must not show it.
"""

import hashlib
import http.client
import json
import os
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import threading

import disposable
from integration_persistence import ADDRESS, HOST
from provisioning import MANIFEST, MAX_RESPONSE, NAMES, ProvisioningError, Store, _decode, provision
from synthetic import ENV, marker
from test_systemd_creds import SystemdSealer

FILES = Path("/run/provisioner")  # In memory, so a SecretID never reaches the disk.
CONFIGURATION = Path("/etc/marketdata")  # Holds `credentials`, as in production.
UNIT = "marketdata.service"
SOCKET = Path("/run/marketdata/request.sock")
CONNECT, OPERATION = 3, 5  # Seconds to connect, and for the handshake, request and answer together.


def say(**line):
    print(json.dumps(line), flush=True)


def trust(authority):
    """Trusts exactly this CA, for a server with the right name."""
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)  # Verifies the chain and the name.
    context.minimum_version = ssl.TLSVersion.TLSv1_3
    context.load_verify_locations(cafile=str(authority))
    return context


def exchange(peer, method, path, body=None, token=None):
    """Sends one request over a connected socket, whose handshake may be pending. Returns the
    status and at most MAX_RESPONSE + 1 bytes, follows no redirect and closes the socket.
    Raises ConnectionError if there is no complete answer in OPERATION seconds."""
    expired = threading.Event()

    def expire():
        # A limit for each read would not bound a server that answers byte by byte.
        expired.set()
        try:
            peer.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
    timer = threading.Timer(OPERATION, expire)
    connection = http.client.HTTPConnection(*ADDRESS)
    connection.sock = peer
    category = result = None
    try:
        timer.start()
        if isinstance(peer, ssl.SSLSocket):
            peer.do_handshake()
        connection.request(method, "/v1/" + path, None if body is None else json.dumps(body),
                           {"X-Vault-Token": token} if token else {})
        reply = connection.getresponse()
        content = reply.read(MAX_RESPONSE + 1)
        # With a limit, `read` returns a body that was cut short without an error.
        if len(content) > MAX_RESPONSE or not reply.length:
            result = reply.status, content
    except ssl.SSLCertVerificationError:
        category = "untrusted_server"
    except (OSError, ValueError, http.client.HTTPException):
        pass  # The exception can hold a part of the response.
    finally:
        timer.cancel()
        connection.close()
        peer.close()
    if category:
        raise ProvisioningError(category)
    if result is None or expired.is_set():
        raise ConnectionError("no complete answer")
    return result


def member(status, body, part, name):
    """Returns one string of a successful answer about authentication."""
    if status in (400, 403):
        raise ProvisioningError("authentication_refused")
    if status in (429, 500, 502, 503, 504):
        raise ProvisioningError("vault_unavailable")
    if status != 200:
        raise ProvisioningError("unexpected_status")
    found = (_decode(body) or {}).get(part)
    value = found.get(name) if isinstance(found, dict) else None
    if not isinstance(value, str) or not value:
        raise ProvisioningError("malformed_response")
    say(withhold=[value])
    return value


class Client:
    """Logs in once and reads one version. Every failure has a fixed category."""

    def __init__(self, files=FILES):
        self.files, self.context = files, trust(files / "ca.crt")

    def call(self, *request):
        disposable.require()
        plain = socket.create_connection(ADDRESS, timeout=CONNECT)
        return exchange(self.context.wrap_socket(plain, server_hostname=HOST, do_handshake_on_connect=False), *request)

    def fetch(self, path, version):
        """For `provision`, which has checked the version before this uses the SecretID."""
        handover = self.files / "wrapped"
        wrapper = handover.read_text()
        handover.unlink()
        role = (self.files / "role-id").read_text()
        secret = member(*self.call("POST", "sys/wrapping/unwrap", {}, wrapper), "data", "secret_id")
        token = member(*self.call("POST", "auth/approle/login", {"role_id": role, "secret_id": secret}),
                       "auth", "client_token")
        return self.call("GET", f"{path}?version={version}", None, token)


def stopped():
    """Whether systemd has ended the collector and all its workers, and the socket is gone."""
    shown = subprocess.run(["systemctl", "show", "-p", "ActiveState", "-p", "MainPID", UNIT],
                           env=ENV, capture_output=True, text=True, timeout=15)
    state = dict(line.partition("=")[::2] for line in shown.stdout.splitlines())
    try:
        workers = Path("/sys/fs/cgroup/system.slice", UNIT, "cgroup.procs").read_text()
    except FileNotFoundError:
        workers = ""
    return shown.returncode == 0 and state.get("ActiveState") in ("inactive", "failed") \
        and state.get("MainPID") == "0" and not workers and not SOCKET.exists()


class Faulty(Store):
    """The unchanged store, whose `step` does the action when it reaches the stage."""

    def __init__(self, stage=None, action=None):
        super().__init__(CONFIGURATION, SystemdSealer(), stopped, self.reached)
        self.stage, self.action = stage, action

    def reached(self, name):
        if name != self.stage:
            return
        if self.action == "pause":
            say(reached=name)
            sys.stdin.read()
        elif self.action == "replace":  # Sealed correctly, but another value than the one read.
            self.change(self.sealer.seal(NAMES[0], marker(NAMES[0], 3)))
        elif self.action == "damage":  # Another byte in the middle: systemd-creds has to notice.
            sealed = bytearray((self.staging / (NAMES[0] + ".cred")).read_bytes())
            middle = len(sealed) // 2
            sealed[middle] = ord("A") if sealed[middle] != ord("A") else ord("B")
            self.change(bytes(sealed))

    def change(self, sealed):
        """Exchanges the staged key, with a digest that fits."""
        (self.staging / (NAMES[0] + ".cred")).write_bytes(sealed)
        manifest = json.loads((self.staging / MANIFEST).read_bytes())
        manifest["files"][NAMES[0]] = hashlib.sha256(sealed).hexdigest()
        (self.staging / MANIFEST).write_text(json.dumps(manifest))


def main(words):
    disposable.require()
    os.umask(0o077)
    operation, *rest = words
    try:
        if operation == "refresh":
            version, *fault = rest
            provision(Client().fetch, int(version), Faulty(*fault))
        elif operation == "recover":
            Faulty().recover()
        elif operation == "rollback":
            Faulty().rollback()
        else:
            sys.exit("unknown operation")
    except ProvisioningError as error:
        say(result=error.category)
        return 1
    say(result="done")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
