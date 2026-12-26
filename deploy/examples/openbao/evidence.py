# SPDX-License-Identifier: Apache-2.0
"""What the reports of the disposable guest have to show. Runs on the host.

The guest observes and this module judges. Every expectation is derived here: the order of
the scenarios, the digests of the installed files and of the values, and the category of
each refusal. `Evidence` raises Invalid for a report that is missing, repeated, out of
order, of another run, incomplete or contradictory. No check is an `assert`.
"""

import hashlib
import json
import re

from provisioning import NAMES
from synthetic import leaked, marker

FIRST = ("initial_provisioning", "encrypted_collection", "credential_rotation", "vault_outage_and_sealed_restart",
         "rollback", "rejected_refreshes", "interrupted_provisioning")
SECOND = ("guest_reboot", "audit_isolation_and_cleanup")
ORDER = ("started", *FIRST, "rebooting", "started", *SECOND, "finished")
REJECTED = {
    "version_zero": "invalid_requested_version", "version_negative": "invalid_requested_version",
    "missing": "version_not_found", "deleted": "version_deleted", "destroyed": "version_destroyed",
    "spent_wrapper": "authentication_refused", "unknown_role": "authentication_refused", "another_ca": "untrusted_server",
    "incomplete": "missing_field", "unexpected": "unexpected_field", "invalid": "invalid_value",
    "encryption": "sealing_failed", "damaged": "unsealing_failed", "replaced": "verification_failed",
    "competing": ["store_busy"] * 3, "unavailable": "vault_unavailable", "silent": "vault_unavailable"}
# The staged files and the live and previous version when the process is killed there.
KILLED = {"recovery": (0, 1, 2), "before_staging": (0, 1, 2), "after_alpaca-key": (1, 1, 2), "after_alpaca-secret": (2, 1, 2),
          "validation": (3, 1, 2), "before_publication": (3, 1, 2), "after_publication": (3, 2, 2)}
CREDENTIALS = [[name, f"/etc/marketdata/credentials/{name}.cred"] for name in NAMES]
SANDBOX = {
    "User": "marketdata", "Group": "marketdata-clients", "NoNewPrivileges": "yes", "ProtectSystem": "strict",
    "ProtectHome": "yes", "PrivateTmp": "yes", "PrivateDevices": "yes", "ProtectKernelTunables": "yes",
    "ProtectKernelModules": "yes", "ProtectControlGroups": "yes", "RestrictSUIDSGID": "yes", "CapabilityBoundingSet": "",
    "AmbientCapabilities": "", "RestrictAddressFamilies": "AF_INET AF_INET6 AF_NETLINK AF_UNIX", "LimitCORE": "0",
    "LimitNOFILE": "128", "MemoryMax": "268435456", "TasksMax": "32", "UMask": "0077", "KillMode": "control-group",
    "Restart": "no", "UnsetEnvironment": "APCA_API_KEY_ID APCA_API_SECRET_KEY SSLKEYLOGFILE",
    "StateDirectory": "marketdata", "StateDirectoryMode": "0700", "RuntimeDirectory": "marketdata",
    "RuntimeDirectoryMode": "0750"}
ACCESS = {"/run/marketdata/request.sock": ["0660", "marketdata", "marketdata-clients"],
          "/run/marketdata": ["0750", "marketdata", "marketdata-clients"],
          "/var/lib/marketdata": ["0700", "marketdata", "marketdata-clients"]}
DROPIN = "/run/systemd/system/marketdata.service.d/synthetic.conf"
PRIVATE = (*(f"/etc/marketdata/{directory}/{name}.cred" for directory in ("credentials", "credentials.previous") for name in NAMES),
           "/root/administrator/state.json", "/root/administrator/ca/ca.key", "/var/lib/openbao/config/server.key",
           "/var/lib/openbao/storage/raft/raft.db", "/var/lib/openbao/audit/audit.log", "/var/lib/systemd/credential.secret",
           "/run/provisioner")
# The only files that may hold a token, share or key: the administrator's, and the server's own key.
KEEPERS = ["/root/administrator/ca/ca.key", "/root/administrator/ca/server.key", "/root/administrator/other-ca/ca.key",
           "/root/administrator/state.json", "/var/lib/openbao/config/server.key"]
