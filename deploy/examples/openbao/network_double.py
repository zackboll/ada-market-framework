# SPDX-License-Identifier: Apache-2.0
"""Reports as a good guest of the network check would send them. Everything here is invented:
no machine, firewall or OpenBao is involved. test_network.py changes one fact at a time, and
network_evidence.py has to notice it.
"""

import copy
import hashlib
import json
import os

from evidence import values
import integration_network as network
from network_evidence import (AUDITS, CLIENTS, DENIALS, DROPIN, FIRST, IDENTITY, KEEPERS, LIFETIME, LISTENING, LOOPBACK, MOUNTS, NETWORK,
                              ORDER, REFUSED, SECOND, SERVER, UNIT, Evidence, prepare)
from network_guest import DENIED

RUN = "0" * 32
BOOTS = ("31b40175-b3c1-49da-a4c1-012345678901", "104522b6-3388-4438-8feb-012345678902")
VALUES, FILES, _ = network.configuration()


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


RELEASE = digest("release")
DIGESTS = {**{"network/files/" + name: digest(text) for name, text in FILES.items()},
           **{"network/packages/" + os.path.basename(package["path"]): package["sha256"] for package in network.PACKAGES}}


def kernel(text=FILES["nftables.conf"]):
    """The rules as `nft` lists them: without comments and the initial flush."""
    lines = [line for line in text.splitlines() if line.strip() and not line.lstrip().startswith("#") and line != "flush ruleset"]
    return "\n".join(lines)


def tried(client, target, port, outcome="connected", **counters):
    return {"client": client, "source": CLIENTS[client][":" in target], "target": target, "port": port, "outcome": outcome, "counters": counters}


def look():
    return {"process": 700, "executable": RELEASE, "dropins": dict(DROPIN), "namespace": True, "storage": {path: "ext4" for path in MOUNTS[1:]},
            "unit": {**UNIT, "Requires": "nftables.service sysinit.target", "RequiresMountsFor": " ".join(MOUNTS[1:])},
            "kernel": {"Uid": "990", "CapEff": "0" * 16, "NoNewPrivs": "1", "Seccomp": "2"}, "listening": copy.deepcopy(LISTENING),
            "raft": [{"node_id": VALUES["NODE_ID"], "address": "127.0.0.1:8201", "leader": True, "voter": True, "protocol_version": "3"}],
            "audit": copy.deepcopy(AUDITS)}


def job(started=True, *said):
    return {"started": started, "said": list(said)}


def vault(*versions):
    return {"state": digest("state" + str(versions)), "values": {str(version): values(version) for version in versions}}


def saved(*numbers):
    return [{f"openbao-2026010{number}T000000Z.snap": [digest(str(number)), "0600", "openbao-snapshot", "openbao-snapshot"] for number in numbers},
            ["deployment-id", "lost+found"]]


