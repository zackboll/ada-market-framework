# SPDX-License-Identifier: Apache-2.0
"""Offline demonstration of paired credential provisioning (SECRETS-001).

Example code for the proof beside it, not an installed tool. It has no network
client and no command line. The caller supplies `fetch`, which returns one KV v2
read response, and a sealer, which turns a value into the bytes stored on disk.

Rules demonstrated here:

* Both fields come from one response carrying the version the operator asked for.
* Values meet the contract of `Alpaca.HTTPS.Load_Files` before anything is staged.
* A generation is a directory. It becomes live through one rename, never one
  rename per file.
* One operation at a time changes a store. A competing one ends as `store_busy`.
* Errors carry a fixed category. They never carry a value, a field name taken
  from the response, a response body or a chained parser exception.
"""

import contextlib
import ctypes
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import stat

KV_PATH = "kv-synthetic/data/marketdata/alpaca/synthetic-paper"
NAMES = ("alpaca-key", "alpaca-secret")
MANIFEST = "generation.json"
MAX_RESPONSE = 65_536
MAX_VERSION = 2**63 - 1  # OpenBao parses the number as a signed 64-bit integer.
# The contract of Alpaca.HTTPS_Credentials: 1 to 255 unreserved URI characters.
VALUE = re.compile(r"[A-Za-z0-9._~-]{1,255}")

AT_FDCWD = -100
RENAME_NOREPLACE = 1
RENAME_EXCHANGE = 2


class ProvisioningError(Exception):
    """A failure described only by a fixed category."""

    def __init__(self, category):
        super().__init__(category)
        self.category = category


class Pair:
    """Both values of one version. Its representation is redacted."""

    __slots__ = ("version", "_values")

    def __init__(self, version, key, secret):
        self.version = version
        self._values = {"alpaca-key": key, "alpaca-secret": secret}

    def value(self, name):
        return self._values[name]

    def __repr__(self):
        return f"<Pair version={self.version} redacted>"


def _unique(items):
    result = dict(items)
    if len(result) != len(items):
        raise ValueError
    return result


def _decode(body):
    """Returns the decoded object, or None.

    The parser's exception holds the whole document, so it must not become the
    context of the error that the caller raises.
    """
    if len(body) > MAX_RESPONSE:
        return None
    try:
        value = json.loads(body.decode("utf-8"), object_pairs_hook=_unique)
    except (ValueError, RecursionError):
        return None
    return value if isinstance(value, dict) else None


def _metadata(document):
    data = document.get("data") if document else None
    metadata = data.get("metadata") if isinstance(data, dict) else None
    return metadata if isinstance(metadata, dict) else None


def check_version(version):
    """Refuses a number that does not select one version.

    OpenBao answers a read of version 0 or of a negative version with the latest
    one, and a number that it cannot parse with status 500.
    """
    if type(version) is not int or not 1 <= version <= MAX_VERSION:
        raise ProvisioningError("invalid_requested_version")


def parse_response(status, body, version):
    """Validates one KV v2 read response and returns its Pair.

    `version` is the exact version the operator selected. A response with a
    scheduled deletion time is refused, so the result needs no clock.
    """
    check_version(version)
    if status == 403:
        raise ProvisioningError("permission_denied")
    document = _decode(body)
    metadata = _metadata(document)
    if status == 404:
        # KV v2 answers 404 with metadata for a deleted or destroyed version,
        # and 404 without it for an unknown path or version, which includes one
        # that max_versions has removed.
        if metadata and metadata.get("destroyed") is True:
            raise ProvisioningError("version_destroyed")
        if metadata and metadata.get("deletion_time"):
            raise ProvisioningError("version_deleted")
        raise ProvisioningError("version_not_found")
    if status in (429, 500, 502, 503, 504):
        raise ProvisioningError("vault_unavailable")
    if status != 200:
        raise ProvisioningError("unexpected_status")
    if metadata is None:
        raise ProvisioningError("malformed_response")
    if metadata.get("destroyed") is not False:
        raise ProvisioningError("version_destroyed")
    if metadata.get("deletion_time") != "":
        raise ProvisioningError("version_deleted")
    if type(metadata.get("version")) is not int or metadata["version"] != version:
        raise ProvisioningError("version_mismatch")
    fields = document["data"].get("data")
    if not isinstance(fields, dict):
        raise ProvisioningError("malformed_response")
    if any(name not in fields for name in NAMES):
        raise ProvisioningError("missing_field")
    if len(fields) != len(NAMES):
        raise ProvisioningError("unexpected_field")
    for name in NAMES:
        if not isinstance(fields[name], str) or not VALUE.fullmatch(fields[name]):
            raise ProvisioningError("invalid_value")
    return Pair(version, *(fields[name] for name in NAMES))


def _rename(source, target, flags):
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renameat2(AT_FDCWD, os.fsencode(source), AT_FDCWD, os.fsencode(target), flags):
        raise ProvisioningError("publication_failed")


def _sync(directory):
    descriptor = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def _write(path, data):
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "wb") as output:
        output.write(data)
        output.flush()
        os.fsync(output.fileno())


