# SPDX-License-Identifier: Apache-2.0
"""What runs in the disposable guest of the network check. It observes and gives no verdict.

disposable.py starts this file at each boot, after its checks. The guest has no network
device. Its own network namespace keeps only loopback, and `build` makes others that are
connected with each other and with nothing else:

    server         the rendered files of truenas-vm/, the real units, nftables and OpenBao
    authorized     the one address that the worksheet allows
    unauthorized   another address in the same network
    restore        no neighbour at all; a replacement server for the snapshot
    switch         the bridge between the first three

The host renders the configuration and packs it with the Debian packages. This file does not
know whether the configuration has a deliberate fault: network_evidence.py finds that.
"""

import contextlib
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import socket
import ssl
import struct
import subprocess
import sys
import tarfile
import time
import traceback

import adapter
import disposable
import guest
from guest import ADMINISTRATOR, Failed, access, command, digest, need, search, uptime
import integration_persistence as persistence
from integration_persistence import HOST, THRESHOLD
from provisioning import KV_PATH, NAMES, ProvisioningError, parse_response
from qualification import MOUNT, RECORD
from synthetic import ENV, HERE, PATTERNS, ROOT, TOKENS, leaked, marker

sys.path.insert(0, str(HERE / "truenas-vm"))
import prepare  # noqa: E402

INPUT = ROOT / "network"  # What the host rendered and packed for this run.
UNIT, SNAPSHOT_UNIT = "openbao.service", "openbao-snapshot.service"
RAFT, AUDIT, SNAPSHOTS = map(Path, ("/var/lib/openbao", "/var/log/openbao", "/srv/openbao-snapshots"))
SERVER = "198.51.100.10", "2001:db8::10"
CLIENTS = {"authorized": ("198.51.100.20", "2001:db8::20"), "unauthorized": ("198.51.100.30", "2001:db8::30")}
SPACES = ("switch", "server", *CLIENTS, "restore")
NAMESPACE = "[Service]\nNetworkNamespacePath=/run/netns/server\n"
SHOWN = ("User", "Group", "NoNewPrivileges", "ProtectSystem", "ProtectHome", "PrivateTmp", "PrivateDevices", "CapabilityBoundingSet",
         "AmbientCapabilities", "ReadWritePaths", "LimitCORE", "MemorySwapMax", "UMask", "Type", "Requires", "RequiresMountsFor")
DENIED = (("POST", KV_PATH), ("DELETE", KV_PATH), ("LIST", KV_PATH), ("GET", KV_PATH + "-other"),
          ("GET", f"{MOUNT}/metadata/{RECORD}"), ("POST", f"{MOUNT}/destroy/{RECORD}"), ("GET", "sys/mounts"),
          ("GET", "sys/audit"), ("GET", "sys/storage/raft/snapshot"), ("PUT", "sys/seal"), ("POST", "auth/token/create"))
# Client, target and port of each connection that is tried with and without the rules.
PROBES = (("unauthorized", SERVER[0], 8200), ("unauthorized", SERVER[0], 8201), ("authorized", SERVER[0], 8201),
          ("unauthorized", SERVER[0], 22), ("authorized", SERVER[1], 8200), ("unauthorized", SERVER[1], 8200),
          ("authorized", SERVER[1], 8201), ("unauthorized", SERVER[1], 8201))


@contextlib.contextmanager
def inside(space):
    """Moves this thread to a namespace. A socket stays where it was made."""
    here, there = (os.open(path, os.O_RDONLY | os.O_CLOEXEC) for path in ("/proc/thread-self/ns/net", f"/run/netns/{space}"))
    try:
        os.setns(there, os.CLONE_NEWNET)
        try:
            yield
        finally:
            os.setns(here, os.CLONE_NEWNET)
    finally:
        os.close(here)
        os.close(there)


def build():
    """Makes the namespaces. Fixed hardware addresses and neighbours keep neighbour discovery
    out of the evidence: a blocked IPv6 connection is then a blocked TCP packet."""
    need(os.listdir("/sys/class/net") == ["lo"] and not os.path.exists("/run/netns"), "there is another network")
    for space in SPACES:
        command("ip", "netns", "add", space)
        command("ip", "-n", space, "link", "set", "lo", "up")
    command("ip", "-n", "switch", "link", "add", "bridge", "type", "bridge")
    command("ip", "-n", "switch", "link", "set", "bridge", "up")
    places = {"server": SERVER, **CLIENTS}
    hardware = {space: "02:00:00:00:00:" + four.rpartition(".")[2] for space, (four, _) in places.items()}
    for space, (four, six) in places.items():
        command("ip", "-n", "switch", "link", "add", space, "type", "veth", "peer", "name", "eth0", "netns", space)
        with inside(space):
            for name, value in (("accept_ra", 0), ("router_solicitations", 0), ("addr_gen_mode", 1)):
                Path("/proc/sys/net/ipv6/conf/eth0", name).write_text(str(value))
        command("ip", "-n", space, "link", "set", "eth0", "address", hardware[space], "up")
        command("ip", "-n", "switch", "link", "set", space, "master", "bridge", "up")
        command("ip", "-n", space, "address", "add", four + "/24", "dev", "eth0")
        command("ip", "-n", space, "address", "add", six + "/64", "dev", "eth0", "nodad")
        for other, (_, address) in places.items():
            if other != space:
                command("ip", "-n", space, "neighbour", "replace", address, "lladdr", hardware[other], "dev", "eth0", "nud", "permanent")
    # The replacement server has the same address, but nobody else is there.
    command("ip", "-n", "restore", "address", "add", SERVER[0] + "/32", "dev", "lo")


