# SPDX-License-Identifier: Apache-2.0
"""What runs in the disposable guest: administrator, clients and loopback provider.

disposable.py starts this file at each boot, after its checks. It installs the unchanged
production unit and a real OpenBao, goes through the scenarios and reports what it
observed. It gives no verdict: integration_systemd.py, on the other side of the virtual
machine, compares the observations with its own expectations.

    guest.py          the scenarios; the second boot continues where the first one ended
    guest.py serve    the OpenBao server, started by its unit
"""

import contextlib
import grp
import hashlib
import json
import os
from pathlib import Path
import pwd
import re
import shutil
import socket
import subprocess
import sys
import time
import traceback
import types

import disposable
import adapter
from adapter import CONFIGURATION, FILES, SOCKET, UNIT, stopped
import integration_persistence as persistence
from integration_persistence import THRESHOLD
from provisioning import KV_PATH, NAMES, Store
import qualification
from qualification import MOUNT, POLICY, RECORD, ROLE
from synthetic import ENV, HERE, PATTERNS, ROOT, TOKENS, leaked, marker
from test_provisioning import BEFORE_RENAME
from test_systemd_creds import SystemdSealer

sys.path.insert(0, str(ROOT / "services/market_data/tests"))
from test_data_access import ARGS, PAGE, certificates, response, server  # noqa: E402

PORT = "/dev/virtio-ports/report"
ADMINISTRATOR = Path("/root/administrator")
BASE = Path("/var/lib/openbao")
STATE = Path("/var/lib/marketdata")
TLS = Path("/srv/loopback-provider")
VAULT = "openbao-qualification.service"
INSTALLED_UNIT = Path("/etc/systemd/system", UNIT)
DROPIN = Path("/run/systemd/system", UNIT + ".d", "synthetic.conf")
SERVICE = Path("/usr/local/libexec/market-data-service")
FIXTURE = Path("/usr/local/libexec/market-data-service-tls-test")
CLIENT = Path("/usr/local/bin/market-data-request")
HOST_KEY = Path("/var/lib/systemd/credential.secret")
TARGET = (b"/v2/stocks/bars?symbols=SYNTHA%2CSYNTHB&timeframe=1Day&start=2024-01-02T00%3A00%3A00Z"
          b"&end=2024-01-02T23%3A59%3A59Z&feed=sip&adjustment=raw&asof=2024-12-31"
          b"&currency=USD&sort=asc&limit=3000")
HEADERS = dict(zip(NAMES, (b"APCA-API-KEY-ID", b"APCA-API-SECRET-KEY")))
SANDBOX = ("User", "Group", "NoNewPrivileges", "ProtectSystem", "ProtectHome", "PrivateTmp", "PrivateDevices",
           "ProtectKernelTunables", "ProtectKernelModules", "ProtectControlGroups", "RestrictSUIDSGID",
           "CapabilityBoundingSet", "AmbientCapabilities", "RestrictAddressFamilies", "LimitCORE", "LimitNOFILE",
           "MemoryMax", "TasksMax", "UMask", "KillMode", "Restart", "UnsetEnvironment", "StateDirectory",
           "StateDirectoryMode", "RuntimeDirectory", "RuntimeDirectoryMode")
VAULT_UNIT = f"""\
[Unit]
Description=Disposable OpenBao
[Service]
Type=exec
ExecStart={sys.executable} -B {HERE}/guest.py serve
LimitCORE=0
TimeoutStopSec=30
[Install]
WantedBy=multi-user.target
"""


class Failed(RuntimeError):
    """The scenario cannot continue. Its text holds no value."""


def need(condition, what):
    """Unlike `assert`, this also works in an optimizing Python."""
    if not condition:
        raise Failed(what)


