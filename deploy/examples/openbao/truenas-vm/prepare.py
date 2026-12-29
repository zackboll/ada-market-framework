# SPDX-License-Identifier: Apache-2.0
"""Fills in the templates in files/ and refuses a result that is not safe to install.

    prepare.py render SITE DIRECTORY    write a new, private directory of configuration files
    prepare.py check SITE DIRECTORY     check such files again, for example after an edit
    prepare.py installed                check owners and modes on the VM itself; only reads

It installs nothing and opens no connection. SITE is a filled copy of site.conf.example. The
checks look at what a file means: `Firewall` decides about packets as the rules would, and
`hcl` reads the server's settings. A setting or rule that they do not know is refused, because
nobody has reviewed it. `bao operator validate-config` is no substitute: 2.7.4 accepts an
unresolved placeholder, an unknown TLS version and a server without audit devices.
"""

import grp
import ipaddress
import os
from pathlib import Path
import pwd
import re
import stat
import sys

FILES = Path(__file__).resolve().parent / "files"
PLACEHOLDER = re.compile(r"\{\{([A-Z0-9_]+)\}\}")
LISTS = ("API_CLIENTS", "ADMIN_CLIENTS", "DNS_SERVERS", "NTP_SERVERS")
NUMBERS = {"SNAPSHOT_KEEP": (2, 1000), "AUDIT_ROTATIONS": (7, 3650), "CERTIFICATE_DAYS": (7, 90)}
KEYS = ("SERVER_NAME", "SERVER_IPV4", "NODE_ID", "DEPLOYMENT_ID", *LISTS, "SNAPSHOT_CALENDAR", *NUMBERS)
# Template: where it belongs, its owner, group and mode. fstab.openbao is appended by hand.
INVENTORY = {
    "server.hcl": ("/etc/openbao/server.hcl", "root", "openbao", 0o640),
    "openbao.service": ("/etc/systemd/system/openbao.service", "root", "root", 0o644),
    "openbao.sysusers": ("/etc/sysusers.d/openbao.conf", "root", "root", 0o644),
    "fstab.openbao": None,
    "nftables.conf": ("/etc/nftables.conf", "root", "root", 0o644),
    "logrotate.openbao": ("/etc/logrotate.d/openbao", "root", "root", 0o644),
    "openbao-preflight": ("/usr/local/libexec/openbao-preflight", "root", "root", 0o755),
    "openbao-check-certificate": ("/usr/local/libexec/openbao-check-certificate", "root", "root", 0o755),
    "openbao-certificate.service": ("/etc/systemd/system/openbao-certificate.service", "root", "root", 0o644),
    "openbao-certificate.timer": ("/etc/systemd/system/openbao-certificate.timer", "root", "root", 0o644),
    "openbao-snapshot": ("/usr/local/libexec/openbao-snapshot", "root", "root", 0o755),
    "openbao-snapshot.service": ("/etc/systemd/system/openbao-snapshot.service", "root", "root", 0o644),
    "openbao-snapshot.timer": ("/etc/systemd/system/openbao-snapshot.timer", "root", "root", 0o644),
}
DIRECTORIES = {
    "/etc/openbao": ("root", "openbao", 0o750), "/etc/openbao/tls": ("root", "openbao", 0o750),
    "/etc/openbao/credentials": ("root", "root", 0o700), "/etc/openbao-client": ("root", "root", 0o755),
    "/var/lib/openbao": ("openbao", "openbao", 0o700), "/var/lib/openbao/raft": ("openbao", "openbao", 0o700),
    "/var/log/openbao": ("openbao", "openbao", 0o700),
    "/srv/openbao-snapshots": ("openbao-snapshot", "openbao-snapshot", 0o700),
}
OTHERS = {
    "/usr/local/bin/bao": ("root", "root", 0o755), "/etc/openbao/tls/server.key": ("root", "openbao", 0o440),
    "/etc/openbao/tls/server.crt": ("root", "openbao", 0o444), "/etc/openbao/tls/ca.crt": ("root", "openbao", 0o444),
    "/etc/openbao-client/ca.crt": ("root", "root", 0o444),
}
# Without these the service would start in a state that the design excludes.
SERVICE = {
    "Unit": {"Requires": "nftables.service", "RequiresMountsFor": "/var/lib/openbao /var/log/openbao",
             "AssertPathIsMountPoint": ["/var/lib/openbao", "/var/log/openbao"]},
    "Service": {"User": "openbao", "Group": "openbao", "ExecStartPre": "/usr/local/libexec/openbao-preflight",
                "ExecStart": "/usr/local/bin/bao server -config=/etc/openbao/server.hcl", "UMask": "0077",
                "NoNewPrivileges": "yes", "CapabilityBoundingSet": "", "AmbientCapabilities": "", "ProtectSystem": "strict",
                "ReadWritePaths": "/var/lib/openbao /var/log/openbao", "ProtectHome": "yes", "PrivateTmp": "yes",
                "PrivateDevices": "yes", "LimitCORE": "0", "MemorySwapMax": "0", "LogRateLimitIntervalSec": "0"}}