def network():
    """The interfaces of every namespace, with the guest's own as the empty name."""
    found = {"": sorted(os.listdir("/sys/class/net"))}
    for space in SPACES:
        shown = json.loads(command("ip", "-j", "-n", space, "address"))
        found[space] = {link["ifname"]: sorted(each["local"] for each in link["addr_info"]) for link in shown}
    return found


def nft(*words):
    return command("nsenter", "--net=/run/netns/server", "nft", *words)


def counters():
    """The packets that each named counter of the server's rules has seen."""
    return {each["counter"]["name"]: each["counter"]["packets"] for each in json.loads(nft("-j", "list", "counters"))["nftables"] if "counter" in each}


def counted(action):
    """Returns the result, and by how much each counter has grown."""
    before = counters()
    result = action()
    return result, {name: count - before.get(name, 0) for name, count in counters().items() if count != before.get(name, 0)}


def connect(space, target, port, seconds=1.5):
    """Tries one TCP connection. The kernel names the source address that it used."""
    with inside(space):
        peer = socket.socket(socket.AF_INET6 if ":" in target else socket.AF_INET)
    with peer:
        peer.settimeout(seconds)
        try:
            peer.connect((target, port))
            outcome = "connected"
        except TimeoutError:
            outcome = "no answer"
        except OSError as error:
            outcome = os.strerror(error.errno)
        return {"client": space, "source": peer.getsockname()[0], "target": target, "port": port, "outcome": outcome}


def probe(*connection):
    found, grown = counted(lambda: connect(*connection))
    return {**found, "counters": grown}


def quiet(seconds=3):
    """What the counters see while nobody connects. Multicast of new interfaces has to end first."""
    deadline = time.monotonic() + 60
    while True:
        _, grown = counted(lambda: time.sleep(seconds))
        if not grown or time.monotonic() > deadline:
            return grown


def listening(process):
    """Every TCP listener and UDP socket in the namespace of the process."""
    found = []
    for kind in ("tcp", "tcp6", "udp", "udp6"):
        for line in Path("/proc", process, "net", kind).read_text().splitlines()[1:]:
            _, local, _, state = line.split()[:4]
            if state == "0A" or kind.startswith("udp"):
                address, _, port = local.partition(":")
                words = [int(address[start:start + 8], 16) for start in range(0, len(address), 8)]
                family = socket.AF_INET6 if kind.endswith("6") else socket.AF_INET
                found.append([kind, socket.inet_ntop(family, struct.pack(f"={len(words)}I", *words)), int(port, 16)])
    return sorted(found)


def show(unit, *names):
    shown = command("systemctl", "show", *(f"--property={name}" for name in names), unit)
    return dict(line.partition("=")[::2] for line in shown.splitlines())


def start(unit):
    """Starts a unit. Returns whether that worked, and what its scripts and systemd's own
    assertions said. AssertResult would not do: it is also `no` for a unit never tried."""
    command("systemctl", "reset-failed", unit, check=False)
    cursor = command("journalctl", "-n", "0", "--show-cursor", "-q").rpartition("cursor: ")[2]
    done = command("systemctl", "start", unit, check=False).returncode == 0
    command("journalctl", "--sync")
    said = command("journalctl", "-q", "-o", "cat", "--after-cursor=" + cursor, "-u", unit)
    return {"started": done, "said": [line for line in said.splitlines() if re.match(
        r"openbao-(preflight|check-certificate|snapshot): |\S+: Starting requested but asserts failed|Assertion failed for ", line)]}


def place(source, target, owner, group, mode):
    command("install", "-D", "-o", owner, "-g", group, "-m", f"{mode:04o}", source, target)