TOKEN = re.compile(rb"PRIVATE KEY|\b(?:hv)?[sbr]\.[A-Za-z0-9_-]{24,}")


class Invalid(AssertionError):
    """The evidence does not show what it has to. Its text holds no value."""


def need(condition, what):
    if not condition:
        raise Invalid(what)


def values(version):
    """The digests of the pair that belongs to a version. Version 8 repeats the third pair."""
    return {name: hashlib.sha256(marker(name, 3 if version == 8 else version).encode()).hexdigest() for name in NAMES}


def unique(items):
    need(len(dict(items)) == len(items), "a member is repeated")
    return dict(items)


def generation(found, version):
    """One complete generation of this version, private to root."""
    need(isinstance(found, dict), f"there is no generation of version {version}")
    files = sorted([*(name + ".cred" for name in NAMES), "generation.json"])
    need(sorted(found["files"]) == files, "a generation is incomplete")
    need((found["version"], found["values"]) == (version, values(version)), f"a generation is not that of version {version}")
    modes = list(found["access"].values())
    need(modes == [["0700", "root", "root"]] + [["0600", "root", "root"]] * 3, "a generation is not private to root")


def generations(found, live, previous):
    generation(found["live"], live)
    if previous is None:
        need(found["previous"] is None, "there is an unexpected previous generation")
    else:
        generation(found["previous"], previous)
    need(found["staging"] is None, "a staged generation is left")


def ready(status):
    need(status["ok"] is True and status["disposition"] == "ready" and status["export_enabled"] is False and
         "category" not in status, "the collector is not ready")


