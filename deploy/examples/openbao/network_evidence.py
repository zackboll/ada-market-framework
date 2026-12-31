# SPDX-License-Identifier: Apache-2.0
"""What the reports of the network check have to show. Runs on the host.

The guest observes and this module judges, as evidence.py does for the systemd check. Every
expectation comes from the files that the host rendered and packed, or is written here. A
report that is missing, repeated, out of order, of another run, incomplete or contradictory
raises Invalid. No check is an `assert`.
"""

import json
from pathlib import Path
import re
import sys

from evidence import TOKEN, Invalid, need, unique, values
from synthetic import leaked

sys.path.insert(0, str(Path(__file__).resolve().parent / "truenas-vm"))
import prepare  # noqa: E402

FIRST = ("installation", "refused_starts", "startup", "trust", "provisioning", "effective_firewall", "network_denials",
         "sealed_restart", "audit", "snapshot_and_restore")
SECOND = ("guest_reboot", "leaks_and_cleanup")
ORDER = ("started", *FIRST, "rebooting", "started", *SECOND, "finished")
KINDS = ("started", "scenario", "rebooting", "finished", "failed")
SERVER, SERVER6 = "198.51.100.10", "2001:db8::10"
CLIENTS = {"authorized": ("198.51.100.20", "2001:db8::20"), "unauthorized": ("198.51.100.30", "2001:db8::30")}
LOOPBACK = ["127.0.0.1", "::1"]
NETWORK = {"": ["lo"], "restore": {"lo": [LOOPBACK[0], SERVER, LOOPBACK[1]]},
           "switch": {"lo": LOOPBACK, "bridge": None, **{name: None for name in ("server", *CLIENTS)}},
           **{name: {"lo": LOOPBACK, "eth0": sorted(both)} for name, both in (("server", (SERVER, SERVER6)), *CLIENTS.items())}}
# Client, target, port, and the counter of the rule that has to drop the connection.
DENIALS = (("unauthorized", SERVER, 8200, "denied_api"), ("unauthorized", SERVER, 8201, "denied_cluster"),
           ("authorized", SERVER, 8201, "denied_cluster"), ("unauthorized", SERVER, 22, "denied_other"),
           ("authorized", SERVER6, 8200, "denied_ipv6"), ("unauthorized", SERVER6, 8200, "denied_ipv6"),
           ("authorized", SERVER6, 8201, "denied_ipv6"), ("unauthorized", SERVER6, 8201, "denied_ipv6"))
LISTENING = [["tcp", "127.0.0.1", 8201], ["tcp", SERVER, 8200]]
AUDITS = {"file/": ["file", {"file_path": "/var/log/openbao/audit.log"}],
          "journal/": ["syslog", {"facility": "AUTH", "tag": "openbao-audit"}]}
DENIED = {("POST", ""), ("DELETE", ""), ("LIST", ""), ("GET", "-other"), ("GET", "metadata"), ("POST", "destroy"), ("GET", "sys/mounts"),
          ("GET", "sys/audit"), ("GET", "sys/storage/raft/snapshot"), ("PUT", "sys/seal"), ("POST", "auth/token/create")}
REFUSED = {"not_mounted": "openbao.service: Starting requested but asserts failed",
           "foreign_disk": "openbao-preflight: REFUSED, /var/lib/openbao is not a disk of this deployment",
           "placeholder": "openbao-preflight: REFUSED, the configuration has an unresolved placeholder",
           "readable_key": "openbao-preflight: REFUSED, the TLS key has unsafe permissions"}
IDENTITY = "openbao-check-certificate: certificate identity: not issued for vault.openbao.test"
LIFETIME = "openbao-check-certificate: certificate lifetime: expires within 30 days, or has expired"
UNIT = {"User": "openbao", "Group": "openbao", "NoNewPrivileges": "yes", "ProtectSystem": "strict", "ProtectHome": "yes", "PrivateTmp": "yes",
        "PrivateDevices": "yes", "CapabilityBoundingSet": "", "AmbientCapabilities": "",
        "ReadWritePaths": "/var/lib/openbao /var/log/openbao", "LimitCORE": "0", "MemorySwapMax": "0", "UMask": "0077", "Type": "notify"}