class Administrator(guest.Administrator):
    """The administrator, who works from the authorized client."""

    where = "authorized"

    @staticmethod
    def active():
        return command("systemctl", "is-active", UNIT, check=False).stdout.strip() == "active"

    def connected(self):
        with inside(self.where):
            return socket.create_connection((SERVER[0], 8200), timeout=10)

    def call(self, method, path, body=None, token=None, headers=(), context=None, host=HOST):
        connection, plain = http.client.HTTPConnection(HOST, 8200), self.connected()
        try:
            connection.sock = (context or self.context).wrap_socket(plain, server_hostname=host)
            connection.request(method, "/v1/" + path, None if body is None else json.dumps(body),
                               {**({"X-Vault-Token": token} if token else {}), **dict(headers)})
            self.version = connection.sock.version()
            self.presented = hashlib.sha256(connection.sock.getpeercert(True)).hexdigest()
            reply = connection.getresponse()
            return reply.status, reply.read()
        finally:
            connection.close()
            plain.close()

    def issued(self, name, days, host=HOST):
        """A certificate for this host, which the private CA signs."""
        settings = self.authority.directory / "ca.cnf"
        text = settings.read_text()
        settings.write_text(text.replace("DNS:" + HOST, "DNS:" + host))
        try:
            return self.authority.issue(name, -3600, days * 86400)
        finally:
            settings.write_text(text)

    def present(self, certificate):
        """Installs a certificate and key as the guide does. Returns the certificate's digest."""
        for source, name in zip(certificate, ("server.crt", "server.key")):
            place(source, "/etc/openbao/tls/" + name, *prepare.OTHERS["/etc/openbao/tls/" + name])
        return hashlib.sha256(ssl.PEM_cert_to_DER_cert(certificate[0].read_text())).hexdigest()

    def open(self):
        found = start(UNIT)
        need(found["started"], "the server did not start")
        self.until(lambda: self.health() is not None)

    def close(self):
        command("systemctl", "stop", UNIT)
        need(self.health() is None, "the server still answers")

    def cli(self, *arguments, where="server", data=b""):
        """Runs the installed `bao`, whose token comes from a private file and a share from stdin."""
        home = ADMINISTRATOR / "home"
        home.mkdir(mode=0o700, exist_ok=True)
        (home / ".vault-token").write_text(self.root)
        env = {**ENV, "HOME": str(home), "BAO_ADDR": f"https://{HOST}:8200", "BAO_CACERT": str(ADMINISTRATOR / "ca/ca.crt")}
        result = subprocess.run(["nsenter", f"--net=/run/netns/{where}", "/usr/local/bin/bao", *map(str, arguments)], env=env, input=data,
                                capture_output=True, timeout=60)
        (home / ".vault-token").unlink()
        return result.returncode, result.stdout + result.stderr

    def name_administrator(self):
        """Creates the named administrator who replaces the root token."""
        self.password = secrets.token_urlsafe(24)
        TOKENS.add(self.password)
        self.admin("PUT", "sys/policies/acl/administrator", {"policy": (HERE / "truenas-vm/policies/administrator.hcl").read_text()})
        self.admin("POST", "sys/auth/userpass", {"type": "userpass"})
        self.admin("POST", "auth/userpass/users/operator", {"password": self.password, "token_policies": "administrator",
                                                            "token_ttl": "1h", "token_max_ttl": "1h"})

    @contextlib.contextmanager
    def named(self):
        """Logs in as that administrator, whose token then stands in for the root token."""
        status, reply = self.call("POST", "auth/userpass/login/operator", {"password": self.password})
        need(status == 200, "the named administrator cannot log in")
        root, self.root = self.root, json.loads(reply)["auth"]["client_token"]
        TOKENS.add(self.root)
        try:
            yield
        finally:
            self.root = root

    def token(self, policy, **more):
        reply = self.admin("POST", "auth/token/create-orphan", {"policies": [policy], "no_default_policy": True, **more})
        TOKENS.add(reply["auth"]["client_token"])
        return reply["auth"]["client_token"]

    def quorum(self, operation, *options):
        """Starts an operation that needs three holders, and gives it their shares. Returns the
        last answer, or None if it was refused."""
        status, reply = self.cli("operator", operation, "-init", "-format=json", *options)
        for share in self.shares[:THRESHOLD] if status == 0 else ():
            nonce = json.loads(reply)["nonce"]
            status, reply = self.cli("operator", operation, "-nonce=" + nonce, "-format=json", "-", data=share.encode())
            if status:
                break
        return json.loads(reply) if status == 0 else None

    def new_root(self):
        """Makes a root token as the named administrator with three shares; returns whether it
        is one, and whether it is gone after its revocation."""
        password = self.cli("operator", "generate-root", "-generate-otp")[1].decode().split()[-1]
        TOKENS.add(password)
        made = self.quorum("generate-root", "-otp=" + password)
        need(made, "no root token could be made")
        encoded = made.get("encoded_root_token") or made["encoded_token"]
        token = self.cli("operator", "generate-root", "-decode=" + encoded, "-otp=" + password)[1].decode().split()[-1]
        TOKENS.update((encoded, token))
        path = f"{KV_PATH}?version=3"
        return [self.call("GET", path, token=token)[0], self.call("POST", "auth/token/revoke-self", {}, token)[0], self.call("GET", path, token=token)[0]]

    def new_shares(self):
        """Replaces the five shares, seals the server and tries the old and the new ones."""
        made = self.quorum("rotate-keys", f"-key-shares={persistence.SHARES}", f"-key-threshold={THRESHOLD}")
        need(made, "no new shares could be made")
        old, self.shares = self.shares, made["keys_base64"]
        TOKENS.update((*made["keys"], *made["keys_base64"]))
        self.admin("PUT", "sys/seal")
        self.until(lambda: self.health() == 503)
        refused = [self.offer(share)[0] for share in old[:THRESHOLD]]
        self.unseal(self.shares[:THRESHOLD])
        return [len(set(self.shares) - set(old)), refused, self.health()]

    def read(self, version):
        """Reads one version as root. Returns the status and the number of the request."""
        status, reply = self.call("GET", f"{KV_PATH}?version={version}", token=self.root)
        return status, json.loads(reply).get("request_id")


class Provisioner(adapter.Client):
    """The unchanged login and read of adapter.py, from the authorized client's namespace."""

    def __init__(self, administrator, wrapped=None):
        guest.handover(administrator, wrapped)
        super().__init__()

    def call(self, *request):
        with inside("authorized"):
            plain = socket.create_connection((SERVER[0], 8200), timeout=adapter.CONNECT)
        return adapter.exchange(self.context.wrap_socket(plain, server_hostname=HOST, do_handshake_on_connect=False), *request)

    def provision(self, version):
        """Returns the digests of the pair, or the category of the refusal."""
        try:
            pair = parse_response(*self.fetch(KV_PATH, version), version)
            return {name: hashlib.sha256(pair.value(name).encode()).hexdigest() for name in NAMES}
        except ProvisioningError as error:
            return error.category
        except OSError:
            return "no connection"


