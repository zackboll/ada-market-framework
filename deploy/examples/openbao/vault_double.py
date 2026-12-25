# SPDX-License-Identifier: Apache-2.0
"""An in-memory double of the persistent server, for faults that a real one does not show.

`outcome` runs an unchanged scenario of integration_persistence.py, with its setup,
teardown and cleanup, against the double. It starts no process, opens no socket and
mounts nothing. The double answers only the requests of the scenarios that
test_persistence.py names, and is no evidence about OpenBao.

A fault is a function that is called with an event and the running case: `start` and
`stop` of the server, `reopen` of its audit log, or `refused` for a damaged snapshot. It
may change `case.held`, which is everything that the double stores.
"""

import collections
import copy
import io
import json
from pathlib import Path
import re
import secrets
import signal
import subprocess
import tarfile
import tempfile
import unittest
from unittest import mock

import integration_persistence as persistence
from qualification import KV_PATH, MOUNT, POLICY, RECORD, ROLE
from synthetic import TOKENS

METADATA = f"{MOUNT}/metadata/{RECORD}"


class Authority:
    """Issues empty files instead of certificates; the double has no TLS."""

    def __init__(self, directory):
        directory.mkdir()
        self.directory, self.certificate = directory, directory / "ca.crt"
        self.certificate.touch()

    def issue(self, name, start, end):
        files = [self.directory / (name + suffix) for suffix in (".crt", ".key")]
        for path in files:
            path.touch()
        return files


class Server:
    """What the scenarios use of a process."""

    def __init__(self, case):
        self.case, self.returncode = case, None

    def poll(self):
        return self.returncode

    def wait(self, timeout=None):
        return self.returncode

    def send_signal(self, number):
        if self.returncode is None and number == signal.SIGHUP:
            self.case.audit.touch()
            self.case.happens("reopen")
        elif self.returncode is None:
            self.case.happens("stop")  # It can still write.
            self.returncode = 0 if number == signal.SIGTERM else -number


class Full:
    """A file on a full file system."""

    def __init__(self, path):
        path.touch()

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return None

    def write(self, _):
        raise OSError("full")