def command(*arguments, check=True):
    shown = "\0".join(map(str, arguments))
    need(not leaked(shown) and not any(token in shown for token in TOKENS), "a value or token is in an argument")
    env = {**ENV, "PATH": os.defpath + ":/usr/sbin"}  # For the tools that make accounts.
    result = subprocess.run(list(map(str, arguments)), env=env, capture_output=True, text=True, timeout=60, cwd="/")
    need(not check or result.returncode == 0, " ".join(map(str, arguments[:2])) + " failed")
    return result.stdout.strip() if check else result


def as_user(user, *arguments):
    return command("setpriv", "--reuid", user, "--regid", user, "--init-groups", *arguments, check=False)


def until(condition, what, seconds=20):
    deadline = time.monotonic() + seconds
    while not condition():
        need(time.monotonic() < deadline, what)
        time.sleep(0.05)


def digest(path):
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def tree(directory):
    """The digest of every file below the directory."""
    return {str(path.relative_to(directory)): digest(path) for path in sorted(directory.rglob("*")) if path.is_file()}


def access(path):
    """The mode, owner and group, or None if there is nothing."""
    try:
        found = path.lstat()
    except FileNotFoundError:
        return None
    return [f"{found.st_mode & 0o7777:04o}", pwd.getpwuid(found.st_uid).pw_name, grp.getgrgid(found.st_gid).gr_name]


def uptime():
    return float(Path("/proc/uptime").read_text().split()[0])


class Report:
    """Sends observations to the host, one JSON object per line, numbered over both boots."""

    def __init__(self, run, number):
        self.run, self.number = run, number
        self.boot = Path("/proc/sys/kernel/random/boot_id").read_text().strip()
        self.port = open(PORT, "wb", buffering=0)

    def __call__(self, kind, **facts):
        line = json.dumps({"run": self.run, "boot": self.boot, "number": self.number, "kind": kind, "facts": facts})
        if leaked(line) or any(token in line for token in TOKENS):
            line = json.dumps({"run": self.run, "kind": "failed", "facts": {"what": "a value or token is in a report"}})
        self.number += 1
        rest = line.encode() + b"\n"
        while rest:  # The port takes at most 32 KiB at a time.
            rest = rest[self.port.write(rest):]


class Administrator(persistence.Persistence):
    """The vault's administrator, with the requests and assertions of the persistence check.
    Its CA, root token, shares and RoleID are in a directory that only root can read, which
    stands for storage outside the vault. No test of the base class runs here."""

    def __init__(self):
        super().__init__()
        self.server = types.SimpleNamespace(poll=lambda: None if self.active() else 1)
        self.root = self.role = None
        self.shares = []

    @staticmethod
    def active():
        return command("systemctl", "is-active", VAULT, check=False).stdout.strip() == "active"

    def create(self):
        """Installs and initializes the server; returns its health before that."""
        before = os.umask(0o077)
        ADMINISTRATOR.mkdir()
        self.authority = persistence.Authority(ADMINISTRATOR / "ca")
        self.context = self.trust(self.authority)
        self.base = BASE
        self.certificate = self.authority.issue("server", -3600, 86400)
        BASE.mkdir()
        self.install()
        os.umask(before)
        for path in (BASE, *BASE.rglob("*")):
            shutil.chown(path, "openbao", "openbao")
        Path("/etc/systemd/system", VAULT).write_text(VAULT_UNIT)
        command("systemctl", "daemon-reload")
        command("systemctl", "enable", VAULT)
        self.open()
        fresh = self.health()
        self.root, self.shares = self.initialize()
        self.unseal(self.shares[:THRESHOLD])
        self.prepare()
        self.role = self.create_role()
        return fresh

    def save(self, **more):
        (ADMINISTRATOR / "state.json").write_text(json.dumps(
            {"root": self.root, "shares": self.shares, "role": self.role, "tokens": sorted(TOKENS), **more}))

    def load(self):
        saved = json.loads((ADMINISTRATOR / "state.json").read_text())
        self.root, self.shares, self.role = saved["root"], saved["shares"], saved["role"]
        TOKENS.update(saved["tokens"])
        self.context = self.trust(types.SimpleNamespace(certificate=ADMINISTRATOR / "ca/ca.crt"))
        return saved

    def open(self):
        command("systemctl", "start", VAULT)
        self.until(lambda: self.health() is not None)

    def close(self):
        command("systemctl", "stop", VAULT)
        need(self.health() is None, "the vault still answers")

    def wrapped(self):
        """Issues one SecretID and returns the token that unwraps it once."""
        reply = self.admin("POST", ROLE + "/secret-id", {}, {"X-Vault-Wrap-TTL": "300s"})
        TOKENS.add(reply["wrap_info"]["token"])
        return reply["wrap_info"]["token"]

    def record(self, version, data):
        """Writes one version with other content than a good pair."""
        reply = self.admin("POST", KV_PATH, {"options": {"cas": version - 1}, "data": data})
        need(reply["data"]["version"] == version, "another version was written")

    def fingerprint(self):
        """A digest of everything that a restart has to keep, with the values' digests."""
        values = {}
        for version in self.admin("GET", f"{MOUNT}/metadata/{RECORD}")["data"]["versions"]:
            status, reply = self.call("GET", f"{KV_PATH}?version={version}", token=self.root)
            data = json.loads(reply)["data"]["data"] or {}  # None if deleted or destroyed.
            values[version] = {name: hashlib.sha256(value.encode()).hexdigest() for name, value in data.items()}
        state = json.dumps([self.configured(), values], sort_keys=True)
        return {"state": hashlib.sha256(state.encode()).hexdigest(), "values": values}