DROPIN = {"/etc/systemd/system/openbao.service.d/namespace.conf": "[Service]\nNetworkNamespacePath=/run/netns/server\n"}
MOUNTS = ["/srv/openbao-snapshots", "/var/lib/openbao", "/var/log/openbao"]
# The only files that may hold a token, share or key: the administrator's, and the server's key.
KEEPERS = ["/etc/openbao/tls/server.key", *("/root/administrator/" + name for name in (
    "ca/ca.key", "ca/impostor.key", "ca/renewed.key", "ca/server.key", "other-ca/ca.key", "state.json"))]


def process(found):
    """The server that ran before still runs."""
    return found[0] == found[1] and int(found[0]["MainPID"]) > 1


class Evidence:
    """The reports of one run. `files` are the rendered ones, `expected` the worksheet's values,
    `digests` those of all packed files. `fault` is None, or "failing", or a run with a
    deliberate fault, which ends after the scenario `last`."""

    def __init__(self, lines, run, digests, release, console, files, expected, *, last=None, failing=False):
        self.digests, self.release, self.files, self.expected = digests, release, files, expected
        self.last, self.failing = last, failing
        try:
            self.read(lines, run, console)
        except (KeyError, IndexError, TypeError, AttributeError, ValueError) as error:
            raise Invalid(f"malformed report: {type(error).__name__}") from None

    def order(self):
        if self.failing:
            return (*ORDER[:ORDER.index("startup") + 1], "failed")
        return (*ORDER[:ORDER.index(self.last) + 1], "finished") if self.last else ORDER

    def read(self, lines, run, console):
        need(not any(map(leaked, (*lines, console))), "a value left the guest (withheld)")
        need(not any(map(TOKEN.search, (*lines, console))), "a token or key left the guest (withheld)")
        reports = []
        for line in lines:
            try:
                reports.append(json.loads(line, object_pairs_hook=unique))
            except ValueError:
                raise Invalid("a report cannot be read") from None
        for number, report in enumerate(reports):
            need(isinstance(report, dict) and report.get("run") == run, "a report is of another run")
            need(report["kind"] in KINDS and isinstance(report["facts"], dict), "invalid report")
            if report["kind"] == "failed" and not self.failing:
                raise Invalid(f"the guest failed: {report['facts'].get('what')} at {report['facts'].get('where')}")
            need(type(report["number"]) is int and report["number"] == number, "the reports are not numbered in order")
            need(isinstance(report["boot"], str) and re.fullmatch(
                r"[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}", report["boot"]), "invalid kernel boot identity")
        found = tuple(report["facts"]["name"] if report["kind"] == "scenario" else report["kind"] for report in reports)
        need(found == self.order(), "the reports are not exactly the expected ones, in order: " + ", ".join(map(str, found)))
        whole = not (self.failing or self.last)
        middle = ORDER.index("rebooting") + 1 if whole else len(reports)
        boots = [{report["boot"] for report in part} for part in (reports[:middle], reports[middle:]) if part]
        need(all(len(boot) == 1 for boot in boots) and len(set.union(*boots)) == len(boots) == 1 + whole, "unexpected reboot sequence")
        self.boots = [boot.pop() for boot in boots]
        self.systems = [report["facts"] for report in reports if report["kind"] == "started"]
        scenarios = [report["facts"] for report in reports if report["kind"] == "scenario"]
        self.observed = {facts["name"]: facts["observed"] for facts in scenarios}
        self.seconds = {facts["name"]: facts["seconds"] for facts in scenarios}
        self.durable = reports[middle - 1]["facts"]["durable"] if whole else None
        for system in self.systems:
            need((system["virtualization"], system["init"], system["interfaces"]) == ("kvm", "systemd", ["lo"]), "not the disposable guest")
            need(system["debian"].startswith("13.") and system["root"][:2] == ["/dev/vda1", "ext4"], "not the recorded system")
        if whole:
            need(0 <= self.systems[1]["uptime"] < 60, "the second boot is not a new one")
        if self.failing:
            failure = reports[-1]["facts"]
            need(failure["what"] == "on request" and failure["where"] and all(
                re.fullmatch(r"network_guest\.py:[1-9][0-9]*", place) for place in failure["where"]), "unexpected guest failure")

    def check(self, name):
        """Judges one scenario. A missing or oddly shaped observation is invalid, too."""
        try:
            getattr(self, name)(self.observed[name])
        except (KeyError, IndexError, TypeError, AttributeError, ValueError) as error:
            raise Invalid(f"{name} is incomplete: {type(error).__name__}") from None

    def rules(self, text):
        """The rules in the kernel are those of the rendered file, and they mean the design."""
        try:
            found = prepare.Firewall(text)
            need(found.same(prepare.Firewall(self.files["nftables.conf"])), "firewall: the kernel has other rules than the file")
            wrong = list(prepare.firewall(text, self.expected))
        except prepare.Refused as error:
            raise Invalid(str(error)) from None
        need(not wrong, "; ".join(wrong[:3]))

    def look(self, found):
        """The effective service: who runs what, where it listens and what it records."""
        need(found["executable"] == self.release, "the server is not the recorded executable")
        need(found["dropins"] == DROPIN and found["namespace"] is True, "the server is in another namespace, or has another drop-in")
        need({name: found["unit"][name] for name in UNIT} == UNIT, "the sandbox is not that of the unit")
        need("nftables.service" in found["unit"]["Requires"].split() and sorted(found["unit"]["RequiresMountsFor"].split()) == MOUNTS[1:],
             "the unit does not need the firewall and the mounts")
        kernel = found["kernel"]
        need(int(kernel["Uid"]) > 0 and int(kernel["CapEff"], 16) == 0 and (kernel["NoNewPrivs"], kernel["Seccomp"]) == ("1", "2"),
             "the server has privileges")
        need(sorted(found["listening"]) == LISTENING, f"listener: the server listens on {sorted(found['listening'])}")
        need(found["storage"] == {path: "ext4" for path in MOUNTS[1:]}, "the storage is not on the data disks")
        peers = found["raft"]
        need([(peer["node_id"], peer["address"], peer["leader"], peer["voter"]) for peer in peers] ==
             [(self.expected["NODE_ID"], "127.0.0.1:8201", True, True)], "not a single Raft node on loopback")
        need({name: [kind, {key: options.get(key) for key in AUDITS.get(name, [0, {}])[1]}] for name, (kind, options) in found["audit"].items()} == AUDITS,
             f"audit: the effective destinations are {sorted(found['audit'])}")

    def connection(self, found, client, target, port, outcome, counter=None):
        """One tried connection: who, from which address, to where, how it ended, what counted it."""
        source = CLIENTS[client][":" in target]
        need((found["client"], found["source"], found["target"], found["port"]) == (client, source, target, port),
             "network: a connection has another source or destination")
        what = f"network: {client} to {target} port {port}: {found['outcome']}"
        need(found["outcome"] == outcome, what + f" instead of {outcome}")
        counted = found["counters"]
        need(list(counted) == ([counter] if counter else []) and all(type(each) is int and each > 0 for each in counted.values()),
             what + f", counted by {sorted(counted)} instead of {counter}")

    # One method for each mandatory scenario.

    def installation(self, found):
        recorded = {name.rpartition("/")[2]: each for name, each in self.digests.items() if name.startswith("network/packages/")}
        need(recorded and found["packages"] == recorded, "other packages were installed")
        files = {name: each for name, each in found["files"].items()}
        need(files == {name: self.digests["network/files/" + name] for name, place in prepare.INVENTORY.items() if place},
             "an installed file is not the rendered one")
        need(found["access"] == [], "permissions: " + "; ".join(map(str, found["access"][:3])))
        need(found["checks"] == dict.fromkeys(("systemd", "nft", "bao", "logrotate"), 0), f"a tool refused a file: {found['checks']}")
        need(sorted(found["network"]) == sorted(NETWORK) and found["network"][""] == NETWORK[""], "there are other namespaces")
        for space, links in NETWORK.items():
            if space:
                shown = found["network"][space]
                need(sorted(shown) == sorted(links), f"{space} has other interfaces")
                need(all(sorted(shown[link]) == sorted(wanted) for link, wanted in links.items() if wanted), f"{space} has other addresses")

    def refused_starts(self, found):
        need(sorted(found) == sorted(REFUSED), "the refused starts are not exactly the expected ones")
        for name, said in REFUSED.items():
            each = found[name]
            need(each["started"] is False and each["health"] is None, f"{name}: the server started")
            need(any(line.startswith(said) for line in each["said"]), f"{name}: refused for another reason: {each['said']}")

    def startup(self, found):
        need(found["started"] is True, "the server did not start: " + "; ".join(map(str, found["said"][:2])))
        need(found["health"] == [501, 503, 200] and found["again"] == 400, "not one initialization and one unsealing")
        self.look(found["look"])

    def trust(self, found):
        tried, (first, impostor, renewed) = found["attempts"], found["issued"]
        need(len({first, impostor, renewed}) == 3, "the certificates are not different")
        need(tried["accepted"] == [200, "TLSv1.3", first] and tried["renewed"] == [200, "TLSv1.3", renewed], "tls: a good certificate was not accepted")
        for name, kind, reason in (("another_ca", "certificate", "unable to get local issuer certificate"),
                                   ("another_name", "certificate", "Hostname mismatch"), ("bare_address", "certificate", "IP address mismatch"),
                                   ("impostor", "certificate", "Hostname mismatch"), ("tls12", "protocol", "PROTOCOL_VERSION")):
            need(tried[name][0] == kind and reason in tried[name][1], f"tls: {name} was not refused for its reason: {tried[name]}")
        need(re.fullmatch(r"HTTP/1\.[01] 400 .*", tried["plain"]), "tls: plain HTTP was not refused")
        need(len(tried) == 8, "tls: another attempt was made")
        due, wrong, good = found["lifetime"]
        need(due["started"] is False and LIFETIME in due["said"], "the certificate's end was not noticed")
        need(wrong["started"] is False and IDENTITY in wrong["said"] and good["started"] is True, "the certificate's identity was not checked")
        need(process(found["process"]) and found["health"] == 200, "the renewal needed a restart")

    def provisioning(self, found):
        need(found["written"] == [[200, 1], [200, 2]] and found["blind"] == 403, "the writer cannot write, or can read")
        need(found["read"] == [values(1), values(2)] and found["allowed"] == 200, "the provisioning identity did not read the exact versions")
        need(found["spent"] == "authentication_refused", "a wrapped SecretID worked twice")
        path = "kv-synthetic/data/marketdata/alpaca/synthetic-paper"
        short = [(method, "metadata" if "/metadata/" in each else "destroy" if "/destroy/" in each else each.removeprefix(path), status)
                 for method, each, status in found["denied"]]
        need(len(short) == len(DENIED) and {each[:2] for each in short} == DENIED, "not every operation was tried")
        need(all(status == 403 for *_, status in short), "an operation outside the policy was not refused")
        need(found["sources"] == [CLIENTS["authorized"][0]], "the server saw another client")

    def effective_firewall(self, found):
        for text in found["rules"]:
            self.rules(text)
        need(found["elsewhere"] == "" and process(found["process"]), "the reload changed other rules, or restarted the server")

    def network_denials(self, found):
        need(len(found["without"]) == len(found["under"]) == len(DENIALS), "network: not every connection was tried")
        for without, (before, under, after), (client, target, port, counter) in zip(found["without"], found["under"], DENIALS):
            self.connection(without, client, target, port, "connected")
            self.connection(before, "authorized", SERVER, 8200, "connected")
            self.connection(under, client, target, port, "no answer", counter)
            self.connection(after, "authorized", SERVER, 8200, "connected")
        self.connection(found["admin"], "authorized", SERVER, 22, "connected")
        self.connection(found["other_port"], "authorized", SERVER, 8199, "no answer", "denied_other")
        need(found["quiet"] == [{}, {}], "network: the counters grew without a connection")
        need(found["health"] == 200, "the server does not answer")
        self.rules(found["rules"])

    def sealed_restart(self, found):
        need(found["stopped"] == "no connection" and found["sealed"] == ["vault_unavailable", 503], "a stopped or sealed server served a record")
        need(found["emptied"]["started"] is False and any("its storage is empty" in each for each in found["emptied"]["said"]),
             "an emptied storage was not refused")
        need(found["offers"] == [[200, True, 1], [200, True, 1], [200, True, 2], [200, False, 0]] and found["health"] == [503, 503, 200],
             "not exactly three different shares unsealed the server")
        self.kept(found["kept"][1], found["kept"][0], 1, 2)
        need(found["read"] == values(2) and found["process"][0] != found["process"][1], "the server did not restart with its records")
        self.rules(found["rules"])

    @staticmethod
    def kept(found, before, *versions):
        need(re.fullmatch("[a-f0-9]{64}", found["state"]) and found == before, "the configuration or a record changed")
        need(found["values"] == {str(version): values(3 if version == 3 else version) for version in versions}, "a version is missing or has other values")

    def audit(self, found):
        need(found["api"] == 400, "audit: the API added a destination")
        need(found["both"] == [200, True, True] and found["hashed"] == [True, True], "audit: a request is not in both destinations, or not hashed")
        need(found["rotated"] == [200, True, True, False, True, ["0600", "openbao", "openbao"]], "audit: the rotation lost or misplaced a request")
        *before, last = found["full"]
        need(all(each == [200, True, True] for each in before) and last == [200, False, True], "audit: a full disk stopped the server or was not noticed")
        need(found["freed"] == [200, True, True] and process(found["process"]) and found["health"] == 200, "audit: the file did not continue")

    def snapshot_and_restore(self, found):
        need(found["limits"] == [403, 403] and found["leaks"] == [False, False], "the snapshot identity can read, or a snapshot leaks")
        jobs, saved = found["jobs"], [files for files, _ in found["files"]]
        need([job["started"] for job in jobs] == [True, True, True, False], "the snapshot jobs did not end as expected")
        need([len(files) for files in saved] == [1, 2, 2, 2] and saved[2] == saved[3], "the retention is not the two newest snapshots")
        need(max(saved[0]) not in saved[2] and max(saved[1]) in saved[2], "the oldest snapshot was not the one removed")
        need(all(each[1:] == ["0600", "openbao-snapshot", "openbao-snapshot"] for files in saved for each in files.values()), "a snapshot is not private")
        need(all(rest == ["deployment-id", "lost+found"] for _, rest in found["files"]), "a partial snapshot is left")
        need(sorted(found["resources"]) == ["memory_peak", "snapshot", "storage"] and
             all(type(each) is int and each > 0 for each in found["resources"].values()), "the resource use was not measured")
        restored = found["restored"]
        need(restored["health"] == [501] and restored["plain"] == 2 and restored["forced"] == 0, "the replacement was not new, or took foreign keys")
        need(restored["temporary"] == [200, 200, 400] and restored["token"] == 403, "the temporary shares or token still work")
        self.kept(restored["state"], found["before"], 1, 2)
        need(restored["late"] == 404 and restored["neighbours"] == {"lo": [LOOPBACK[0], SERVER, LOOPBACK[1]]}, "the restore was not isolated or not of the snapshot")
        need(found["original"] == values(3), "the original server lost a record")

    def guest_reboot(self, found):
        need(sorted(found["mounted"]) == MOUNTS and all(
            kind == "ext4" and {"nodev", "nosuid", "noexec"} <= set(options) for kind, options in found["mounted"].values()), "the disks were not mounted by themselves")
        need(found["active"] is False and found["health"] == [503, 200], "the server was not sealed after the reboot")
        self.kept(found["vault"], self.durable, 1, 2, 3)
        need(found["read"] == values(3), "the provisioning after the reboot failed")
        self.look(found["look"])
        self.rules(found["rules"])
        self.connection(found["blocked"], "unauthorized", SERVER, 8200, "no answer", "denied_api")
        self.connection(found["allowed"], "authorized", SERVER, 8200, "connected")
        need(found["job"]["started"] is True and found["root"] == [204, 403], "the snapshot job failed, or the root token still works")
        need(found["administrator"] == [403, values(3)], "the named administrator reads a record, or cannot replace the root token")
        need(found["quorum"] == [[200, 204, 403], [5, [200, 200, 400], 200]], "three holders could not make a root token or new shares")

    def leaks_and_cleanup(self, found):
        need(found["files"]["values"] == ["/run/control"], "a value is in a file, or the search does not work")
        need(found["files"]["tokens"] == KEEPERS, f"a token, share or key is in an unexpected file: {found['files']['tokens']}")
        need(found["count"] >= 30 and found["boots"] == 2, "the search did not know every token or boot")
        for name in ("audit", "journal"):
            need(found[name] == [False, False, True], f"a value or token is in the {name}, or it is not the right one")
        need(found["left"] == {"processes": [], "namespaces": [], "mounts": [], "interfaces": ["lo"], "units": []}, "something is left in the guest")