class Double(persistence.Persistence):
    """Answers instead of the server. It stays skipped like its base class, because only
    `outcome` also intercepts the programs that a scenario starts."""

    def __init__(self, scenario, fault=None):
        super().__init__(scenario)
        self.fault, self.events = fault, collections.Counter()
        self.held, self.snapshots, self.hidden = None, {}, {}
        self.broken = None  # The error of a fault that could not be applied.

    def happens(self, event):
        self.events[event] += 1
        if self.fault:
            try:
                self.fault(event, self)
            except Exception as error:
                self.broken = error

    @staticmethod
    def trust(authority):
        return None

    def launch(self):
        self.audit = Path(re.search('file_path = "(.*)"', self.configuration.read_text())[1])
        self.offered, self.active = set(), False
        self.log.touch()
        self.audit.touch()
        self.server = Server(self)
        self.happens("start")

    def tool(self, arguments):
        """Stands in for `mount` and `umount`: moves the covered files away and back."""
        path = Path(arguments[-1])
        if arguments[0] == "mount":
            self.hidden[path] = Path(tempfile.mkdtemp(dir=self.elsewhere))
            for file in path.iterdir():
                file.rename(self.hidden[path] / file.name)
        else:
            for file in path.iterdir():
                file.unlink()
            for file in self.hidden.pop(path).iterdir():
                file.rename(path / file.name)
        return subprocess.CompletedProcess(arguments, 0)

    def cli(self, *arguments, **env):
        path = Path(arguments[-1])
        if "save" in arguments:
            with tarfile.open(path, "w:gz") as archive:
                member = tarfile.TarInfo("state.bin")
                member.size = 64
                archive.addfile(member, io.BytesIO(secrets.token_hex(32).encode()))
            self.snapshots[path.read_bytes()] = copy.deepcopy(self.held)
        elif path.read_bytes() in self.snapshots:
            self.held = copy.deepcopy(self.snapshots[path.read_bytes()])
        else:
            self.happens("refused")
            return 2, b"failed to read snapshot file"
        return 0, b""

    def call(self, method, path, body=None, token=None, headers=(), context=None, host=None):
        if self.server.poll() is not None:
            raise ConnectionRefusedError
        path, _, query = path.partition("?")
        if self.active and (self.audit.parent / "ballast").exists():
            return 500, b"{}"
        status, reply = self.answer(method, path, query, body or {}, token)
        if self.active:
            entry = {"type": "response", "response": {"data": {"data": {"field": "hmac-sha256:0"}}},
                     "request": {"path": path, "operation": "read" if method == "GET" else "update"}}
            with open(self.audit, "a", encoding="ascii") as log:
                log.write(json.dumps(entry) + "\n")
        return status, json.dumps(reply).encode()

    def secret(self):
        value = "double." + secrets.token_hex(16)
        TOKENS.add(value)
        return value

    def grant(self, uses):
        token = self.secret()
        self.held["tokens"][token] = uses
        return {"client_token": token, "policies": [POLICY], "num_uses": uses, "lease_duration": 300}

    def answer(self, method, path, query, body, token):
        """Returns the status and reply of one request. An unknown one fails the test."""
        held = self.held
        if path == "sys/health":
            return 501 if held is None else 200 if self.active else 503, {}
        if path == "sys/init":
            shares = [self.secret() for _ in range(persistence.SHARES)]
            self.held = {"shares": shares, "root": self.secret(), "tokens": {}, "values": {}, "read": {
                "sys/mounts": {}, "sys/auth": {}, "sys/policies/acl": {"keys": ["root"]},
                "sys/audit": {"scratch/": {}}}}
            return 200, {"root_token": self.held["root"], "keys": shares, "keys_base64": shares}
        if path == "sys/unseal":
            self.offered.add(body["key"])
            if len(self.offered & set(held["shares"])) < persistence.THRESHOLD:
                return 200, {"sealed": True, "progress": len(self.offered)}
            # Another audit path: unsealed, but not active.
            self.active = self.audit.name == "audit.log"
            if not self.active:
                self.log.write_text("modifications to audit devices are not allowed")
            return 200, {"sealed": False, "progress": 0}
        read = held["read"]
        if path == "sys/wrapping/unwrap":
            secret_id = held["tokens"].pop(token, None)
            return (200, {"data": {"secret_id": secret_id}}) if secret_id else (400, {})
        if path == "auth/approle/login":
            known = ROLE in read and body["role_id"] == read[ROLE + "/role-id"]["role_id"]
            if not known or not held["tokens"].pop(body["secret_id"], None):
                return 400, {}
            return 200, {"auth": self.grant(read[ROLE]["token_num_uses"])}
        if path == KV_PATH and method == "GET":
            return self.version(int(query.partition("=")[2]), token)
        if token != held["root"]:
            return 403, {}
        return self.administer(method, path, body, read)

    def version(self, number, token):
        uses = self.held["tokens"].get(token)
        if uses is None or POLICY not in self.held["read"]["sys/policies/acl"]["keys"]:
            return 403, {}
        if uses:
            del self.held["tokens"][token]  # The harness knows only tokens for one use or for any.
        metadata = self.held["read"].get(METADATA, {"versions": {}})["versions"].get(str(number))
        if metadata is None:
            return 404, {}
        values = self.held["values"].get(number)
        return 200 if values else 404, {"data": {"data": values, "metadata": {**metadata, "version": number}}}

    def administer(self, method, path, body, read):
        """A request with the root token."""
        if method == "GET":
            return (200, {"data": read[path]}) if path in read else (404, {})
        if path == "sys/audit/second":
            return 400, {}
        if path == "auth/token/create":
            return 200, {"auth": self.grant(0)}
        if path == ROLE + "/secret-id":
            if ROLE not in read:
                return 404, {}
            wrapper, secret_id = self.secret(), self.secret()
            self.held["tokens"].update({wrapper: secret_id, secret_id: True})
            return 200, {"data": None, "wrap_info": {"token": wrapper}}
        if path == KV_PATH:
            versions = read.setdefault(METADATA, {"custom_metadata": None, "versions": {}})["versions"]
            number = len(versions) + 1
            versions[str(number)] = {"deletion_time": "", "destroyed": False}
            self.held["values"][number] = body["data"]
            return 200, {"data": {"version": number}}
        if path == f"{MOUNT}/destroy/{RECORD}":
            for number in body["versions"]:
                read[METADATA]["versions"][str(number)]["destroyed"] = True
                del self.held["values"][number]
        elif path == METADATA:
            read[METADATA].update(body)
        elif path == "sys/mounts/" + MOUNT:
            read["sys/mounts"][MOUNT + "/"] = body
            read[MOUNT + "/config"] = {"max_versions": 0}
        elif path == "sys/auth/approle":
            read["sys/auth"]["approle/"] = body
        elif path == ROLE:
            read[ROLE], read[ROLE + "/role-id"] = body, {"role_id": secrets.token_hex(16)}
        elif path.startswith("sys/policies/acl/"):
            read[path] = body
            read["sys/policies/acl"]["keys"].append(path.rpartition("/")[2])
        else:
            raise AssertionError("the double does not know " + path)
        return 200, {}


def outcome(scenario, fault=None):
    """Runs the scenario; returns the case and the text of its failures, or None if it passed."""
    enabled = type("Enabled", (Double,), {"__unittest_skip__": False})
    case, result = enabled(scenario, fault), unittest.TestResult()
    real = open

    def opened(path, *arguments, **options):
        return Full(path) if Path(str(path)).name == "ballast" else real(path, *arguments, **options)
    with tempfile.TemporaryDirectory(prefix="secrets-003-") as elsewhere, \
            mock.patch.object(persistence, "Authority", Authority), \
            mock.patch.object(persistence, "run", case.tool), \
            mock.patch.object(persistence, "open", opened, create=True), \
            mock.patch.object(persistence.time, "sleep"):
        case.elsewhere = elsewhere
        case.run(result)
    if case.broken or result.skipped or result.testsRun != 1:
        raise RuntimeError("the scenario or its fault did not run") from case.broken
    return case, "".join(text for _, text in result.failures + result.errors) or None