class Evidence:
    """The reports of one run. `digests` are those of the files that the host packed."""

    def __init__(self, lines, run, digests, release, console, *, failing=False):
        self.digests, self.release = digests, release
        try:
            self.read(lines, run, console, failing)
        except (KeyError, IndexError, TypeError, AttributeError, ValueError) as error:
            raise Invalid(f"malformed report: {type(error).__name__}") from None

    def read(self, lines, run, console, failing):
        """The deliberate failure has its own exact prefix, never a partial success."""
        need(not any(map(leaked, (*lines, console))), "a value left the guest (withheld)")
        need(not any(map(TOKEN.search, (*lines, console))), "a token or key left the guest (withheld)")
        reports = []
        for line in lines:
            try:
                reports.append(json.loads(line, object_pairs_hook=unique))
            except ValueError:
                raise Invalid("a report cannot be read") from None
        for report in reports:
            need(isinstance(report, dict) and report.get("run") == run, "a report is of another run")
            if not failing:
                need(report["kind"] != "failed", "the guest failed")
            need(report["kind"] in ("started", "scenario", "rebooting", "finished", "failed"), "invalid report kind")
            need(isinstance(report["facts"], dict), "missing report facts")
            if report["kind"] == "scenario":
                need(report["facts"]["name"] in FIRST + SECOND, "unknown scenario")
        expected = ("started", "initial_provisioning", "failed") if failing else ORDER
        found = tuple(report["facts"]["name"] if report["kind"] == "scenario" else report["kind"] for report in reports)
        need(found == expected, "the reports are not exactly the expected ones, in order: " + ", ".join(found))
        for number, report in enumerate(reports):
            need(type(report["number"]) is int and report["number"] == number, "the reports are not numbered in order")
            need(isinstance(report["boot"], str) and re.fullmatch(
                r"[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}", report["boot"]),
                "invalid kernel boot identity")
        middle = ORDER.index("rebooting") + 1
        parts = (reports,) if failing else (reports[:middle], reports[middle:])
        boots = [{report["boot"] for report in part} for part in parts]
        need(all(len(boot) == 1 for boot in boots) and (failing or boots[0] != boots[1]), "unexpected reboot sequence")
        self.boots = [boot.pop() for boot in boots]
        self.systems = [report["facts"] for report in reports if report["kind"] == "started"]
        if not failing:
            self.durable = reports[middle - 1]["facts"]["durable"]
        scenarios = [report["facts"] for report in reports if report["kind"] == "scenario"]
        self.observed = {facts["name"]: facts["observed"] for facts in scenarios}
        self.seconds = {facts["name"]: facts["seconds"] for facts in scenarios}
        for system in self.systems:
            need((system["virtualization"], system["init"], system["interfaces"]) == ("kvm", "systemd", ["lo"]), "not the disposable guest")
            need(system["debian"].startswith("13.") and system["root"][:2] == ["/dev/vda1", "ext4"], "not the recorded system")
        if failing:
            self.check("initial_provisioning")
            failure = reports[-1]["facts"]
            need(failure["what"] == "on request" and isinstance(failure["where"], list) and failure["where"] and
                 all(re.fullmatch(r"guest\.py:[1-9][0-9]*", place) for place in failure["where"]), "unexpected guest failure")
        else:
            need(0 <= self.systems[1]["uptime"] < 60, "the second boot is not a new one")

    def check(self, name):
        """Judges one scenario. A missing or oddly shaped observation is invalid, too."""
        try:
            getattr(self, name)(self.observed[name])
        except (KeyError, IndexError, TypeError, AttributeError, ValueError) as error:
            raise Invalid(f"{name} is incomplete: {type(error).__name__}") from None

    def look(self, found, synthetic=True):
        """The unmodified unit with encrypted credentials only and its whole sandbox."""
        program = "market-data-service" + "-tls-test" * synthetic
        need(found["executable"] == self.digests["build/bin/" + program], "another executable runs")
        need(found["unit"] == self.digests["deploy/systemd/marketdata.service"], "the installed unit is not the production one")
        need(found["plain"] == [], "a credential is loaded in plain text")
        need(sorted(found["encrypted"]) == CREDENTIALS, "the encrypted credentials are not the two of the unit")
        need(found["sandbox"] == SANDBOX, "the sandbox is not that of the unit")
        need(found["access"] == ACCESS, "the socket or state has other permissions")
        variables = found["variables"]
        need(isinstance(variables, list) and "CREDENTIALS_DIRECTORY" in variables and not any(
            re.search("VAULT|BAO|APCA|TOKEN|SECRET|ROLE_?ID|APPROLE|WRAPP", name, re.I) for name in variables),
            "the collector knows of a vault or value, or lacks its credentials directory")
        need(list(found["dropins"]) == [DROPIN] * synthetic, "there is an unexpected drop-in")
        for text in found["dropins"].values():
            need(re.fullmatch(r"\[Service\]\nExecStart=\nExecStart=/usr/local/libexec/market-data-service-tls-test\n"
                              r"Environment=TEST_TLS_PORT=\d+ TEST_TLS_CA=/srv/loopback-provider/ca.pem\n", text),
                 "the drop-in changes more than the destination")

    @staticmethod
    def collected(found, version, before=None):
        """One completed collection with both headers of this version. Older archives stay,
        and the ledger adds one attempt after pruning expired reservations."""
        reply, kept = found["reply"], found["kept"]
        need(type(found["exit"]) is int and found["exit"] == 0 and reply["ok"] is True and
             reply["disposition"] == "completed" and "category" not in reply, "the collection did not complete")
        need((reply["observations"], reply["http_attempts"]) == (1, 1), "the collection is not the synthetic one")
        need(found["received"] == [values(version)], f"the provider did not receive exactly the pair of version {version}")
        run = f"run-{reply['run_id']}/"
        new = {name for name in kept["archives"] if name.startswith(run)}
        need(new == {run + name for name in ("bars.csv", "manifest.json", "raw/page-000001.json")}, "the archive is incomplete")
        need(kept["ledger"]["attempts"] >= 1, "there is no ledger of attempts")
        if before is not None:
            need(new.isdisjoint(before["archives"]), "a run reused an archive")
            older = {name: digest for name, digest in kept["archives"].items() if name not in new}
            other = sorted(name for name, _ in older.items() ^ before["archives"].items())
            need(not other, "an older archive was lost or changed: " + ", ".join(other[:6]))
            # Rate.Reserve prunes at 60_001 ms. We cannot see the exact instant of
            # reservation. Require a single possible cut within the client's interval:
            # nothing fresh may disappear and nothing already expired may remain.
            start, end = found["interval_ms"]
            ticks = kept["ledger"]["ticks"]
            old = before["ledger"].get("ticks", [])
            cut = len(old) + 1 - len(ticks)
            need((kept["ledger"]["boot"], kept["ledger"]["attempts"]) == (before["ledger"]["boot"], len(ticks)),
                 "the ledger does not continue")
            need(all(type(t) is int and t >= 0 for t in (start, end, *ticks)) and (not old or old[-1] <= start),
                 "invalid ledger interval")
            need(ticks and 0 <= cut and ticks[:-1] == old[cut:] and start <= ticks[-1] <= end,
                 "the ledger lost or changed an attempt")
            earliest = max(start, old[cut - 1] + 60_001) if cut else start
            need(earliest <= ticks[-1] and (cut == len(old) or old[cut] + 60_001 > earliest),
                 "the ledger pruned outside its window")
        return kept

    @staticmethod
    def refused(found, category, live, previous):
        need(found["result"] == category, f"the result is {found['result']} instead of {category}")
        need(found["before"] == found["after"], "a refused operation changed a generation")
        generations(found["after"], live, previous)
        need(found["seconds"] < 30, "a refusal took too long")
        ready(found["status"])

    # One method for each mandatory scenario.

    def initial_provisioning(self, found):
        need(found["host_key"] == [None, ["0400", "root", "root"]], "the host key is not a new one")
        need(found["health"] == [501, 200], "the vault was not new")
        need(found["vault"] == self.release, "the vault is not the recorded executable")
        need(found["before"] == {"live": None, "previous": None, "staging": None}, "there was a generation before")
        need(found["result"] == "done", "the first provisioning failed")
        generations(found["after"], 1, None)
        ready(found["status"])
        self.look(found["look"], synthetic=False)
        need(found["accepted"] == 0 and found["kept"]["archives"] == {}, "the production executable made a request")
        need(found["kept"]["ledger"] == {"boot": None, "ticks": [], "attempts": 0, "sha256": None},
             "there was already a ledger")
        need(found["stopped"] is True, "the collector did not stop")

    def encrypted_collection(self, found):
        self.look(found["look"])
        generations(found["generations"], 1, None)
        self.collected(found["collected"], 1, {"archives": {}, "ledger": {"boot": self.boots[0], "attempts": 0}})

    def credential_rotation(self, found):
        self.refused(found["publication"], "service_running", 1, None)
        need(found["stopped"] is True and found["result"] == "done", "the rotation failed")
        generations(found["generations"], 2, 1)
        need(found["generations"]["previous"]["files"] == found["publication"]["after"]["live"]["files"], "version 1 was not kept")
        self.look(found["look"])
        need(found["kept"][0] == found["kept"][1], "the rotation changed the collector's state")
        need(found["kept"][0] == self.observed["encrypted_collection"]["collected"]["kept"], "state changed before rotation")
        self.collected(found["collected"], 2, found["kept"][0])
        self.refused(found["rollback"], "service_running", 2, 1)

    def vault_outage_and_sealed_restart(self, found):
        need(found["stopped"]["health"] is None and found["stopped"]["health_after"] is None, "the vault was not stopped")
        need(found["sealed"]["health"] == found["sealed"]["health_after"] == 503, "the vault was not sealed")
        kept = self.observed["credential_rotation"]["collected"]["kept"]
        for name in ("stopped", "sealed"):
            part = found[name]
            self.refused(part["refresh"], "vault_unavailable", 2, 1)
            kept = self.collected(part["running"], 2, kept)
            need(part["ended"] is True, "the collector did not stop")
            self.look(part["look"])
            kept = self.collected(part["restarted"], 2, kept)
            self.look(part["after_collection"])
        need(found["health"] == 200, "the vault was not unsealed again")

    def rollback(self, found):
        need(found["stopped"] is True and found["result"] == "done", "the rollback failed")
        before, after = found["generations"]
        generations(before, 2, 1)
        generations(after, 1, 2)
        need((after["live"]["files"], after["previous"]["files"]) == (before["previous"]["files"], before["live"]["files"]),
             "the rollback did not exchange the generations")
        self.look(found["look"])
        need(found["kept"][0] == found["kept"][1], "the rollback changed the collector's state")
        need(found["kept"][0] == self.observed["vault_outage_and_sealed_restart"]["sealed"]["restarted"]["kept"],
             "state changed before rollback")
        self.collected(found["collected"], 1, found["kept"][0])

    def rejected_refreshes(self, found):
        need(sorted(found["rejected"]) == sorted(REJECTED), "the refused cases are not exactly the expected ones")
        for name, category in REJECTED.items():
            self.refused(found["rejected"][name], category, 1, 2)
        self.collected(found["collected"], 1, self.observed["rollback"]["collected"]["kept"])

    def interrupted_provisioning(self, found):
        self.look(found["look"])
        need([part["stage"] for part in found["stages"]] == list(KILLED), "the interrupted stages are not exactly the expected ones")
        generations(found["before"], 1, 2)
        for part in found["stages"]:
            staged, live, previous = KILLED[part["stage"]]
            killed, recovered = part["killed"], part["recovered"]
            need(part["exit"] == -9 and part["recovery"] == "done", "a stage was not interrupted and recovered")
            generation(killed["live"], live)
            generation(killed["previous"], previous)
            need(len((killed["staging"] or {"files": ()})["files"]) == staged, "the interruption was at another point")
            if live == 1:
                need(recovered == found["before"], "the recovery did not return to the generations before")
            else:  # The replaced generation becomes the one for a rollback.
                generations(recovered, 2, 1)
                need(recovered["live"] == killed["live"], "the recovery changed the live generation")
                need(recovered["previous"]["files"] == found["before"]["live"]["files"], "the replaced generation was not kept")
        self.collected(found["collected"], 2, self.observed["rejected_refreshes"]["collected"]["kept"])

    def guest_reboot(self, found):
        need(found["health"] == [503, 503, 200], "the vault was not sealed until it was unsealed")
        need(isinstance(found["host_key"], str) and re.fullmatch("[a-f0-9]{64}", found["host_key"]), "invalid host key digest")
        for name in ("kept", "generations", "host_key", "vault"):
            need(found[name] == self.durable[name], f"the reboot changed: {name}")
        need(self.durable["kept"] == self.observed["interrupted_provisioning"]["collected"]["kept"], "the state changed before the reboot")
        for version in (1, 2):
            need(found["vault"]["values"][str(version)] == values(version), "the vault lost a version")
        generations(found["generations"], 2, 1)
        ready(found["status"])
        self.look(found["production"], synthetic=False)
        self.look(found["look"])
        early = found["early"]  # The ledger of the first boot still counts.
        reply = early["reply"]
        need(0 <= found["early_uptime"] < 60 and type(early["exit"]) is int and early["exit"] == 1 and
             reply["ok"] is False and reply["disposition"] == "failed" and reply["category"] == "rate_limited",
             "the old ledger did not count")
        need(found["kept"]["ledger"]["boot"] == self.boots[0] and found["collected"]["interval_ms"][0] >= 60_001,
             "invalid reboot ledger transition")
        self.look(found["after_collection"])
        self.look(found["final_look"])
        start, end = early["interval_ms"]
        need(0 <= start <= end < 60_001, "limited attempt outside first minute")
        need(early["received"] == [] and early["kept"] == found["kept"], "a limited attempt had an effect")
        before = {"archives": found["kept"]["archives"], "ledger": {"boot": self.boots[1], "attempts": 0}}
        kept = self.collected(found["collected"], 2, before)
        need(found["stopped"] is True and found["result"] == "done", "the provisioning after the reboot failed")
        generations(found["provisioned"], 8, 2)
        self.collected(found["final"], 8, kept)

    def audit_isolation_and_cleanup(self, found):
        need(found["kept"] == self.observed["guest_reboot"]["final"]["kept"], "state changed at cleanup")
        self.look(found["look"])
        wanted = {(user, path) for user in ("marketdata", "mddev", "mdoutside") for path in PRIVATE}
        wanted |= {(user, "/var/lib/marketdata/attempts.v1") for user in ("mddev", "mdoutside")}
        need({(user, path) for user, path, _ in found["denied"]} == wanted, "not every private file was tried")
        need(all(denied is True for _, _, denied in found["denied"]), "a private file can be read")
        need(found["outside"] == [3, ""], "an outsider reached the collector")
        need(found["delivered"] == [0, 1], "the delivered copy is missing, or a client can read it")
        need(found["stopped"] is True and found["health"] is None and found["left"] == [], "something is left in the guest")
        need(found["tokens"] >= 50 and found["boots"] == 2, "the search did not know every token or boot")
        for name in ("journal", "audit"):
            need(found[name] == [False, False, True, True], f"a value or token is in the {name}, or it is not the right one")
        need(found["files"]["values"] == ["/run/control"], "a value is in a file, or the search does not work")
        need(found["files"]["tokens"] == KEEPERS, "a token, share or key is in an unexpected file")