def handover(administrator, wrapped=None, authority=None):
    """Gives the provisioning identity its three files."""
    FILES.mkdir(mode=0o700, exist_ok=True)
    shutil.copyfile(authority or ADMINISTRATOR / "ca/ca.crt", FILES / "ca.crt")
    (FILES / "role-id").write_text(administrator.role)
    (FILES / "wrapped").write_text(wrapped or administrator.wrapped())


class Provisioner:
    """One run of adapter.py, whose output stays in this process."""

    def __init__(self, *words, prefix=()):
        self.process = subprocess.Popen([*prefix, sys.executable, "-B", str(HERE / "adapter.py"), *map(str, words)], env=ENV,
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def line(self, key):
        """Returns the next value of this kind, and remembers the tokens before it."""
        for line in self.process.stdout:
            said = json.loads(line)
            TOKENS.update(said.get("withhold", ()))
            if key in said:
                return said[key]
        raise Failed("the provisioning process ended early")

    def result(self):
        found = self.line("result")
        _, errors = self.process.communicate(timeout=60)
        need(not errors and self.process.returncode == int(found != "done"), "the provisioning process failed")
        return found

    def kill(self):
        self.process.kill()
        self.process.communicate()
        return self.process.returncode


def provisioner(*words):
    return Provisioner(*words).result()


def generations():
    """What is on disk: each directory's files, access and unsealed version."""
    store, found = Store(CONFIGURATION, SystemdSealer()), {}
    for name in ("live", "previous", "staging"):
        directory = getattr(store, name)
        if not directory.exists():
            found[name] = None
            continue
        found[name] = {"files": tree(directory), "access": {
            path.name: access(path) for path in (directory, *sorted(directory.iterdir()))}}
        if name != "staging":
            found[name]["version"] = store.verify(directory)["version"]
            found[name]["values"] = {each: hashlib.sha256(store.sealer.unseal(
                each, (directory / (each + ".cred")).read_bytes()).encode()).hexdigest() for each in NAMES}
    return found


def kept():
    """The collector's own state: archives, and the ledger of attempts. The service answers
    before it removes its staging directory, so this waits for that."""
    until(lambda: not (STATE / "archives/.work").exists(), "the collector left its staging directory")
    ledger = STATE / "attempts.v1"
    lines = ledger.read_text().splitlines() if ledger.exists() else [None]
    return {"archives": tree(STATE / "archives"), "ledger": {
        "sha256": digest(ledger) if ledger.exists() else None, "boot": lines[0], "attempts": len(lines) - 1,
        "ticks": [int(line) for line in lines[1:]]}}


def credential_headers(request):
    """Extract the pair without collapsing repeated fields or reporting any value."""
    head, separator, body = request.partition(b"\r\n\r\n")
    need(separator and not body, "invalid request framing")
    fields = {}
    for line in head.split(b"\r\n")[1:]:
        name, colon, value = line.partition(b":")
        need(colon and re.fullmatch(rb"[!#$%&'*+.^_`|~0-9A-Za-z-]+", name) and
             not re.search(rb"[\x00-\x08\x0a-\x1f\x7f]", value), "malformed header")
        name = name.upper()
        if name in HEADERS.values():
            need(name not in fields, "duplicate credential header")
            value = value.strip(b" \t")
            need(re.fullmatch(rb"[A-Za-z0-9._~-]{1,255}", value), "malformed credential header")
            fields[name] = hashlib.sha256(value).hexdigest()
    need(len(fields) == len(HEADERS), "missing credential header")
    return {name: fields[header] for name, header in HEADERS.items()}


class Collector:
    """The installed unit, the clients of its socket and the loopback provider."""

    def __init__(self, provider):
        self.provider = provider

    def start(self, synthetic=True):
        """Starts the unit as installed or, if `synthetic`, with the executable whose only
        difference is the loopback destination."""
        DROPIN.unlink(missing_ok=True)
        if synthetic:
            DROPIN.parent.mkdir(parents=True, exist_ok=True)
            DROPIN.write_text(f"[Service]\nExecStart=\nExecStart={FIXTURE}\n"
                              f"Environment=TEST_TLS_PORT={self.provider.port} TEST_TLS_CA={TLS}/ca.pem\n")
        command("systemctl", "daemon-reload")
        command("systemctl", "reset-failed", UNIT, check=False)  # So many starts would reach systemd's limit.
        command("systemctl", "start", UNIT)
        until(SOCKET.exists, "the collector is not ready")
        return self.look()  # Observe this invocation before any client operation.

    def stop(self):
        command("systemctl", "stop", UNIT)
        return stopped()

    def status(self):
        found = as_user("mddev", CLIENT, "status")
        need(found.returncode == 0, "the collector gives no status")
        return json.loads(found.stdout)

    def look(self):
        """The effective unit, as systemd and the kernel show it."""
        def loaded(name):
            unit = "/org/freedesktop/systemd1/unit/marketdata_2eservice"
            return json.loads(command("busctl", "--json=short", "get-property", "org.freedesktop.systemd1", unit,
                                      "org.freedesktop.systemd1.Service", name))["data"]
        shown = command("systemctl", "show", *(f"--property={name}" for name in (*SANDBOX, "MainPID", "DropInPaths")), UNIT)
        shown = dict(line.partition("=")[::2] for line in shown.splitlines())
        process = Path("/proc", shown.pop("MainPID"))
        dropins = shown.pop("DropInPaths").split()
        environment = (process / "environ").read_bytes()
        need(not leaked(environment) and not any(token.encode() in environment for token in TOKENS),
             "the collector environment contains a value or token")
        variables = [item.partition(b"=")[0].decode() for item in environment.split(b"\0")[:-1]]
        return {"executable": digest(process / "exe"), "plain": loaded("LoadCredential"),
                "encrypted": loaded("LoadCredentialEncrypted"), "sandbox": shown, "variables": sorted(variables),
                "dropins": {path: Path(path).read_text() for path in dropins}, "unit": digest(INSTALLED_UNIT),
                "access": {str(path): access(path) for path in (SOCKET, SOCKET.parent, STATE)}}

    def collect(self):
        """Collects once. Reports the digests of the two values that the provider received."""
        before = len(self.provider.requests)
        # Same clock and truncation as marketdata_monotonic_ms. Reservation and finish
        # happen between these samples, not necessarily in the same millisecond.
        start = time.monotonic_ns() // 1_000_000
        found = as_user("mddev", CLIENT, *ARGS)
        end = time.monotonic_ns() // 1_000_000
        reply = json.loads(found.stdout)
        received = [credential_headers(request) for request in self.provider.requests[before:]]
        return {"exit": found.returncode, "reply": reply, "received": received, "kept": kept(), "interval_ms": [start, end]}


def install():
    """Makes the accounts and installs the production files, as the administrator's guide does."""
    command("groupadd", "marketdata-clients")
    for user in ("marketdata", "mddev", "mdoutside", "openbao"):
        command("useradd", "--system", "-U", "-M", "-s", "/usr/sbin/nologin", user)
    command("usermod", "-aG", "marketdata-clients", "mddev")
    CONFIGURATION.mkdir(mode=0o755)
    for source, target, mode in (("build/bin/" + SERVICE.name, SERVICE, "0755"), ("build/bin/" + FIXTURE.name, FIXTURE, "0755"),
                                 ("build/bin/" + CLIENT.name, CLIENT, "0755"), ("deploy/systemd/marketdata.service", INSTALLED_UNIT, "0644"),
                                 ("deploy/systemd/policy.json", CONFIGURATION / "policy.json", "0644")):
        command("install", "-D", "-o", "root", "-g", "root", "-m", mode, ROOT / source, target)
    command("systemd-analyze", "verify", INSTALLED_UNIT)
    TLS.mkdir(mode=0o755)
    certificates(TLS)
    (TLS / "ca.pem").chmod(0o644)


def system():
    """What this guest is, for the record."""
    root = command("findmnt", "-n", "-o", "SOURCE,FSTYPE,OPTIONS", "/").split()
    return {"virtualization": command("systemd-detect-virt"), "kernel": os.uname().release, "root": root,
            "debian": Path("/etc/debian_version").read_text().strip(), "systemd": command("systemctl", "--version").splitlines()[0],
            "python": sys.version.split()[0], "openssl": command("openssl", "version"), "init": Path("/proc/1/comm").read_text().strip(),
            "interfaces": sorted(os.listdir("/sys/class/net")), "swap": Path("/proc/swaps").read_text().count("\n") - 1,
            "cache": Path("/sys/block/vda/queue/write_cache").read_text().strip(), "uptime": uptime()}


class Scenarios:
    """Each method is one mandatory scenario and returns what it observed."""

    def __init__(self, vault, collector):
        self.vault, self.collector = vault, collector

    def refresh(self, version, *fault, **files):
        handover(self.vault, **files)
        return provisioner("refresh", version, *fault)

    def unchanged(self, action):
        """Does something that has to be refused, and compares all generations."""
        before = generations()
        began = time.monotonic()
        result = action()
        return {"result": result, "seconds": round(time.monotonic() - began, 2), "before": before, "after": generations(),
                "status": self.collector.status()}

    def initial_provisioning(self):
        key = access(HOST_KEY)
        health = self.vault.create()
        self.vault.write(1)
        before = generations()
        result = self.refresh(1)
        look = self.collector.start(synthetic=False)
        facts = {"host_key": [key, access(HOST_KEY)], "health": [health, self.vault.health()], "result": result, "before": before,
                 "after": generations(), "status": self.collector.status(), "look": look, "kept": kept(),
                 "vault": digest(Path("/proc", command("systemctl", "show", "-P", "MainPID", VAULT), "exe")),
                 "accepted": self.collector.provider.accepted}
        return {**facts, "stopped": self.collector.stop()}

    def encrypted_collection(self):
        return {"look": self.collector.start(), "generations": generations(), "collected": self.collector.collect()}

    def credential_rotation(self):
        self.vault.write(2)
        publication = self.unchanged(lambda: self.refresh(2))
        before = kept()
        ended = self.collector.stop()
        result = self.refresh(2)
        after, state = generations(), kept()
        return {"look": self.collector.start(), "publication": publication, "stopped": ended, "result": result,
                "generations": after, "kept": [before, state],
                "collected": self.collector.collect(), "rollback": self.unchanged(lambda: provisioner("rollback"))}

    def vault_outage_and_sealed_restart(self):
        facts = {}
        wrappers = [self.vault.wrapped(), self.vault.wrapped()]
        for name, change in (("stopped", self.vault.close), ("sealed", self.vault.open)):
            change()
            facts[name] = {"health": self.vault.health(), "refresh": self.unchanged(lambda: self.refresh(1, wrapped=wrappers.pop())),
                           "running": self.collector.collect(), "ended": self.collector.stop()}
            facts[name].update(look=self.collector.start(), restarted=self.collector.collect(),
                               after_collection=self.collector.look(), health_after=self.vault.health())
        self.vault.unseal(self.vault.shares[-THRESHOLD:])
        return {**facts, "health": self.vault.health()}

    def rollback(self):
        before = generations(), kept()
        ended = self.collector.stop()
        result = provisioner("rollback")
        after = generations(), kept()
        return {"look": self.collector.start(), "stopped": ended, "result": result,
                "generations": [before[0], after[0]], "kept": [before[1], after[1]],
                "collected": self.collector.collect()}

    def rejected_refreshes(self):
        good = {name: marker(name, 3) for name in NAMES}
        self.vault.record(3, {NAMES[0]: good[NAMES[0]]})
        self.vault.record(4, {**good, "other": "invented"})
        self.vault.record(5, {**good, NAMES[1]: "not valid"})
        for version, operation in ((6, "delete"), (7, "destroy")):
            self.vault.record(version, good)
            self.vault.change(operation, version)
        spent = self.vault.wrapped()
        status, reply = self.vault.call("POST", "sys/wrapping/unwrap", {}, spent)
        need(status == 200, "the wrapper did not work once")
        TOKENS.add(json.loads(reply)["data"]["secret_id"])
        other = persistence.Authority(ADMINISTRATOR / "other-ca").certificate
        role, facts = self.vault.role, {}

        def with_role(value):
            self.vault.role = value
            try:
                return self.refresh(2)
            finally:
                self.vault.role = role

        def without_key():
            """systemd-creds finds no host key and cannot make one."""
            handover(self.vault)
            script = 'mount -t tmpfs -o ro none /var/lib/systemd && exec "$@"'
            return Provisioner("refresh", 2, prefix=("unshare", "--mount", "--propagation", "private", "sh", "-c", script, "sh")).result()

        def competing():
            owner = self.paused(2, "before_publication")
            try:
                return [self.refresh(2), provisioner("recover"), provisioner("rollback")]
            finally:
                owner.kill()
                need(provisioner("recover") == "done", "the interrupted owner was not cleaned up")
        for name, action in (
                ("version_zero", lambda: self.refresh(0)), ("version_negative", lambda: self.refresh(-1)),
                ("missing", lambda: self.refresh(8)), ("deleted", lambda: self.refresh(6)), ("destroyed", lambda: self.refresh(7)),
                ("spent_wrapper", lambda: self.refresh(2, wrapped=spent)), ("unknown_role", lambda: with_role("invented")),
                ("another_ca", lambda: self.refresh(2, authority=other)), ("incomplete", lambda: self.refresh(3)),
                ("unexpected", lambda: self.refresh(4)), ("invalid", lambda: self.refresh(5)), ("encryption", without_key),
                ("damaged", lambda: self.refresh(2, "validation", "damage")),
                ("replaced", lambda: self.refresh(2, "validation", "replace")), ("competing", competing)):
            facts[name] = self.unchanged(action)
        wrapped = [self.vault.wrapped(), self.vault.wrapped()]
        self.vault.close()
        facts["unavailable"] = self.unchanged(lambda: self.refresh(2, wrapped=wrapped.pop()))
        with socket.create_server(adapter.ADDRESS):  # Accepts connections, but never answers.
            facts["silent"] = self.unchanged(lambda: self.refresh(2, wrapped=wrapped.pop()))
        self.vault.open()
        self.vault.unseal(self.vault.shares[:THRESHOLD])
        return {"rejected": facts, "collected": self.collector.collect()}

    def paused(self, version, stage):
        handover(self.vault)
        process = Provisioner("refresh", version, stage, "pause")
        need(process.line("reached") == stage, "another stage was reached")
        return process

    def interrupted_provisioning(self):
        self.collector.stop()
        before, facts = generations(), []
        for stage in (*BEFORE_RENAME, "after_publication"):
            code = self.paused(2, stage).kill()
            killed = generations()
            facts.append({"stage": stage, "exit": code, "killed": killed, "recovery": provisioner("recover"), "recovered": generations()})
        return {"look": self.collector.start(), "before": before, "stages": facts, "collected": self.collector.collect()}

    def durable(self):
        """What a reboot has to keep."""
        return {"vault": self.vault.fingerprint(), "kept": kept(), "generations": generations(), "host_key": digest(HOST_KEY)}

    def guest_reboot(self):
        """The second boot. The host compares it with what the first one reported."""
        until(lambda: self.vault.health() is not None, "the vault did not start")
        facts = {"health": [self.vault.health()], "kept": kept(), "generations": generations(), "host_key": digest(HOST_KEY)}
        facts.update(production=self.collector.start(synthetic=False), status=self.collector.status())
        self.collector.stop()
        facts["look"] = self.collector.start()
        facts.update(early_uptime=uptime(), early=self.collector.collect())  # The old ledger still limits it.
        until(lambda: uptime() > 63, "the clock stands still", 90)
        facts.update(collected=self.collector.collect(), after_collection=self.collector.look())
        facts["health"].append(self.vault.health())
        self.vault.unseal(self.vault.shares[1:1 + THRESHOLD])
        facts["health"].append(self.vault.health())
        facts["vault"] = self.vault.fingerprint()
        self.vault.record(8, {name: marker(name, 3) for name in NAMES})
        facts["stopped"] = self.collector.stop()
        facts["result"] = self.refresh(8)
        facts["provisioned"] = generations()
        facts["final_look"] = self.collector.start()
        facts["final"] = self.collector.collect()
        return facts

    def audit_isolation_and_cleanup(self):
        look, denied = self.collector.look(), []
        FILES.mkdir(mode=0o700, exist_ok=True)
        secret = [CONFIGURATION / "credentials" / (name + ".cred") for name in NAMES]
        secret += [CONFIGURATION / "credentials.previous" / (name + ".cred") for name in NAMES]
        secret += [ADMINISTRATOR / "state.json", ADMINISTRATOR / "ca/ca.key", BASE / "config/server.key",
                   BASE / "storage/raft/raft.db", BASE / "audit/audit.log", HOST_KEY, FILES]
        for user in ("marketdata", "mddev", "mdoutside"):
            for path in (*secret, *(() if user == "marketdata" else (STATE / "attempts.v1",))):
                need(path.exists(), "a private path is missing")
                found = as_user(user, "ls" if path.is_dir() else "cat", path)
                denied.append([user, str(path), found.returncode != 0 and "Permission denied" in found.stderr])
        outside = as_user("mdoutside", CLIENT, "status")
        process = command("systemctl", "show", "-P", "MainPID", UNIT)
        copy = f"/run/credentials/{UNIT}/{NAMES[0]}"
        inside = ("nsenter", "-t", process, "-m", "--")
        delivered = [command(*inside, "test", "-f", copy, check=False).returncode,
                     command(*inside, "setpriv", "--reuid", "mddev", "--regid", "mddev", "--init-groups", "test", "-r", copy,
                             check=False).returncode]
        ended = self.collector.stop()
        self.vault.close()
        shutil.rmtree(FILES)
        audit = (BASE / "audit/audit.log").read_bytes()
        journal = subprocess.run(["journalctl", "--all", "-o", "export"], env=ENV, capture_output=True, timeout=60).stdout
        boots = {line for line in journal.split(b"\n") if line.startswith(b"_BOOT_ID=")}
        tokens = [token.encode() for token in TOKENS]
        control = Path("/run/control")  # In memory. Shows that the search finds a value.
        control.write_text(marker(NAMES[0], 1))
        found = search(PATTERNS)
        control.unlink()
        return {"kept": kept(), "look": look, "denied": denied, "outside": [outside.returncode, outside.stdout], "delivered": delivered,
                "stopped": ended, "health": self.vault.health(), "tokens": len(tokens), "boots": len(boots),
                "journal": [leaked(journal), any(token in journal for token in tokens), UNIT.encode() in journal, VAULT.encode() in journal],
                "audit": [leaked(audit), any(token in audit for token in tokens), KV_PATH.encode() in audit, b"hmac-sha256:" in audit],
                "files": {"values": found, "tokens": search(tokens)}, "left": [str(p) for p in (FILES, SOCKET) if p.exists()]}


def search(patterns, places=("/", "/run", "/tmp")):
    """Names every file on these file systems, by default the disk, /run and /tmp, that holds
    one of the patterns. They are in memory only, and in no argument."""
    memory = os.memfd_create("patterns")
    os.write(memory, b"\n".join(patterns))
    script = f"find {' '.join(places)} -xdev -type f -print0 | xargs -0 grep -laF -f /proc/self/fd/{memory} --"
    found = subprocess.run(["sh", "-c", script], env=ENV, capture_output=True, text=True, timeout=300, pass_fds=(memory,))
    os.close(memory)
    need(not found.stderr, "the search could not read every file")
    return sorted(set(found.stdout.splitlines()))


FIRST = ("initial_provisioning", "encrypted_collection", "credential_rotation", "vault_outage_and_sealed_restart",
         "rollback", "rejected_refreshes", "interrupted_provisioning")
SECOND = ("guest_reboot", "audit_isolation_and_cleanup")


def serve():
    """Becomes the server: the recorded release, from sealed memory, without privileges."""
    disposable.require()
    copy = qualification.sealed(ROOT / "bao")
    need(qualification.pinned(f"/proc/self/fd/{copy}"), "not the recorded executable")
    user = pwd.getpwnam("openbao")
    os.umask(0o077)
    os.setgroups([])
    os.setgid(user.pw_gid)
    os.setuid(user.pw_uid)
    os.execve(copy, ["bao", "server", f"-config={BASE}/config/server.hcl"], {**ENV, "HOME": str(BASE)})


def play(mode, vault, report, scenarios):
    first = vault.root is None
    for name in FIRST if first else SECOND:
        began = time.monotonic()
        facts = getattr(scenarios, name)()
        report("scenario", name=name, observed=facts, seconds=round(time.monotonic() - began, 2))
        if mode == "failing":
            raise Failed("on request")
        if mode == "interrupted":
            report("ready")
            while True:  # Provisions until the host ends the machine.
                scenarios.collector.stop()
                scenarios.refresh(1)
    if first:
        report("rebooting", durable=scenarios.durable())
        vault.save(number=report.number)
    else:
        report("finished")
    command("systemctl", "--no-block", "reboot" if first else "poweroff")


def main():
    run = disposable.require()
    mode = json.loads(Path("/", disposable.PLAN).read_text())["mode"]
    os.umask(0o022)
    vault = Administrator()
    number = vault.load()["number"] if (ADMINISTRATOR / "state.json").exists() else 0
    report = Report(run, number)
    try:
        report("started", **system())
        if number == 0:
            install()
        with server(TLS, routes={TARGET: response(PAGE)}) as provider:
            play(mode, vault, report, Scenarios(vault, Collector(provider)))
    except BaseException as error:  # Names the place. The text could hold a value.
        places = [f"{Path(frame.filename).name}:{frame.lineno}" for frame in traceback.extract_tb(error.__traceback__)]
        report("failed", what=str(error) if isinstance(error, Failed) else type(error).__name__, where=places[-6:])
        command("systemctl", "--no-block", "poweroff")


if __name__ == "__main__":
    serve() if sys.argv[1:] == ["serve"] else main()