class Scenarios:
    """Each method is one mandatory scenario and returns what it observed."""

    def __init__(self, administrator, plan):
        self.vault, self.plan = administrator, plan

    def installation(self):
        """Follows the operator's guide, with the files that the host rendered."""
        packages = sorted((INPUT / "packages").iterdir())
        command("dpkg", "--force-confnew", "-i", *packages)
        # It would wait for a network device, which this guest does not have.
        command("systemctl", "mask", "systemd-networkd-wait-online.service")
        files = INPUT / "files"
        place(files / "openbao.sysusers", *prepare.INVENTORY["openbao.sysusers"])
        command("systemd-sysusers")
        for path, (user, group, mode) in prepare.DIRECTORIES.items():
            command("install", "-d", "-o", user, "-g", group, "-m", f"{mode:04o}", path)
        for name, target in prepare.INVENTORY.items():
            if target:
                place(files / name, *target)
        place(ROOT / "bao", "/usr/local/bin/bao", *prepare.OTHERS["/usr/local/bin/bao"])
        for number, label in enumerate(("openbao-raft", "openbao-audit", "openbao-snap")):
            command("mkfs.ext4", "-q", "-m", "0", "-L", label, f"/dev/disk/by-id/virtio-data-{number}")
        command("udevadm", "settle")
        with open("/etc/fstab", "a") as table:
            table.write((files / "fstab.openbao").read_text())
        with open("/etc/hosts", "a") as table:
            table.write(f"{SERVER[0]} {HOST}\n")
        for unit in ("nftables.service", UNIT, SNAPSHOT_UNIT):
            directory = Path("/etc/systemd/system", unit + ".d")
            directory.mkdir()
            (directory / "namespace.conf").write_text(NAMESPACE)
        command("systemctl", "daemon-reload")
        ADMINISTRATOR.mkdir(mode=0o700)
        before = os.umask(0o077)
        self.vault.authority = persistence.Authority(ADMINISTRATOR / "ca")
        self.vault.context = self.vault.trust(self.vault.authority)
        self.vault.certificate = self.vault.issued("server", 10, self.plan["certificate"])
        os.umask(before)
        self.vault.present(self.vault.certificate)
        for target in ("/etc/openbao/tls/ca.crt", "/etc/openbao-client/ca.crt"):
            place(self.vault.authority.certificate, target, *prepare.OTHERS[target])
        for path in (RAFT, AUDIT, SNAPSHOTS):
            command("mount", path)
            user, group, mode = prepare.DIRECTORIES[str(path)]
            command("install", "-d", "-o", user, "-g", group, "-m", f"{mode:04o}", path)
            (path / "deployment-id").write_text(self.plan["deployment"] + "\n")
        command("install", "-d", "-o", "openbao", "-g", "openbao", "-m", "0700", RAFT / "raft")
        build()
        units = [name for name, target in prepare.INVENTORY.items() if name.endswith((".service", ".timer"))]
        return {"packages": {path.name: digest(path) for path in packages}, "network": network(), "access": prepare.installed(),
                "files": {name: digest(target[0]) for name, target in prepare.INVENTORY.items() if target},
                "checks": {"systemd": command("systemd-analyze", "verify", *units, check=False).returncode,
                           "nft": command("nft", "-c", "-f", "/etc/nftables.conf", check=False).returncode,
                           "bao": command("/usr/local/bin/bao", "operator", "validate-config", "-config=/etc/openbao/server.hcl", check=False).returncode,
                           "logrotate": command("logrotate", "-d", "/etc/logrotate.d/openbao", check=False).returncode},
                "versions": {"nft": command("nft", "--version"), "bao": command("/usr/local/bin/bao", "version")}}

    def refused_starts(self):
        """The server has to stay down while a prerequisite is missing."""
        facts = {}

        @contextlib.contextmanager
        def changed(path, text):
            status, content = path.stat(), path.read_bytes()
            path.write_text(text)
            try:
                yield
            finally:
                path.write_bytes(content)
                os.chmod(path, status.st_mode & 0o7777)

        def attempt(name):
            facts[name] = {**start(UNIT), "health": self.vault.health()}
            command("systemctl", "stop", UNIT, check=False)
        table, configuration, key = Path("/etc/fstab"), Path("/etc/openbao/server.hcl"), Path("/etc/openbao/tls/server.key")
        with changed(table, "".join(line for line in table.read_text().splitlines(True) if "openbao-audit" not in line)):
            command("umount", AUDIT)
            command("systemctl", "daemon-reload")
            attempt("not_mounted")
        command("systemctl", "daemon-reload")
        command("mount", AUDIT)
        with changed(RAFT / "deployment-id", "another\n"):
            attempt("foreign_disk")
        with changed(configuration, configuration.read_text() + "# {{SERVER_NAME}}\n"):
            attempt("placeholder")
        key.chmod(0o444)
        attempt("readable_key")
        key.chmod(0o440)
        return facts

    def startup(self):
        """The first start, one-time initialization and unsealing."""
        facts = start(UNIT)
        if not facts["started"]:
            command("systemctl", "stop", UNIT, check=False)
            return facts
        self.vault.until(lambda: self.vault.health() is not None)
        facts["health"] = [self.vault.health()]
        self.vault.root, self.vault.shares = self.vault.initialize()
        Path("/etc/openbao/initialized").touch(0o644)
        facts["health"].append(self.vault.health())
        self.vault.unseal(self.vault.shares[:THRESHOLD])
        facts["health"].append(self.vault.health())
        again = self.vault.call("PUT", "sys/init", {"secret_shares": 1, "secret_threshold": 1})[0]
        self.vault.prepare()
        for name, path in (("marketdata-writer", "truenas-vm/policies/marketdata-writer.hcl"),
                           ("openbao-snapshot", "truenas-vm/policies/openbao-snapshot.hcl")):
            self.vault.admin("PUT", "sys/policies/acl/" + name, {"policy": (HERE / path).read_text()})
        self.vault.role = self.vault.create_role()
        self.vault.name_administrator()
        return {**facts, "again": again, "look": self.look()}

    def look(self):
        """The effective service, as systemd, the kernel and the server itself show it."""
        shown = show(UNIT, *SHOWN, "MainPID", "DropInPaths")
        process = shown.pop("MainPID")
        status = dict(line.split(":\t", 1) for line in Path("/proc", process, "status").read_text().splitlines() if ":\t" in line)
        devices = self.vault.admin("GET", "sys/audit")["data"]
        mounted = {line.split()[4]: line.partition(" - ")[2].split()[0] for line in Path("/proc", process, "mountinfo").read_text().splitlines()}
        return {"process": int(process), "executable": digest(Path("/proc", process, "exe")), "unit": shown,
                "dropins": {path: Path(path).read_text() for path in shown.pop("DropInPaths").split()},
                "namespace": os.stat(f"/proc/{process}/ns/net").st_ino == os.stat("/run/netns/server").st_ino,
                "kernel": {name: status[name].split()[0] for name in ("Uid", "CapEff", "NoNewPrivs", "Seccomp")},
                "listening": listening(process), "storage": {str(path): mounted.get(str(path)) for path in (RAFT, AUDIT)},
                "raft": self.vault.admin("GET", "sys/storage/raft/configuration")["data"]["config"]["servers"],
                "audit": {name: [device["type"], device["options"]] for name, device in devices.items()}}

    def reload(self, digest):
        command("systemctl", "reload", UNIT)

        def current():
            with contextlib.suppress(ssl.SSLError):
                self.vault.call("GET", "sys/health", host=HOST, context=self.unchecked())
            return self.vault.presented == digest
        self.vault.until(current)

    @staticmethod
    def unchecked():
        """Only to see which certificate is presented. No credential is sent over it."""
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        context.check_hostname, context.verify_mode = False, ssl.CERT_NONE
        return context

    def trust(self):
        """What a client accepts and refuses, and a renewal without unsealing."""
        vault, facts = self.vault, {}

        def attempt(name, **options):
            try:
                status, _ = vault.call("GET", "sys/health", **options)
                facts[name] = [status, vault.version, vault.presented]
            except ssl.SSLCertVerificationError as error:
                facts[name] = ["certificate", error.verify_message]
            except ssl.SSLError as error:
                facts[name] = ["protocol", error.reason]
        issued = [hashlib.sha256(ssl.PEM_cert_to_DER_cert(vault.certificate[0].read_text())).hexdigest()]
        process = show(UNIT, "MainPID")
        attempt("accepted")
        attempt("another_ca", context=vault.trust(persistence.Authority(ADMINISTRATOR / "other-ca")))
        attempt("another_name", host="other.openbao.test")
        attempt("bare_address", host=SERVER[0])
        old = vault.trust(vault.authority)
        old.maximum_version = ssl.TLSVersion.TLSv1_2
        attempt("tls12", context=old)
        with vault.connected() as plain:
            plain.sendall(b"GET /v1/sys/health HTTP/1.0\r\n\r\n")
            facts["plain"] = plain.makefile("rb").read().decode(errors="replace").splitlines()[0]
        due = start("openbao-certificate.service")  # The first certificate is only valid for ten days.
        issued.append(vault.present(vault.issued("impostor", 90, "other.openbao.test")))
        self.reload(issued[-1])
        attempt("impostor")  # The right server name, but the server shows another identity.
        checked = start("openbao-certificate.service")
        issued.append(vault.present(vault.issued("renewed", 90)))
        self.reload(issued[-1])
        attempt("renewed")
        return {"attempts": facts, "issued": issued, "lifetime": [due, checked, start("openbao-certificate.service")],
                "process": [process, show(UNIT, "MainPID")], "health": vault.health()}

    def provisioning(self):
        """Separate identities: one writes, another reads one version, once."""
        vault = self.vault
        with vault.named():
            writer = vault.token("marketdata-writer", ttl="5m")
        written = []
        for version in (1, 2):
            status, reply = vault.call("POST", KV_PATH, {"options": {"cas": version - 1},
                                                          "data": {name: marker(name, version) for name in NAMES}}, writer)
            written.append([status, json.loads(reply)["data"]["version"]])
        vault.admin("POST", KV_PATH + "-other", {"data": {"x": "invented"}})
        blind = vault.call("GET", f"{KV_PATH}?version=1", token=writer)[0]
        wrapped = vault.wrapped()
        first = Provisioner(vault, wrapped).provision(1)
        spent = Provisioner(vault, wrapped).provision(1)
        limited = vault.issue()  # The same policy, but more than one use.
        denied = [[method, path, vault.call(method, path, {} if method in ("POST", "PUT") else None, limited)[0]] for method, path in DENIED]
        entries = [json.loads(line) for line in (AUDIT / "audit.log").read_text().splitlines()]
        sources = sorted({entry["request"]["remote_address"] for entry in entries if entry["request"].get("path") == KV_PATH})
        return {"written": written, "blind": blind, "read": [first, Provisioner(vault).provision(2)], "spent": spent, "denied": denied,
                "allowed": vault.call("GET", f"{KV_PATH}?version=1", token=limited)[0], "sources": sources}

    @staticmethod
    def ruleset():
        return nft("--stateless", "list", "ruleset")

    def effective_firewall(self):
        """The rules in the kernel, before and after a reload that does not touch the server."""
        process = show(UNIT, "MainPID")
        before = self.ruleset()
        command("systemctl", "reload", "nftables.service")
        return {"rules": [before, self.ruleset()], "process": [process, show(UNIT, "MainPID")],
                "elsewhere": command("nft", "list", "ruleset")}

    def network_denials(self):
        """Tries the same connections without and with the rules. The listeners stay the same.
        OpenBao itself does not listen on the cluster port or on IPv6 there, so stand-ins do:
        otherwise a missing listener could pass for a working firewall."""
        with contextlib.ExitStack() as stack:
            with inside("server"):
                for target, port in ((SERVER[0], 8201), (SERVER[0], 22), (SERVER[1], 8200), (SERVER[1], 8201)):
                    family = socket.AF_INET6 if ":" in target else socket.AF_INET
                    stack.enter_context(socket.create_server((target, port), family=family, backlog=64))
            stack.callback(command, "systemctl", "reload", "nftables.service")
            nft("flush", "ruleset")
            without = [probe(*each) for each in PROBES]
            command("systemctl", "reload", "nftables.service")
            silence = [quiet()]
            under = []
            for each in PROBES:  # An allowed connection right before and after each denial.
                under.append([probe("authorized", SERVER[0], 8200), probe(*each), probe("authorized", SERVER[0], 8200)])
            silence.append(quiet())
            allowed = probe("authorized", SERVER[0], 22)
            nobody = probe("authorized", SERVER[0], 8199)
        return {"without": without, "under": under, "quiet": silence, "admin": allowed, "other_port": nobody, "rules": self.ruleset(),
                "health": self.vault.health()}

    def sealed_restart(self):
        """A stop, refusal of an emptied storage, and a start that needs the shares again."""
        vault = self.vault
        before, process = vault.fingerprint(), show(UNIT, "MainPID")
        wrappers = [vault.wrapped(), vault.wrapped()]
        vault.close()
        facts = {"stopped": Provisioner(vault, wrappers.pop()).provision(2)}
        (RAFT / "raft").rename(RAFT / "kept")
        command("install", "-d", "-o", "openbao", "-g", "openbao", "-m", "0700", RAFT / "raft")
        facts["emptied"] = start(UNIT)
        command("systemctl", "stop", UNIT, check=False)
        (RAFT / "raft").rmdir()
        (RAFT / "kept").rename(RAFT / "raft")
        vault.open()
        facts["health"] = [vault.health()]
        facts["sealed"] = [Provisioner(vault, wrappers.pop()).provision(2), vault.call("GET", "sys/mounts", token=vault.root)[0]]
        share, other, *_ = vault.shares
        facts["offers"] = [vault.offer(each) for each in (share, share, other)]
        facts["health"].append(vault.health())
        facts["offers"].append(vault.offer(vault.shares[-1]))
        vault.until(lambda: vault.health() == 200)
        facts["health"].append(vault.health())
        return {**facts, "kept": [before, vault.fingerprint()], "read": Provisioner(vault).provision(2),
                "process": [process, show(UNIT, "MainPID")], "rules": self.ruleset()}

    @staticmethod
    def journal(*options):
        command("journalctl", "--sync")
        return subprocess.run(["journalctl", "--all", *options], env=ENV, capture_output=True, timeout=60).stdout

    def recorded(self, number):
        """Whether the request is in the file, and in the journal."""
        file = (AUDIT / "audit.log").read_bytes()
        return [number.encode() in file, number.encode() in self.journal("-o", "cat", "-t", "openbao-audit")]

    def audit(self):
        """Both destinations, a rotation, and one destination that cannot write."""
        vault, log = self.vault, AUDIT / "audit.log"
        process = show(UNIT, "MainPID")
        device = {"type": "file", "options": {"file_path": str(AUDIT / "second.log")}}
        facts = {"api": vault.call("PUT", "sys/audit/second", device, vault.root)[0]}
        status, number = vault.read(1)
        facts["both"] = [status, *self.recorded(number)]
        entries = [json.loads(line) for line in log.read_text().splitlines()]
        answer = next(entry for entry in entries if entry["type"] == "response" and entry["request"]["id"] == number)
        facts["hashed"] = [value.startswith("hmac-sha256:") for value in answer["response"]["data"]["data"].values()]
        command("logrotate", "--force", "/etc/logrotate.d/openbao")
        vault.until(log.exists)
        time.sleep(1)  # SIGHUP has no answer. The next request shows whether it arrived.
        status, later = vault.read(1)
        old = (AUDIT / "audit.log.1").read_bytes()
        facts["rotated"] = [status, *self.recorded(later), later.encode() in old, number.encode() in old, access(log)]
        ballast = AUDIT / "ballast"
        with open(ballast, "wb", buffering=0) as output:
            for size in (1 << 20, 4096, 1):
                with contextlib.suppress(OSError):
                    while True:
                        output.write(bytes(size))
        facts["full"] = []
        for _ in range(60):  # The last block of the log can still have room for some entries.
            status, number = vault.read(1)
            facts["full"].append([status, *self.recorded(number)])
            if not facts["full"][-1][1]:
                break
        ballast.unlink()
        status, number = vault.read(1)
        return {**facts, "freed": [status, *self.recorded(number)], "process": [process, show(UNIT, "MainPID")], "health": vault.health()}

    def saved(self):
        found = {path.name: [digest(path), *access(path)] for path in sorted(SNAPSHOTS.glob("*.snap"))}
        return found, sorted(path.name for path in SNAPSHOTS.iterdir() if path.name not in found)

    def snapshot_and_restore(self):
        """The scheduled job with its own identity, then a replacement server without network."""
        vault = self.vault
        with vault.named():
            credential = vault.token("openbao-snapshot", period="72h")
        target = "/etc/openbao/credentials/snapshot-token.cred"
        sealed = subprocess.run(["systemd-creds", "encrypt", "--name=.vault-token", "-", target], input=credential.encode(),
                                env=ENV, capture_output=True, timeout=60)
        need(sealed.returncode == 0, "the token was not sealed")
        facts = {"limits": [vault.call("GET", path, token=credential)[0] for path in (f"{KV_PATH}?version=1", "sys/mounts")], "jobs": [], "files": []}
        for _ in range(3):
            time.sleep(1.1)  # The names have whole seconds.
            facts["jobs"].append(start(SNAPSHOT_UNIT))
            facts["files"].append(self.saved())
        facts["resources"] = {"memory_peak": int(show(UNIT, "MemoryPeak")["MemoryPeak"]), "snapshot": max(SNAPSHOTS.glob("*.snap")).stat().st_size,
                              "storage": sum(path.stat().st_blocks * 512 for path in (RAFT / "raft").rglob("*"))}
        before = vault.fingerprint()
        vault.write(3)  # Too late for the snapshot.
        vault.close()
        time.sleep(1.1)
        facts["jobs"].append(start(SNAPSHOT_UNIT))  # Nothing answers, so the old files have to stay.
        facts["files"].append(self.saved())
        newest = max(SNAPSHOTS.glob("*.snap"))
        with tarfile.open(newest, "r:gz") as archive:  # Compression would hide a value.
            content = b"".join(archive.extractfile(member).read() for member in archive if member.isfile())
        facts["leaks"] = [leaked(content), any(token.encode() in content for token in TOKENS)]
        facts["restored"], facts["before"] = self.restore(newest), before
        vault.open()
        vault.unseal(vault.shares[1:1 + THRESHOLD])
        return {**facts, "original": Provisioner(vault).provision(3)}

    def restore(self, snapshot):
        """Starts the same configuration with empty storage in a namespace of its own."""
        vault, name, place = self.vault, "openbao-replacement.service", Path("/root/replacement")
        root, shares = vault.root, vault.shares
        for directory in (place, place / "raft", place / "raft/raft", place / "audit"):
            command("install", "-d", "-o", "openbao", "-g", "openbao", "-m", "0700", directory)
        vault.where, facts = "restore", {}
        try:
            command("systemd-run", "--unit=" + name, "--collect", "-p", "User=openbao", "-p", "UMask=0077", "-p", "LimitCORE=0",
                    "-p", "NetworkNamespacePath=/run/netns/restore", "-p", f"BindPaths={place}/raft:{RAFT} {place}/audit:{AUDIT}",
                    "/usr/local/bin/bao", "server", "-config=/etc/openbao/server.hcl")
            guest.until(lambda: vault.health() is not None, "the replacement does not answer")
            facts["health"] = [vault.health()]
            vault.active = lambda: True  # `until` would look at the stopped original.
            vault.root, replacement = vault.initialize()
            vault.unseal(replacement[:THRESHOLD])
            facts["plain"], _ = vault.cli("operator", "raft", "snapshot", "restore", snapshot, where="restore")
            facts["forced"], _ = vault.cli("operator", "raft", "snapshot", "restore", "-force", snapshot, where="restore")
            vault.until(lambda: json.loads(vault.call("GET", "sys/seal-status")[1])["sealed"])
            facts["temporary"] = [vault.offer(share)[0] for share in replacement[:THRESHOLD]]
            vault.unseal(shares[-THRESHOLD:])
            facts["token"] = vault.call("GET", "sys/mounts", token=vault.root)[0]
            vault.root = root
            facts["state"], facts["late"] = vault.fingerprint(), vault.read(3)[0]
            facts["neighbours"] = network()["restore"]
        finally:
            command("systemctl", "stop", name)
            vault.where, vault.root, vault.shares = "authorized", root, shares
            vars(vault).pop("active", None)
            shutil.rmtree(place)
        return facts

    def guest_reboot(self):
        """The second boot. Its namespaces are new, so the units start after them."""
        table = [line.split() for line in Path("/proc/self/mounts").read_text().splitlines()]
        facts = {"mounted": {place: [kind, options.split(",")] for _, place, kind, options, *_ in table if place in map(str, (RAFT, AUDIT, SNAPSHOTS))},
                 "active": self.vault.active()}
        build()
        self.vault.open()
        facts["health"] = [self.vault.health()]
        self.vault.unseal(self.vault.shares[1:1 + THRESHOLD])
        facts["health"].append(self.vault.health())
        facts.update(vault=self.vault.fingerprint(), look=self.look(), read=Provisioner(self.vault).provision(3), rules=self.ruleset(),
                     blocked=probe("unauthorized", SERVER[0], 8200), allowed=probe("authorized", SERVER[0], 8200))
        job = start(SNAPSHOT_UNIT)
        revoked = self.vault.call("POST", "auth/token/revoke-self", {}, self.vault.root)[0]
        facts["root"] = [revoked, self.vault.call("GET", "sys/mounts", token=self.vault.root)[0]]
        with self.vault.named():  # Everything that is needed from now on works without the root token.
            facts["administrator"] = [self.vault.read(3)[0], Provisioner(self.vault).provision(3)]
            facts["quorum"] = [self.vault.new_root(), self.vault.new_shares()]
        return {**facts, "job": job}

    def leaks_and_cleanup(self):
        """Stops everything, searches every file system and both logs, and removes the rest. The
        namespaces go first, because their names are files that nobody can read."""
        command("systemctl", "stop", UNIT, "nftables.service")
        for space in SPACES:
            command("ip", "netns", "delete", space)
        audit = b"".join(path.read_bytes() for path in sorted(AUDIT.glob("audit.log*")))
        journal = self.journal("-o", "export")
        tokens = [token.encode() for token in TOKENS]
        shutil.rmtree(adapter.FILES)
        control = Path("/run/control")
        control.write_text(marker(NAMES[0], 1))  # Shows that the search finds a value.
        places = ("/", "/run", "/tmp", *map(str, (RAFT, AUDIT, SNAPSHOTS)))
        found = {"values": search(PATTERNS, places), "tokens": search(tokens, places)}
        control.unlink()
        facts = {"files": found, "count": len(tokens), "boots": len({line for line in journal.split(b"\n") if line.startswith(b"_BOOT_ID=")}),
                 "audit": [leaked(audit), any(token in audit for token in tokens), KV_PATH.encode() in audit],
                 "journal": [leaked(journal), any(token in journal for token in tokens), KV_PATH.encode() in journal]}
        for path in (RAFT, AUDIT, SNAPSHOTS):
            command("umount", path)
        accounts = command("ps", "-e", "-o", "user=").split()
        return {**facts, "left": {"processes": [name for name in accounts if name.startswith("openbao")], "namespaces": os.listdir("/run/netns"),
                                  "mounts": [line for line in Path("/proc/self/mounts").read_text().splitlines() if "openbao" in line],
                                  "interfaces": os.listdir("/sys/class/net"), "units": [name for name in (UNIT, "nftables.service") if self.running(name)]}}

    @staticmethod
    def running(unit):
        return show(unit, "ActiveState")["ActiveState"] not in ("inactive", "failed")


