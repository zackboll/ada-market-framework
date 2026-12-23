# SPDX-License-Identifier: Apache-2.0
"""Mock evidence: fixture responses, an in-memory sealer and a scratch directory."""

import json
import os
from pathlib import Path
import re
import signal
import tempfile
import traceback
import unittest

from provisioning import KV_PATH, MANIFEST, NAMES, ProvisioningError, Store, parse_response, provision
from synthetic import HERE, ROOT, VERSIONS, MemorySealer, leaked, main, marker, response

BEFORE_RENAME = ("recovery", "before_staging", "after_alpaca-key", "after_alpaca-secret", "validation",
                 "before_publication")


# OpenBao 2.7.4 serves the latest version for 0 and -1, and status 500 for 2**63.
INVALID_VERSIONS = (0, -1, 2**63, "1", True, None)


class Injected(Exception):
    pass


def fields(version=1, **changes):
    return {**{name: marker(name, version) for name in NAMES}, **changes}


def snapshot(directory):
    return {str(path.relative_to(directory)): path.read_bytes()
            for path in sorted(directory.rglob("*")) if path.is_file()}


class Case(unittest.TestCase):
    def rejects(self, category, call, *args):
        """Requires a fixed category and a clean message, repr and traceback."""
        with self.assertRaises(ProvisioningError) as caught:
            call(*args)
        error = caught.exception
        self.assertEqual(error.category, category)
        self.assertFalse(leaked(repr(error) + "".join(traceback.format_exception(error))))
        while error:
            self.assertFalse(leaked(repr(vars(error)) + repr(error.args)))
            error = error.__context__


class Responses(Case):
    def test_both_fields_keep_their_names(self):
        pair = parse_response(*response(2), 2)
        for name in NAMES:
            self.assertTrue(pair.value(name) == marker(name, 2))
        self.assertFalse(leaked(repr(pair)))

    def test_fields(self):
        key, secret = NAMES
        for category, data in (
            ("missing_field", {key: marker(key, 1)}),
            ("missing_field", {secret: marker(secret, 1)}),
            ("missing_field", {}),
            ("missing_field", {"alpaca_key": marker(key, 1), "alpaca_secret": marker(secret, 1)}),
            ("missing_field", {"Alpaca-Key": marker(key, 1), secret: marker(secret, 1)}),
            ("unexpected_field", fields(**{marker(key, 2): "x"})),
            ("malformed_response", None),
            ("malformed_response", [marker(key, 1), marker(secret, 1)]),
        ):
            self.rejects(category, parse_response, *response(1, fields=data), 1)

    def test_values(self):
        for name in NAMES:
            good = marker(name, 1)
            for value in ("", "x" * 256, good + "\n", "\n" + good, good + "\r\n", good + " ", good + "\0",
                          "\ufeff" + good, good + "\u00e9", good + "%41", good + "/", None, 7, True, [good]):
                self.rejects("invalid_value", parse_response, *response(1, fields=fields(**{name: value})), 1)
            for value in ("x", "x" * 255, "AZaz09-._~"):
                pair = parse_response(*response(1, fields=fields(**{name: value})), 1)
                self.assertTrue(pair.value(name) == value)

    def test_versions(self):
        self.rejects("version_mismatch", parse_response, *response(1), 2)
        self.rejects("version_mismatch", parse_response, *response(3), 2)
        for version in ("1", 1.0, True, None):
            self.rejects("version_mismatch", parse_response, *response(version, fields=fields()), 1)
        for version in INVALID_VERSIONS:
            self.rejects("invalid_requested_version", parse_response, *response(1), version)

    def test_deleted_and_destroyed(self):
        past = "2026-01-03T00:00:00Z"
        for status, category, changes in (
            (404, "version_deleted", {"deletion_time": past}),
            (404, "version_destroyed", {"destroyed": True}),
            (404, "version_destroyed", {"destroyed": True, "deletion_time": past}),
            # A readable version with a scheduled deletion is refused as well.
            (200, "version_deleted", {"deletion_time": "2999-01-01T00:00:00Z"}),
            (200, "version_destroyed", {"destroyed": True}),
        ):
            data = None if status == 404 else fields()
            self.rejects(category, parse_response, status, response(1, fields=data, **changes)[1], 1)
        self.rejects("version_not_found", parse_response, 404, b'{"errors":[]}', 1)

    def test_denial_outage_and_malformed_bodies(self):
        body = response(1)[1]
        self.rejects("permission_denied", parse_response, 403, b'{"errors":["permission denied"]}', 1)
        self.rejects("permission_denied", parse_response, 403, body, 1)
        for status in (429, 500, 502, 503, 504):
            self.rejects("vault_unavailable", parse_response, status, body, 1)
        for status in (204, 302, 400):
            self.rejects("unexpected_status", parse_response, status, body, 1)
        duplicate = body.replace(b'"alpaca-key":', b'"alpaca-key": "x", "alpaca-key":')
        self.assertNotEqual(duplicate, body)
        for bad in (b"", b"[]", b"{}", body[:-1], body + b"{", b"\xff" + body, duplicate, b'{"data":[]}',
                    b'{"data":{"data":{}}}', body + b" " * 65_536, b"[" * 60_000):
            self.rejects("malformed_response", parse_response, 200, bad, 1)