def observations():
    same = [{"MainPID": "700"}, {"MainPID": "700"}]
    issued = [digest(name) for name in ("first", "impostor", "renewed")]
    good = tried("authorized", SERVER, 8200)
    return {
        "installation": {
            "packages": {name.rpartition("/")[2]: each for name, each in DIGESTS.items() if "/packages/" in name}, "access": [],
            "network": {space: links if not space else {link: list(found or ["fe80::1"]) for link, found in links.items()}
                        for space, links in NETWORK.items()},
            "files": {name: DIGESTS["network/files/" + name] for name, place in prepare.INVENTORY.items() if place},
            "checks": {"systemd": 0, "nft": 0, "bao": 0, "logrotate": 0}, "versions": {}},
        "refused_starts": {name: {**job(False, said), "health": None} for name, said in REFUSED.items()},
        "startup": {**job(), "health": [501, 503, 200], "again": 400, "look": look()},
        "trust": {"attempts": {
            "accepted": [200, "TLSv1.3", issued[0]], "another_ca": ["certificate", "unable to get local issuer certificate"],
            "another_name": ["certificate", "Hostname mismatch"], "bare_address": ["certificate", "IP address mismatch"],
            "tls12": ["protocol", "TLSV1_ALERT_PROTOCOL_VERSION"], "plain": "HTTP/1.0 400 Bad Request",
            "impostor": ["certificate", "Hostname mismatch"], "renewed": [200, "TLSv1.3", issued[2]]}, "issued": issued,
            "lifetime": [job(False, LIFETIME), job(False, IDENTITY), job()], "process": copy.deepcopy(same), "health": 200},
        "provisioning": {"written": [[200, 1], [200, 2]], "blind": 403, "read": [values(1), values(2)], "spent": "authentication_refused",
                         "denied": [[method, path, 403] for method, path in DENIED], "allowed": 200, "sources": [CLIENTS["authorized"][0]]},
        "effective_firewall": {"rules": [kernel(), kernel()], "process": copy.deepcopy(same), "elsewhere": ""},
        "network_denials": {"without": [tried(*each[:3]) for each in DENIALS],
                            "under": [[good, tried(*each[:3], "no answer", **{each[3]: 2}), good] for each in DENIALS],
                            "quiet": [{}, {}], "admin": tried("authorized", SERVER, 22), "rules": kernel(), "health": 200,
                            "other_port": tried("authorized", SERVER, 8199, "no answer", denied_other=2)},
        "sealed_restart": {"stopped": "no connection", "health": [503, 503, 200], "sealed": ["vault_unavailable", 503],
                           "emptied": job(False, "openbao-preflight: REFUSED, this vault was initialized, but its storage is empty"),
                           "offers": [[200, True, 1], [200, True, 1], [200, True, 2], [200, False, 0]], "kept": [vault(1, 2), vault(1, 2)],
                           "read": values(2), "process": [{"MainPID": "700"}, {"MainPID": "800"}], "rules": kernel()},
        "audit": {"api": 400, "both": [200, True, True], "hashed": [True, True],
                  "rotated": [200, True, True, False, True, ["0600", "openbao", "openbao"]],
                  "full": [[200, True, True], [200, False, True]], "freed": [200, True, True], "process": copy.deepcopy(same), "health": 200},
        "snapshot_and_restore": {
            "limits": [403, 403], "leaks": [False, False], "jobs": [job(), job(), job(), job(False)],
            "files": [saved(1), saved(1, 2), saved(2, 3), saved(2, 3)], "before": vault(1, 2), "original": values(3),
            "resources": {"memory_peak": 1, "snapshot": 1, "storage": 1},
            "restored": {"health": [501], "plain": 2, "forced": 0, "temporary": [200, 200, 400], "token": 403, "state": vault(1, 2), "late": 404,
                         "neighbours": {"lo": [LOOPBACK[0], SERVER, LOOPBACK[1]]}}},
        "guest_reboot": {"mounted": {path: ["ext4", ["rw", "nosuid", "nodev", "noexec", "relatime"]] for path in MOUNTS}, "active": False,
                         "health": [503, 200], "vault": vault(1, 2, 3), "look": look(), "read": values(3), "rules": kernel(),
                         "blocked": tried("unauthorized", SERVER, 8200, "no answer", denied_api=2), "allowed": good, "job": job(), "root": [204, 403],
                         "administrator": [403, values(3)], "quorum": [[200, 204, 403], [5, [200, 200, 400], 200]]},
        "leaks_and_cleanup": {"files": {"values": ["/run/control"], "tokens": list(KEEPERS)}, "count": 60, "boots": 2, "audit": [False, False, True],
                              "journal": [False, False, True],
                              "left": {"processes": [], "namespaces": [], "mounts": [], "interfaces": ["lo"], "units": []}}}


def reports(last=None, failing=False):
    """All reports of a good run, in order. They share no object, so each can be changed."""
    seen = observations()
    system = {"virtualization": "kvm", "init": "systemd", "interfaces": ["lo"], "debian": "13.8", "root": ["/dev/vda1", "ext4", "rw"], "uptime": 9.0}
    facts = {"started": system, "rebooting": {"durable": vault(1, 2, 3)}, "finished": {},
             "failed": {"what": "on request", "where": ["network_guest.py:9"]}}
    order = ORDER if not (last or failing) else (*ORDER[:ORDER.index(last or "startup") + 1], "failed" if failing else "finished")
    found = []
    for number, name in enumerate(order):
        scenario = name in FIRST + SECOND
        found.append({"run": RUN, "boot": BOOTS[number > ORDER.index("rebooting")], "number": number, "kind": "scenario" if scenario else name,
                      "facts": {"name": name, "observed": seen[name], "seconds": 1.0} if scenario else facts[name]})
    return copy.deepcopy(found)


def judge(found, console=b"", **options):
    """Judges every scenario of these reports. Raises Invalid like a real run."""
    lines = [line if isinstance(line, bytes) else json.dumps(line).encode() for line in found]
    evidence = Evidence(lines, RUN, DIGESTS, RELEASE, console, FILES, VALUES, **options)
    for name in evidence.observed:
        evidence.check(name)
    return evidence