FIRST = ("installation", "refused_starts", "startup", "trust", "provisioning", "effective_firewall", "network_denials",
         "sealed_restart", "audit", "snapshot_and_restore")
SECOND = ("guest_reboot", "leaks_and_cleanup")


def play(mode, plan, scenarios, report):
    vault = scenarios.vault
    first = vault.root is None
    for name in FIRST if first else SECOND:
        began = time.monotonic()
        facts = getattr(scenarios, name)()
        report("scenario", name=name, observed=facts, seconds=round(time.monotonic() - began, 2))
        if name == plan["last"]:
            report("finished")
            break
        if name == "startup" and mode == "failing":
            raise Failed("on request")
        if name == "startup" and mode == "interrupted":
            report("ready")
            version = 0
            while True:  # Writes until the host ends the machine.
                version += 1
                vault.write(version, values=version % 3 + 1)
    else:
        if first:
            report("rebooting", durable=vault.fingerprint())
            vault.save(number=report.number, password=vault.password)
            command("systemctl", "--no-block", "reboot")
            return
        report("finished")
    command("systemctl", "--no-block", "poweroff")


def main():
    run = disposable.require()
    signal.signal(signal.SIGPIPE, signal.SIG_IGN)
    mode = json.loads(Path("/", disposable.PLAN).read_text())["mode"]
    plan = json.loads((INPUT / "plan.json").read_text())
    os.umask(0o022)
    adapter.say = lambda **line: TOKENS.update(line.get("withhold", ()))  # In this process, never on a stream.
    vault = Administrator()
    saved = vault.load() if (ADMINISTRATOR / "state.json").exists() else {"number": 0, "password": None}
    number, vault.password = saved["number"], saved["password"]
    report = guest.Report(run, number)
    try:
        report("started", **guest.system())
        play(mode, plan, Scenarios(vault, plan), report)
    except BaseException as error:  # Names the place. The text could hold a value.
        places = [f"{Path(frame.filename).name}:{frame.lineno}" for frame in traceback.extract_tb(error.__traceback__)]
        report("failed", what=str(error) if isinstance(error, Failed) else type(error).__name__, where=places[-6:], uptime=uptime())
        command("systemctl", "--no-block", "poweroff")


if __name__ == "__main__":
    main()
