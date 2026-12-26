# SPDX-License-Identifier: Apache-2.0
"""Reports as a good guest would send them, for faults that a real one does not show.

Everything here is invented. No machine is started, and it is no evidence about OpenBao or
systemd. test_guest.py changes one fact at a time, and evidence.py has to notice it.
"""

import copy
import hashlib
import json

from evidence import (ACCESS, CREDENTIALS, DROPIN, FIRST, KEEPERS, KILLED, ORDER, PRIVATE, REJECTED, SANDBOX, SECOND,
                      Evidence, values)
from provisioning import NAMES

RUN = "0" * 32
BOOTS = ("31b40175-b3c1-49da-a4c1-012345678901", "104522b6-3388-4438-8feb-012345678902")


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


RELEASE = digest("release")
DIGESTS = {"build/bin/market-data-service": digest("production"), "build/bin/market-data-service-tls-test": digest("synthetic"),
           "deploy/systemd/marketdata.service": digest("unit")}
READY = {"ok": True, "disposition": "ready", "export_enabled": False}
EMPTY = {"live": None, "previous": None, "staging": None}


def made(version, seal):
    """A generation. `seal` stands for its ciphertext, which differs each time."""
    files = [*(name + ".cred" for name in NAMES), "generation.json"]
    return {"files": {name: digest(f"{seal}-{name}") for name in files}, "version": version, "values": values(version),
            "access": {"credentials": ["0700", "root", "root"], **{name: ["0600", "root", "root"] for name in files}}}


def disk(live, previous=None, staging=None):
    return copy.deepcopy({"live": live, "previous": previous, "staging": staging})


def look(synthetic=True):
    text = ("[Service]\nExecStart=\nExecStart=/usr/local/libexec/market-data-service-tls-test\n"
            "Environment=TEST_TLS_PORT=1 TEST_TLS_CA=/srv/loopback-provider/ca.pem\n")
    return copy.deepcopy({
        "executable": digest("synthetic" if synthetic else "production"), "unit": digest("unit"), "plain": [], "encrypted": CREDENTIALS[::-1],
        "sandbox": SANDBOX, "access": ACCESS, "variables": ["CREDENTIALS_DIRECTORY", "PATH"],
        "dropins": {DROPIN: text} if synthetic else {}})


class State:
    """The collector's archives and ledger, which grow with each collection."""

    def __init__(self):
        self.kept, self.runs = {"archives": {}, "ledger": {"sha256": None, "boot": None, "attempts": 0, "ticks": []}}, 0

    def now(self):
        return copy.deepcopy(self.kept)

    def collect(self, version, boot=0):
        self.runs += 1
        ledger, name = self.kept["ledger"], f"run-{self.runs:06}/"
        previous = ledger["ticks"] if ledger["boot"] == BOOTS[boot] else []
        tick = 1000 * self.runs + boot * 63_000
        self.kept["ledger"] = {"sha256": digest(f"ledger-{self.runs}"), "boot": BOOTS[boot], "attempts": len(previous) + 1,
                               "ticks": [*previous, tick]}
        self.kept["archives"].update({name + file: digest(name + file) for file in ("bars.csv", "manifest.json", "raw/page-000001.json")})
        reply = {"ok": True, "disposition": "completed", "run_id": name[4:-1], "observations": 1, "http_attempts": 1}
        return {"exit": 0, "reply": reply, "received": [values(version)], "kept": self.now(), "interval_ms": [tick - 5, tick + 5]}


def refused(result, generations):
    return {"result": result, "seconds": 0.1, "before": copy.deepcopy(generations), "after": copy.deepcopy(generations),
            "status": dict(READY)}