SNAPSHOT = {
    "Unit": {"RequiresMountsFor": "/srv/openbao-snapshots", "AssertPathIsMountPoint": "/srv/openbao-snapshots"},
    "Service": {"User": "openbao-snapshot", "LoadCredentialEncrypted": ".vault-token:/etc/openbao/credentials/snapshot-token.cred",
                "InaccessiblePaths": "/var/lib/openbao /var/log/openbao", "NoNewPrivileges": "yes", "ProtectSystem": "strict"}}
MOUNTS = {"openbao-raft": "/var/lib/openbao", "openbao-audit": "/var/log/openbao", "openbao-snap": "/srv/openbao-snapshots"}
OPTIONS = {"rw", "nodev", "nosuid", "noexec", "nofail", "x-systemd.device-timeout=30s"}


class Refused(ValueError):
    """The input cannot be read or used. Its text names a key or rule, never a whole file."""


def address(text):
    """One usable private IPv4 address, or Refused."""
    try:
        found = ipaddress.IPv4Address(text)
    except ValueError:
        raise Refused(f"{text!r} is not a single IPv4 address") from None
    if not found.is_private or found.is_loopback or found.is_unspecified or found.is_link_local or found.is_multicast:
        raise Refused(f"{text} is not a private address of one host")
    return str(found)