class StoreCase(Case):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="secrets-001-")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.sealer = MemorySealer()
        self.running = False
        self.fail_at = None
        self.failure = self.inject
        self.store = Store(self.root, self.sealer, lambda: not self.running, self.step)
        # Stands for the service's rate ledger and archives.
        state = self.root / "state/archives/run-Synth1"
        state.mkdir(parents=True)
        (state / "bars.csv").write_text("invented\n")
        (self.root / "state/rate").write_text("invented ledger\n")
        self.state = snapshot(self.root / "state")

    def tearDown(self):
        self.assertEqual(snapshot(self.root / "state"), self.state)
        for path in self.root.rglob("*"):
            self.assertFalse(leaked(str(path)) or (path.is_file() and leaked(path.read_bytes())))

    def inject(self):
        raise Injected

    def step(self, name):
        if name == self.fail_at:
            self.failure()

    def share_handles(self):
        """Lets this process unseal what a forked child seals."""
        for version in VERSIONS:
            for name in NAMES:
                self.sealer.seal(name, marker(name, version))

    def publish(self, version):
        provision(lambda path, wanted: response(wanted), version, self.store)

    def serves(self, version, directory=None):
        """Requires a complete generation holding exactly this version's pair."""
        directory = directory or self.store.live
        self.assertEqual(self.store.verify(directory, parse_response(*response(version), version))["version"],
                         version)


