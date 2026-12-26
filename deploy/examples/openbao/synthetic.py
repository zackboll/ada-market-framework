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
    appears in no file, so finding it anywhere is a leak. The leak check knows
    only NAMES and VERSIONS, so nothing else has a value. Types are exact, because
    True and 1.0 equal 1 but would give another text. The error omits the input."""
    if type(name) is not str or name not in NAMES \
            or type(version) is not int or version not in VERSIONS:
        raise ValueError("the leak check does not know this name or version")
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
# Tokens of a disposable server. `main` withholds output that holds one.
TOKENS = set()


def leaked(data):
    data = data if isinstance(data, bytes) else str(data).encode()
    return any(pattern in data for pattern in PATTERNS)


def response(version, **changes):
    """Fills the committed template in memory. `fields` replaces the secret's
    data and the other keywords replace members of its metadata."""
    document = json.loads((HERE / "fixtures/kv-v2-read.json").read_text())
    document["data"]["data"] = changes.pop("fields") if "fields" in changes \
        else {n: marker(n, version) for n in NAMES}
    document["data"]["metadata"].update({"version": version, **changes})
    return 200, json.dumps(document).encode()


def run(args, data=b""):
    """Runs a child after checking that its arguments and environment are clean."""
    if leaked("\0".join(map(str, args))) or leaked(json.dumps(ENV)):
        raise AssertionError("synthetic value in a child's arguments or environment")
    return subprocess.run(args, input=data, capture_output=True, env=ENV, timeout=60)


def published(root):
    """Yields the path and content of each regular file in the index of the Git
    repository at root: what a commit would publish.

    Content comes from Git's object store. No working file is opened, so ignored,
    untracked and locally modified files, symlink targets and submodules are out
    of reach. Without Git metadata at root this raises FileNotFoundError; it
    never searches a parent directory or walks the tree instead.
    """
    if not (root / ".git").exists():
        raise FileNotFoundError("no Git metadata")

    def git(*args, data=b""):
        result = run(["git", "-C", root, "--git-dir=.git", *args], data)
        if result.returncode:
            raise RuntimeError("git failed")
        return result.stdout
    blobs = []
    for entry in git("ls-files", "-z", "--stage").split(b"\0")[:-1]:
        details, path = entry.split(b"\t", 1)
        mode, blob, _ = details.split()
        if mode in (b"100644", b"100755"):
            blobs.append((path, blob))
    output = git("cat-file", "--batch", data=b"".join(blob + b"\n" for _, blob in blobs))
    start = 0
    for path, blob in blobs:
        end = output.index(b"\n", start)
        found, kind, size = output[start:end].split()
        if (found, kind) != (blob, b"blob"):
            raise RuntimeError("unexpected object")
        start = end + 1 + int(size) + 1
        yield path, output[end + 1:start - 1]


def check_published(root):
    """Fails if a published path or file holds a marker; returns the paths.
    The failure names the file but never shows the value."""
    paths = []
    for path, content in published(root):
        if leaked(path):
            raise AssertionError("synthetic value in a published path (withheld)")
        if leaked(content):
            raise AssertionError("synthetic value in published file " + ascii(os.fsdecode(path)))
        paths.append(path)
    return paths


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


class Result(unittest.TextTestResult):
    """Also records which tests passed, including their cleanup."""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.passed = []

    def addSuccess(self, test):
        super().addSuccess(test)
        self.passed.append(test.id())


class Runner(unittest.TextTestRunner):
    resultclass = Result


def main(title, required=(), verdict=None, report=None):
    """Runs the calling module's tests with descriptors 1 and 2 captured.

    The captured text, which includes child output and tracebacks, is shown only
    after it has been checked. A leak is reported without its content.

    Skipped tests are normally accepted, but a run without any test fails. If
    `required` names test identities, each of them must pass and every other test
    must pass too; only then is `verdict` printed, or `report` called with the
    identities if another process decides.
    """
    if not hasattr(os, "memfd_create"):
        sys.exit(f"{title}: NOT RUN, this Python lacks os.memfd_create, which holds unchecked output")
    capture = os.memfd_create("proof-output")
    saved = os.dup(1), os.dup(2)
    sys.stdout.flush()
    os.dup2(capture, 1)
    os.dup2(capture, 2)
    try:
        program = unittest.main(module="__main__", argv=sys.argv[:1], exit=False, verbosity=2,
                                testRunner=Runner)
        result = program.result
    finally:
        sys.stdout.flush()
        sys.stderr.flush()
        os.dup2(saved[0], 1)
        os.dup2(saved[1], 2)
    os.lseek(capture, 0, os.SEEK_SET)
    with os.fdopen(capture, "rb") as stream:
        text = stream.read()
    if leaked(text) or any(token.encode() in text for token in TOKENS):
        sys.exit(f"{title}: FAILED, a synthetic value or token reached the output (withheld)")
    sys.stdout.write(text.decode(errors="replace"))
    missing = sorted(set(required) - set(result.passed))
    passed = result.wasSuccessful() and bool(result.testsRun or result.skipped)
    if required:
        passed = passed and not missing and not result.skipped and len(result.passed) == result.testsRun
    print(f"{title}: {'passed' if passed else 'FAILED'}, {result.testsRun} run, "
          f"{len(result.skipped)} skipped", flush=True)
    if missing:
        print("Required but not passed: " + ", ".join(missing), flush=True)
    if required and passed:
        if report:
            report(*result.passed)
        else:
            print(verdict, flush=True)
    sys.exit(not passed)