def observations():
    """What each scenario observes, and what the reboot has to keep."""
    state, one, two, again = State(), made(1, "a"), made(2, "b"), made(2, "c")
    seen = {"initial_provisioning": {
        "host_key": [None, ["0400", "root", "root"]], "health": [501, 200], "vault": RELEASE, "before": dict(EMPTY),
        "result": "done", "after": disk(one), "status": dict(READY), "look": look(False), "accepted": 0, "kept": state.now(),
        "stopped": True}}
    seen["encrypted_collection"] = {"look": look(), "generations": disk(one), "collected": state.collect(1)}
    seen["credential_rotation"] = {"look": look(),
        "publication": refused("service_running", disk(one)), "stopped": True, "result": "done", "generations": disk(two, one),
        "kept": [state.now(), state.now()], "collected": state.collect(2), "rollback": refused("service_running", disk(two, one))}
    seen["vault_outage_and_sealed_restart"] = {**{name: {
        "health": health, "refresh": refused("vault_unavailable", disk(two, one)), "running": state.collect(2), "ended": True,
        "restarted": state.collect(2), "look": look(), "after_collection": look(), "health_after": health}
        for name, health in (("stopped", None), ("sealed", 503))}, "health": 200}
    seen["rollback"] = {"look": look(), "stopped": True, "result": "done", "generations": [disk(two, one), disk(one, two)],
                        "kept": [state.now(), state.now()], "collected": state.collect(1)}
    seen["rejected_refreshes"] = {"rejected": {name: refused(category, disk(one, two)) for name, category in REJECTED.items()},
                                  "collected": state.collect(1)}
    stages = []
    for stage, (staged, live, _) in KILLED.items():
        files = {"files": dict(list(one["files"].items())[:staged])} if staged else None
        killed, recovered = (disk(one, two, files), disk(one, two)) if live == 1 else (disk(again, two, files), disk(again, one))
        stages.append({"stage": stage, "exit": -9, "killed": killed, "recovery": "done", "recovered": recovered})
    seen["interrupted_provisioning"] = {"look": look(), "before": disk(one, two), "stages": stages, "collected": state.collect(2)}
    vault = {"state": digest("state"), "values": {str(version): values(version) for version in (1, 2)}}
    durable = {"vault": vault, "kept": state.now(), "generations": disk(again, one), "host_key": digest("host key")}
    limited = {"exit": 1, "reply": {"ok": False, "disposition": "failed", "category": "rate_limited"},
               "received": [], "kept": state.now(), "interval_ms": [9000, 9010]}
    seen["guest_reboot"] = {
        **copy.deepcopy(durable), "health": [503, 503, 200], "status": dict(READY), "production": look(False), "look": look(),
        "early_uptime": 9.0, "early": limited, "collected": state.collect(2, 1), "stopped": True, "result": "done",
        "after_collection": look(), "provisioned": disk(made(8, "d"), again), "final_look": look(), "final": state.collect(8, 1)}
    denied = [[user, path, True] for user in ("marketdata", "mddev", "mdoutside") for path in PRIVATE]
    denied += [[user, "/var/lib/marketdata/attempts.v1", True] for user in ("mddev", "mdoutside")]
    seen["audit_isolation_and_cleanup"] = {"kept": state.now(),
        "look": look(), "denied": denied, "outside": [3, ""], "delivered": [0, 1], "stopped": True, "health": None, "left": [],
        "tokens": 90, "boots": 2, "journal": [False, False, True, True], "audit": [False, False, True, True],
        "files": {"values": ["/run/control"], "tokens": list(KEEPERS)}}
    return seen, durable


def reports():
    """All reports of a good run, in order. They share no object, so each can be changed."""
    seen, durable = observations()
    system = {"virtualization": "kvm", "init": "systemd", "interfaces": ["lo"], "debian": "13.8",
              "root": ["/dev/vda1", "ext4", "rw"], "uptime": 9.0}
    found = []
    for number, name in enumerate(ORDER):
        scenario = name in FIRST + SECOND
        facts = {"name": name, "observed": seen[name], "seconds": 1.0} if scenario else \
            {"started": dict(system), "rebooting": {"durable": durable}}.get(name, {})
        found.append({"run": RUN, "boot": BOOTS[number > ORDER.index("rebooting")], "number": number,
                      "kind": "scenario" if scenario else name, "facts": facts})
    return copy.deepcopy(found)


def failed():
    """The deliberate failure follows a complete initial provisioning."""
    return reports()[:2] + [{"run": RUN, "boot": BOOTS[0], "number": 2, "kind": "failed",
                             "facts": {"what": "on request", "where": ["guest.py:640", "guest.py:620"]}}]


def judge(found, console=b"", run=RUN):
    """Judges every scenario of these reports. Raises Invalid like a real run."""
    lines = [line if isinstance(line, bytes) else json.dumps(line).encode() for line in found]
    evidence = Evidence(lines, run, DIGESTS, RELEASE, console)
    for name in FIRST + SECOND:
        evidence.check(name)
    return evidence