class Rotation(StoreCase):
    def test_initial_publication_and_rotation(self):
        self.assertFalse(self.store.live.exists())
        self.publish(1)
        self.serves(1)
        self.assertFalse(self.store.previous.exists())
        for version in (2, 3):
            self.publish(version)
            self.serves(version)
            self.serves(version - 1, self.store.previous)
        self.assertEqual({p.name for p in self.root.iterdir()},
                         {"credentials", "credentials.lock", "credentials.previous", "state"})

    def test_one_read_of_the_exact_path_and_version(self):
        calls = []

        def fetch(*args):
            calls.append(args)
            return response(2)
        provision(fetch, 2, self.store)
        self.assertEqual(calls, [(KV_PATH, 2)])

    def test_invalid_version_is_never_requested(self):
        def latest(path, version):
            calls.append(version)
            return response(2)
        calls = []
        self.publish(1)
        before = snapshot(self.store.live)
        for version in INVALID_VERSIONS:
            self.rejects("invalid_requested_version", provision, latest, version, self.store)
        self.assertEqual(calls, [])
        self.assertEqual(snapshot(self.store.live), before)

    def test_injected_failure_leaves_the_old_generation(self):
        for initial in (True, False):
            before = {} if initial else snapshot(self.store.live)
            for self.fail_at in BEFORE_RENAME:
                with self.subTest(initial=initial, step=self.fail_at):
                    self.assertRaises(Injected, self.publish, 2)
                    self.assertFalse(self.store.staging.exists())
                    self.assertEqual(self.store.live.exists(), not initial)
                    self.assertEqual(snapshot(self.store.live), before)
            self.fail_at = None
            if initial:
                self.publish(1)
        self.publish(2)
        self.serves(2)

    def test_killed_process_leaves_one_complete_generation(self):
        self.failure = lambda: os.kill(os.getpid(), signal.SIGKILL)
        self.share_handles()
        self.publish(1)
        for step, live in (*((step, 1) for step in BEFORE_RENAME), ("after_publication", 2)):
            with self.subTest(step=step):
                child = os.fork()
                if not child:
                    try:
                        self.fail_at = step
                        self.publish(2)
                    finally:
                        os._exit(1)
                self.assertEqual(os.waitstatus_to_exitcode(os.waitpid(child, 0)[1]), -signal.SIGKILL)
                self.serves(live)
                self.store.recover()
                self.serves(live)
                self.assertFalse(self.store.staging.exists())
        self.serves(1, self.store.previous)

    def test_separate_file_renames_can_mix_generations(self):
        """The rejected design: stopping between two renames mixes versions."""
        self.publish(1)
        self.publish(2)
        os.rename(self.store.previous / "alpaca-key.cred", self.store.live / "alpaca-key.cred")
        self.rejects("incomplete_generation", self.store.verify, self.store.live)
        self.rejects("incomplete_generation", self.publish, 3)

    def test_names_are_bound(self):
        self.publish(1)
        first, second = (self.store.live / (name + ".cred") for name in NAMES)
        swapped = first.read_bytes(), second.read_bytes()
        second.write_bytes(swapped[0])
        first.write_bytes(swapped[1])
        manifest = json.loads((self.store.live / MANIFEST).read_bytes())
        manifest["files"] = dict(zip(NAMES, reversed(list(manifest["files"].values()))))
        (self.store.live / MANIFEST).write_text(json.dumps(manifest))
        self.store.manifest(self.store.live)  # The digests agree; only the names are wrong.
        self.rejects("unsealing_failed", self.store.verify, self.store.live)

    def test_wrong_sealed_value_is_not_published(self):
        self.publish(1)
        before = snapshot(self.store.live)
        seal = self.sealer.seal
        self.sealer.seal = lambda name, value: seal(name, marker(name, 3))
        self.rejects("verification_failed", self.publish, 2)
        self.assertEqual(snapshot(self.store.live), before)

    def test_outage_and_rejection_keep_the_provisioned_copy(self):
        def unreachable(path, version):
            raise ConnectionRefusedError(marker("alpaca-key", 1))
        cases = (("vault_unavailable", unreachable),
                 ("vault_unavailable", lambda p, v: (503, b'{"errors":["Vault is sealed"]}')),
                 ("permission_denied", lambda p, v: (403, b'{"errors":["permission denied"]}')),
                 ("version_mismatch", lambda p, v: response(1)),
                 ("missing_field", lambda p, v: response(v, fields={})))
        for category, fetch in cases:
            self.rejects(category, provision, fetch, 2, self.store)
            self.assertFalse(self.store.live.exists())
        self.publish(1)
        before = snapshot(self.store.live)
        for category, fetch in cases:
            self.rejects(category, provision, fetch, 2, self.store)
            self.assertEqual(snapshot(self.store.live), before)
            self.serves(1)  # Verification needs no fetch.

    def test_running_service_blocks_publication_and_rollback(self):
        self.publish(1)
        self.publish(2)
        self.running = True
        self.rejects("service_running", self.publish, 3)
        self.rejects("service_running", self.store.rollback)
        self.serves(2)
        self.serves(1, self.store.previous)

    def test_rollback(self):
        self.publish(1)
        self.rejects("incomplete_generation", self.store.rollback)
        self.publish(2)
        self.store.rollback()
        self.serves(1)
        self.serves(2, self.store.previous)
        self.publish(3)
        self.serves(3)
        self.serves(1, self.store.previous)
        (self.store.previous / "alpaca-secret.cred").unlink()
        self.rejects("incomplete_generation", self.store.rollback)
        self.serves(3)


class Owner:
    """A forked process that starts an operation on its own store instance and
    pauses inside it. Pipes order the two processes; nothing waits for time."""

    def __init__(self, case, operation, stage):
        reached, self._reached = os.pipe()
        self._resume, resume = os.pipe()
        self._stage = stage
        self.pid = os.fork()
        if not self.pid:
            try:
                os.close(resume)  # So the parent's exit also ends the pause.
                operation(Store(case.root, case.sealer, self._stopped, self._pause))
                os._exit(0)
            finally:
                os._exit(1)
        os.close(self._reached)
        os.close(self._resume)
        self._resume = resume
        paused = os.read(reached, 1)
        os.close(reached)
        case.addCleanup(self.end)
        case.assertEqual(paused, b"x", "the owner did not reach " + stage)

    def _pause(self, name):
        if name == self._stage:
            os.write(self._reached, b"x")
            os.read(self._resume, 1)

    def _stopped(self):
        self._pause("stopped")
        return True

    def end(self, kill=False):
        """Resumes or kills the process, once, and returns its exit code."""
        if self.pid:
            if kill:
                os.kill(self.pid, signal.SIGKILL)
            os.close(self._resume)
            self.code = os.waitstatus_to_exitcode(os.waitpid(self.pid, 0)[1])
            self.pid = 0
        return self.code