def site(text):
    """Reads and validates the worksheet. Raises Refused with every problem."""
    found, problems = {}, []
    for number, line in enumerate(text.splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        key, equals, value = (part.strip() for part in line.partition("="))
        if not equals or key not in KEYS:
            problems.append(f"line {number} is not a known setting")
        elif key in found:
            problems.append(f"{key} is given twice")
        else:
            found[key] = value

    def wrong(key, reason):
        problems.append(f"{key}: {reason}")
    for key in KEYS:
        value = found.get(key, "")
        if not value or re.search(r"[<>{}]", value):
            wrong(key, "not filled in")
        elif key == "SERVER_NAME" and (len(value) > 253 or not re.fullmatch(
                r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?", value)):
            wrong(key, "not a full DNS name in lower case")
        elif key in ("NODE_ID", "DEPLOYMENT_ID") and not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]{2,62}", value):
            wrong(key, "use 3 to 63 letters, digits and hyphens")
        elif key == "SNAPSHOT_CALENDAR" and not re.fullmatch(r"[A-Za-z0-9*:,./ -]{4,64}", value):
            wrong(key, "not a calendar expression")
        elif key in NUMBERS and not (re.fullmatch("[0-9]{1,4}", value) and NUMBERS[key][0] <= int(value) <= NUMBERS[key][1]):
            wrong(key, "not a number from {} to {}".format(*NUMBERS[key]))
        elif key == "SERVER_IPV4" or key in LISTS:
            try:
                parts = [address(part.strip()) for part in value.split(",")] if key in LISTS else [address(value)]
                if len(set(parts)) != len(parts):
                    wrong(key, "an address is repeated")
                found[key] = ", ".join(parts)
            except Refused as error:
                wrong(key, str(error))
    if not problems and found["SERVER_IPV4"] in found["API_CLIENTS"].split(", ") + found["ADMIN_CLIENTS"].split(", "):
        wrong("SERVER_IPV4", "the server is not its own client; it uses loopback")
    if problems:
        raise Refused("\n".join(problems))
    return found


def render(values, source=FILES):
    """Returns the text of every file. A placeholder without a value is refused."""
    files = {}
    for name in INVENTORY:
        def fill(match):
            if match[1] not in values:
                raise Refused(f"{name}: no value for {match[1]}")
            return values[match[1]]
        files[name] = PLACEHOLDER.sub(fill, (source / name).read_text(encoding="utf-8"))
    return files


def hcl(text):
    """Reads the part of HCL that server.hcl uses: settings, and blocks as lists of
    (labels, settings)."""
    tokens = re.findall(r'#[^\n]*|"(?:[^"\\\n]|\\.)*"|[A-Za-z_][\w-]*|\d+|[={}]|\S', text)
    tokens = [token for token in tokens if not token.startswith("#")]

    def body(position, nested):
        found = {}
        while position < len(tokens) and tokens[position] != "}":
            name = tokens[position].strip('"')
            position += 1
            labels = []
            while position < len(tokens) and tokens[position].startswith('"'):
                labels.append(tokens[position].strip('"'))
                position += 1
            mark = tokens[position] if position < len(tokens) else ""
            if mark == "=" and not labels and position + 1 < len(tokens) and re.fullmatch(r'".*"|\w+', tokens[position + 1]):
                if name in found:
                    raise Refused(f"server.hcl: {name} is given twice")
                found[name] = tokens[position + 1].strip('"')
                position += 2
            elif mark == "{":
                inner, position = body(position + 1, True)
                if not isinstance(found.setdefault(name, []), list):
                    raise Refused(f"server.hcl: {name} is given twice")
                found[name].append((labels, inner))
            else:
                raise Refused(f"server.hcl: cannot read the setting {name}")
        if nested != (position < len(tokens)):
            raise Refused("server.hcl: a brace is missing")
        return found, position + 1
    return body(0, False)[0]


def server(text, values):
    """Yields what is wrong with the server's configuration."""
    found = hcl(text)

    def only(name):
        blocks = found.get(name)
        return blocks[0] if isinstance(blocks, list) and len(blocks) == 1 else ([], {})
    labels, listener = only("listener")
    if labels != ["tcp"]:
        yield "listener: exactly one tcp listener is needed"
    if listener.get("address") != values["SERVER_IPV4"] + ":8200":
        yield "listener: the address is not port 8200 of the server's own address"
    if listener.get("cluster_address") != "127.0.0.1:8201" or found.get("cluster_addr") != "https://127.0.0.1:8201":
        yield "listener: the cluster port is not on loopback only"
    if listener.get("tls_disable", "false") not in ("false", "0") or listener.get("tls_min_version") != "tls13":
        yield "tls: TLS 1.3 is not required"
    if (listener.get("tls_cert_file"), listener.get("tls_key_file")) != ("/etc/openbao/tls/server.crt", "/etc/openbao/tls/server.key"):
        yield "tls: the certificate or key is missing"
    if found.get("api_addr") != f"https://{values['SERVER_NAME']}:8200":
        yield "tls: api_addr is not the name in the certificate"
    if only("storage") != (["raft"], {"path": "/var/lib/openbao/raft", "node_id": values["NODE_ID"], "performance_multiplier": "1"}):
        yield "storage: not the integrated storage on the data disk"
    if found.get("unsafe_allow_api_audit_creation", "false") != "false":
        yield "audit: the API may create audit devices"
    audits = found.get("audit") if isinstance(found.get("audit"), list) else []
    if sorted(labels[0] for labels, _ in audits if labels) != ["file", "syslog"]:
        yield "audit: the two destinations, file and syslog, are not both declared"
    for labels, settings in audits:
        blocks = settings.get("options")
        options = blocks[0][1] if isinstance(blocks, list) and len(blocks) == 1 else {}
        wanted = {"file_path": "/var/log/openbao/audit.log"} if labels[:1] == ["file"] else {"facility": "AUTH", "tag": "openbao-audit"}
        if options != wanted or set(settings) != {"options"}:
            yield "audit: a destination has other options than the reviewed ones"
    known = {"ui", "api_addr", "cluster_addr", "storage", "listener", "audit", "unsafe_allow_api_audit_creation"}
    if found.get("ui") != "false" or set(found) - known:
        yield "server.hcl: a setting has not been reviewed: " + ", ".join(sorted(set(found) - known) or ["ui"])
    extra = set(listener) - {"address", "cluster_address", "tls_cert_file", "tls_key_file", "tls_min_version", "tls_disable"}
    if extra:
        yield "listener: a setting has not been reviewed: " + ", ".join(sorted(extra))


class Firewall:
    """The rules of nftables.conf, or of `nft --stateless list ruleset`, as decisions about
    packets."""

    def __init__(self, text):
        text = re.sub(r"(?m)^\s*#.*$", "", text)
        text, flushed = re.subn(r"\bflush ruleset\b", "", text)
        if re.findall(r"\btable (\w+ \w+)", text) != ["inet openbao"] or flushed > 1:
            raise Refused("firewall: exactly the one table `inet openbao` is expected")
        self.sets, self.chains = {}, {}
        for name, kind, elements in re.findall(r"\bset (\w+) \{\s*type (\w+)\s+elements = \{([^}]*)\}\s*\}", text):
            if kind != "ipv4_addr":
                raise Refused(f"firewall: the set {name} has another type")
            self.sets[name] = frozenset(address(part.strip()) for part in elements.split(","))
        for name, hook, policy, body in re.findall(
                r"\bchain (\w+) \{\s*type filter hook (\w+) priority (?:filter|0); policy (\w+);([^}]*)\}", text):
            if name != hook:
                raise Refused(f"firewall: the chain {name} has another hook")
            self.chains[name] = policy, [self.rule(line.split()) for line in body.splitlines() if line.strip()]
        if len(self.sets) != len(re.findall(r"\bset \w+ \{", text)) or len(self.chains) != len(re.findall(r"\bchain ", text)):
            raise Refused("firewall: a set or chain has not been reviewed")
        if sorted(self.chains) != ["forward", "input", "output"]:
            raise Refused("firewall: input, forward and output are not all filtered")

    def rule(self, words):
        """Returns the tests, the counter and the verdict of one rule."""
        tests, counter, line = [], None, " ".join(words)
        while len(words) > 1:
            pair, value = tuple(words[:2]), words[2] if len(words) > 2 else ""
            if words[0] in ("iifname", "oifname"):
                tests.append((words[0], frozenset([words[1].strip('"')])))
                words = words[2:]
                continue
            if pair in (("ct", "state"), ("meta", "nfproto"), ("icmp", "type")):
                tests.append((pair[1], frozenset(value.split(","))))
            elif pair in (("ip", "saddr"), ("ip", "daddr")):
                if value.startswith("@") and value[1:] not in self.sets:
                    raise Refused(f"firewall: unknown set in: {line}")
                tests.append((pair[1], self.sets[value[1:]] if value.startswith("@") else frozenset([address(value)])))
            elif pair in (("tcp", "dport"), ("udp", "dport")) and value.isdigit():
                tests += [("protocol", frozenset([pair[0]])), ("dport", frozenset([int(value)]))]
            elif pair == ("counter", "name"):
                counter = value.strip('"')
            else:
                raise Refused(f"firewall: a rule has not been reviewed: {line}")
            words = words[3:]
        if words not in (["accept"], ["drop"]):
            raise Refused(f"firewall: a rule has not been reviewed: {line}")
        return tuple(tests), counter, words[0]

    def decide(self, chain, **packet):
        """Returns the verdict for a packet, by default of a new connection over the network,
        and the counter that shows it."""
        packet = {"iifname": "enp1s0", "oifname": "enp1s0", "state": "new", "nfproto": "ipv4", **packet}
        policy, rules = self.chains[chain]
        for tests, counter, verdict in rules:
            if all(packet.get(name) in wanted for name, wanted in tests):
                return verdict, counter
        return policy, None

    def same(self, other):
        return (self.sets, self.chains) == (other.sets, other.chains)


def firewall(text, values):
    """Yields each packet that the rules treat otherwise than the design."""
    rules = Firewall(text)
    lists = {key: values[key].split(", ") for key in LISTS}
    named = {values["SERVER_IPV4"], *(each for found in lists.values() for each in found)}
    base = int(ipaddress.IPv4Address(values["SERVER_IPV4"]))
    # Neighbours and others that the worksheet does not name.
    strangers = [each for each in (*(str(ipaddress.IPv4Address(base + step)) for step in (-9, -1, 1, 9, 256)), "203.0.113.77")
                 if each not in named]
    everyone = [*sorted(named), *strangers]

    def verdict(chain="input", **packet):
        return rules.decide(chain, **packet)[0]
    for source in everyone:
        for port, allowed, what in ((8200, lists["API_CLIENTS"], "the API"), (22, lists["ADMIN_CLIENTS"], "SSH")):
            wanted = "accept" if source in allowed else "drop"
            if verdict(saddr=source, protocol="tcp", dport=port) != wanted:
                yield f"firewall: {what} is {'closed to' if wanted == 'accept' else 'open to'} {source}"
        if verdict(saddr=source, protocol="tcp", dport=8201) != "drop":
            yield f"firewall: the cluster port is open to {source}"
        if any(verdict(saddr=source, protocol=kind, dport=port) != "drop" for kind in ("tcp", "udp") for port in (53, 80, 443, 8199, 9100)):
            yield f"firewall: another port is open to {source}"
    for chain in ("input", "output"):
        for port in (22, 53, 443, 8200, 8201):
            if verdict(chain, nfproto="ipv6", protocol="tcp", dport=port) != "drop":
                yield f"firewall: IPv6 is open ({chain}, port {port})"
    if verdict("forward", saddr=lists["API_CLIENTS"][0], protocol="tcp", dport=8200) != "drop":
        yield "firewall: packets are forwarded"
    for key, port in (("DNS_SERVERS", 53), ("NTP_SERVERS", 123)):
        for target in everyone:
            wanted = "accept" if target in lists[key] else "drop"
            if verdict("output", daddr=target, protocol="udp", dport=port) != wanted:
                yield f"firewall: outgoing port {port} to {target} is not as designed"
    if verdict("output", daddr=strangers[0], protocol="tcp", dport=8200) != "drop":
        yield "firewall: outgoing connections are not restricted"


def unit(text):
    """Reads a unit as {section: {name: value, or a list if repeated}}."""
    found, section = {}, None
    for line in text.splitlines():
        if not line.strip() or line.startswith(("#", ";")):
            continue
        if line.startswith("["):
            section = found.setdefault(line.strip("[] "), {})
            continue
        name, equals, value = line.partition("=")
        if section is None or not equals:
            raise Refused("a unit file cannot be read")
        if name in section:
            value = [*(section[name] if isinstance(section[name], list) else [section[name]]), value]
        section[name] = value
    return found


def units(files):
    for name, wanted in (("openbao.service", SERVICE), ("openbao-snapshot.service", SNAPSHOT)):
        found = unit(files[name])
        for section, settings in wanted.items():
            for key, value in settings.items():
                if found.get(section, {}).get(key) != value:
                    yield f"{name}: {key} is not {value!r}"


def mounts(text):
    found = {}
    for line in text.splitlines():
        if line.strip() and not line.startswith("#"):
            fields = line.split()
            if len(fields) != 6 or not fields[0].startswith("LABEL="):
                yield "mounts: a line is not a labelled file system"
                continue
            found[fields[0][6:]] = fields[1]
            if fields[2] != "ext4" or set(fields[3].split(",")) != OPTIONS:
                yield f"mounts: {fields[1]} has other options than the reviewed ones"
    if found != MOUNTS:
        yield "mounts: the three data disks are not all mounted"


def problems(files, values):
    """Names everything that is wrong with rendered files. Only an empty list is good."""
    found = [f"{name}: missing" for name in INVENTORY if name not in files]
    if found:
        return found
    found = [f"{name}: an unresolved placeholder" for name, text in files.items() if PLACEHOLDER.search(text)]
    for check, arguments in ((server, (files["server.hcl"], values)), (firewall, (files["nftables.conf"], values)),
                             (units, (files,)), (mounts, (files["fstab.openbao"],))):
        try:
            found += check(*arguments)
        except Refused as error:
            found.append(str(error))
    # The scripts, timers and the rotation have no choices beyond the worksheet.
    expected = render(values)
    found += [f"{name}: differs from the reviewed template" for name in INVENTORY
              if name not in ("server.hcl", "nftables.conf", "fstab.openbao") and files[name] != expected[name]]
    return found


def owner(status):
    return pwd.getpwuid(status.st_uid).pw_name, grp.getgrgid(status.st_gid).gr_name


def installed(root=Path("/"), owner=owner):
    """Names each installed file or directory with another owner or mode than the reviewed one."""
    found = []
    wanted = {**DIRECTORIES, **OTHERS, **{place[0]: place[1:] for place in INVENTORY.values() if place}}
    for path, (user, group, mode) in wanted.items():
        try:
            status = (root / path.lstrip("/")).lstat()
        except OSError:
            found.append(f"{path}: missing")
            continue
        kind = stat.S_ISDIR if path in DIRECTORIES else stat.S_ISREG
        if not kind(status.st_mode):
            found.append(f"{path}: not the expected kind of file")
        elif (*owner(status), stat.S_IMODE(status.st_mode)) != (user, group, mode):
            found.append(f"{path}: not {user}:{group} {mode:04o}")
    return found


def write(directory, files):
    """Creates the directory, never an existing one, with files that only their owner can read."""
    directory.mkdir(mode=0o700)
    for name, text in files.items():
        descriptor = os.open(directory / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with open(descriptor, "w", encoding="utf-8") as output:
            output.write(text)


def main(words):
    if words == ["installed"]:
        found = installed()
    elif len(words) == 3 and words[0] in ("render", "check"):
        directory = Path(words[2])
        try:
            values = site(Path(words[1]).read_text(encoding="utf-8"))
            files = render(values) if words[0] == "render" else {
                name: (directory / name).read_text(encoding="utf-8") for name in INVENTORY if (directory / name).is_file()}
            found = problems(files, values)
            if words[0] == "render" and not found:
                write(directory, files)
        except Refused as error:
            found = str(error).splitlines()
        except (OSError, UnicodeError) as error:
            found = [f"cannot read or write: {type(error).__name__}"]
    else:
        sys.exit("usage: prepare.py render SITE DIRECTORY | check SITE DIRECTORY | installed")
    for each in found:
        print("REFUSED " + each, file=sys.stderr)
    if found:
        return 1
    print("Consistent with the reviewed design. Nothing was installed or changed on a system.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