class Store:
    """Test-only sink holding a live, a staged and a previous generation.

    `root/credentials` stands for `/etc/marketdata/credentials`; the file names
    in it are those of the unmodified unit. `stopped` reports whether the
    collector is stopped. `step` is called with the name of each stage so that a
    test can fail or pause there.

    `publish`, `recover` and `rollback` each own the store from before their first
    change until they end. Ownership is a kernel lock on `credentials.lock`, so it
    also excludes other processes and ends with its process. The lock file is
    never exchanged or deleted: a replacement would be a different lock.
    """

    def __init__(self, root, sealer, stopped=lambda: True, step=lambda name: None):
        self.live = Path(root) / "credentials"
        self.staging = Path(root) / "credentials.staging"
        self.previous = Path(root) / "credentials.previous"
        self.lock = Path(root) / "credentials.lock"
        self.sealer = sealer
        self.stopped = stopped
        self.step = step

    @contextlib.contextmanager
    def _owned(self):
        """Owns the store, or raises `store_busy` at once without changing it."""
        descriptor = category = None
        try:
            # Python does not pass this descriptor on to the programs it starts.
            descriptor = os.open(self.lock, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
            fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            category = "store_busy"
        except OSError:
            category = "sink_failed"
        try:
            if category:
                raise ProvisioningError(category)
            yield
        finally:
            if descriptor is not None:
                os.close(descriptor)

    def manifest(self, directory):
        """Checks a generation's inventory, modes and digests."""
        manifest = None
        try:
            files = {name: directory / (name + ".cred") for name in NAMES}
            paths = [directory / MANIFEST, *files.values()]
            complete = sorted(os.listdir(directory)) == sorted(path.name for path in paths)
            if complete and all(path.lstat().st_mode == stat.S_IFREG | 0o600 for path in paths):
                found = json.loads((directory / MANIFEST).read_bytes())
                digests = {name: hashlib.sha256(path.read_bytes()).hexdigest()
                           for name, path in files.items()}
                if found["files"] == digests and {"id", "replaces", "version"} < set(found):
                    manifest = found
        except (OSError, ValueError, KeyError, TypeError):
            pass
        if manifest is None:
            raise ProvisioningError("incomplete_generation")
        return manifest

    def verify(self, directory, pair=None):
        """Unseals both files under their own names; compares them with pair."""
        manifest = self.manifest(directory)
        for name in NAMES:
            value = self.sealer.unseal(name, (directory / (name + ".cred")).read_bytes())
            if not VALUE.fullmatch(value) or (pair and value != pair.value(name)):
                raise ProvisioningError("verification_failed")
        return manifest

    def recover(self):
        """Resolves a staging directory left by an interrupted run.

        After the exchange the staging name holds the generation that the live
        one replaced: keep it for rollback. Otherwise it was never live.
        """
        with self._owned():
            self._recover()

    def _recover(self):
        self.step("recovery")
        if not self.staging.exists():
            return
        # A damaged live generation stops here, before anything is deleted.
        replaced = self.manifest(self.live)["replaces"] if self.live.exists() else None
        try:
            retired = replaced is not None and self.manifest(self.staging)["id"] == replaced
        except ProvisioningError:
            retired = False
        if retired:
            self._retire()
        else:
            shutil.rmtree(self.staging)

    def _retire(self):
        if self.previous.exists():
            shutil.rmtree(self.previous)
        os.rename(self.staging, self.previous)
        _sync(self.live.parent)

    def _stage(self, pair, replaces):
        self.staging.mkdir(mode=0o700)
        digests = {}
        for name in NAMES:
            sealed = self.sealer.seal(name, pair.value(name))
            digests[name] = hashlib.sha256(sealed).hexdigest()
            _write(self.staging / (name + ".cred"), sealed)
            self.step("after_" + name)
        manifest = {"id": secrets.token_hex(8), "replaces": replaces,
                    "version": pair.version, "files": digests}
        _write(self.staging / MANIFEST, json.dumps(manifest).encode())
        _sync(self.staging)

    def publish(self, pair):
        """Stages, verifies and publishes pair as one generation.

        Any failure before the rename leaves the live directory untouched.
        """
        with self._owned():
            self._publish(pair)

    def _publish(self, pair):
        self._recover()
        self.step("before_staging")
        replaces = self.manifest(self.live)["id"] if self.live.exists() else None
        published = False
        try:
            self._stage(pair, replaces)
            self.step("validation")
            self.verify(self.staging, pair)
            self.step("before_publication")
            if not self.stopped():
                raise ProvisioningError("service_running")
            _rename(self.staging, self.live, RENAME_EXCHANGE if replaces else RENAME_NOREPLACE)
            published = True
            _sync(self.live.parent)
        except OSError:
            raise ProvisioningError("sink_failed") from None
        finally:
            if not published:
                shutil.rmtree(self.staging, ignore_errors=True)
        self.step("after_publication")
        if replaces:
            self._retire()

    def rollback(self):
        """Exchanges the verified previous generation with the live one."""
        with self._owned():
            self._recover()
            self.verify(self.previous)
            if not self.stopped():
                raise ProvisioningError("service_running")
            _rename(self.previous, self.live, RENAME_EXCHANGE)
            _sync(self.live.parent)


def provision(fetch, version, store):
    """Reads one version once and publishes it.

    The version is checked before the read, which discloses values and can use up
    the token. The store is not touched unless the whole response is valid.
    """
    check_version(version)
    response = None
    try:
        response = fetch(KV_PATH, version)
    except OSError:
        pass
    if response is None:
        raise ProvisioningError("vault_unavailable")
    store.publish(parse_response(*response, version))