def refresh(version):
    return lambda store: provision(lambda path, wanted: response(wanted), version, store)


class Serialization(StoreCase):
    """Two processes with separate instances of one store."""

    def setUp(self):
        super().setUp()
        self.share_handles()
        self.publish(1)

    def generations(self, live, previous):
        self.serves(live)
        self.serves(previous, self.store.previous)
        self.assertFalse(self.store.staging.exists())

    def excluded(self, owner=None):
        """Requires every operation of another instance to end as busy, before
        its first stage and without changing any file."""
        def stage(name):
            # Without exclusion, the reported failure: the owner continues while
            # this refresh has staged only its first field.
            if owner and name == "after_alpaca-key":
                owner.end()
            stages.append(name)
        stages = []
        before = snapshot(self.root)
        other = Store(self.root, self.sealer, step=stage)
        for operation in (refresh(3), Store.recover, Store.rollback):
            self.rejects("store_busy", operation, other)
            self.assertEqual(stages, [])
            self.assertEqual(snapshot(self.root), before)

    def test_second_refresh_cannot_discard_the_first(self):
        owner = Owner(self, refresh(2), "before_publication")
        self.excluded(owner)
        self.assertEqual(owner.end(), 0)
        self.generations(2, 1)
        self.publish(3)
        self.generations(3, 2)

    def test_every_operation_owns_the_store_to_its_end(self):
        self.publish(2)
        lock = self.store.lock.stat().st_ino
        for operation, stage, live, previous in (
            *((refresh(3), stage, 3, 2) for stage in (*BEFORE_RENAME, "stopped", "after_publication")),
            (Store.recover, "recovery", 2, 1),
            (Store.rollback, "recovery", 1, 2),
            (Store.rollback, "stopped", 1, 2),
        ):
            with self.subTest(live=live, stage=stage):
                self.publish(1)
                self.publish(2)
                owner = Owner(self, operation, stage)
                self.excluded()
                self.assertEqual(owner.end(), 0)
                self.generations(live, previous)
                self.assertEqual(self.store.lock.stat().st_ino, lock)

    def test_killed_owner_releases_the_store(self):
        for operation, stage, live, previous in (
            (refresh(2), "after_alpaca-key", 1, 3), (refresh(2), "before_publication", 1, 3),
            (refresh(2), "after_publication", 2, 1), (Store.rollback, "stopped", 1, 3),
        ):
            with self.subTest(stage=stage):
                self.publish(3)
                self.publish(1)
                owner = Owner(self, operation, stage)
                self.excluded()
                self.assertEqual(owner.end(kill=True), -signal.SIGKILL)
                self.serves(live)
                self.store.recover()
                self.generations(live, previous)
                self.publish(3)
                self.generations(3, live)

    def test_lock_failure_changes_nothing(self):
        self.store.lock.unlink()
        self.store.lock.symlink_to(self.root / "state/rate")
        before = snapshot(self.root)
        self.rejects("sink_failed", self.publish, 2)
        self.assertEqual(snapshot(self.root), before)


class Boundary(Case):
    def test_policy_is_one_exact_read(self):
        text = (HERE / "policies/marketdata-provisioner.hcl").read_text()
        rules = "".join(line for line in text.splitlines(True) if not line.startswith("#"))
        self.assertEqual(" ".join(rules.split()), f'path "{KV_PATH}" {{ capabilities = ["read"] }}')
        self.assertNotRegex(KV_PATH, r"[*+]")

    def test_names_match_the_unmodified_unit(self):
        unit = (ROOT / "deploy/systemd/marketdata.service").read_text()
        self.assertEqual(re.findall(r"^LoadCredential.*$", unit, re.M),
                         [f"LoadCredentialEncrypted={name}:/etc/marketdata/credentials/{name}.cred"
                          for name in NAMES])


if __name__ == "__main__":
    main("MOCK (fixture responses, in-memory sealer)")
