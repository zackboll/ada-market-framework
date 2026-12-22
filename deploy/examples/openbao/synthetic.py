# SPDX-License-Identifier: Apache-2.0
"""Invented values, leak checks and in-memory doubles for the SECRETS-001 proof."""

import base64
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import unittest

from provisioning import NAMES, ProvisioningError

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
VERSIONS = (1, 2, 3)
ENV = {"PATH": os.defpath, "LC_ALL": "C"}


def marker(name, version):
    """Derives an invented value. It is the same on every run, but its text
    appears in no file, so finding it anywhere is a leak."""
    return "syn." + hashlib.sha256(f"SECRETS-001/{name}/{version}".encode()).hexdigest()


MARKERS = tuple(marker(name, version) for name in NAMES for version in VERSIONS)


def _encodings():
    for text in MARKERS:
        raw = text.encode()
        yield raw
        yield raw.hex().encode()
        # The part of the Base64 text that does not depend on its neighbours.
        for shift in range(3):
            yield base64.b64encode(b"\0" * shift + raw)[4:-4]


PATTERNS = tuple(_encodings())


def leaked(data):
    data = data if isinstance(data, bytes) else str(data).encode()
    return any(pattern in data for pattern in PATTERNS)


def response(version, **changes):
    """Fills the committed template in memory. `fields` replaces the secret's
    data and the other keywords replace members of its metadata."""
    document = json.loads((HERE / "fixtures/kv-v2-read.json").read_text())
    document["data"]["data"] = changes.pop("fields", {n: marker(n, version) for n in NAMES})
    document["data"]["metadata"].update({"version": version, **changes})
    return 200, json.dumps(document).encode()


def run(args, data=b""):
    """Runs a child after checking that its arguments and environment are clean."""
    if leaked("\0".join(map(str, args))) or leaked(json.dumps(ENV)):
        raise AssertionError("synthetic value in a child's arguments or environment")
    return subprocess.run(args, input=data, capture_output=True, env=ENV, timeout=60)


class MemorySealer:
    """Double for systemd-creds. Files hold salted handles, never the values.
    Like the real tool it binds the name."""

    def __init__(self):
        self._salt = secrets.token_bytes(32)
        self._sealed = {}

    def seal(self, name, value):
        handle = hashlib.sha256(self._salt + f"{name}={value}".encode()).hexdigest().encode()
        self._sealed[handle] = (name, value)
        return handle

    def unseal(self, name, sealed):
        bound, value = self._sealed.get(sealed, (None, None))
        if bound != name:
            raise ProvisioningError("unsealing_failed")
        return value


def main(title):
    """Runs the calling module's tests with descriptors 1 and 2 captured.

    The captured text, which includes child output and tracebacks, is shown only
    after it has been checked. A leak is reported without its content.
    """
    capture = os.memfd_create("proof-output")
    saved = os.dup(1), os.dup(2)
    sys.stdout.flush()
    os.dup2(capture, 1)
    os.dup2(capture, 2)
    try:
        program = unittest.main(module="__main__", argv=sys.argv[:1], exit=False, verbosity=2)
        result = program.result
    finally:
        sys.stdout.flush()
        sys.stderr.flush()
        os.dup2(saved[0], 1)
        os.dup2(saved[1], 2)
    os.lseek(capture, 0, os.SEEK_SET)
    with os.fdopen(capture, "rb") as stream:
        text = stream.read()
    if leaked(text):
        sys.exit(f"{title}: FAILED, a synthetic value reached the output (withheld)")
    sys.stdout.write(text.decode(errors="replace"))
    outcome = "passed" if result.wasSuccessful() else "FAILED"
    print(f"{title}: {outcome}, {result.testsRun} run, {len(result.skipped)} skipped", flush=True)
    sys.exit(not result.wasSuccessful())
