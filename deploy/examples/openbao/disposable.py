# SPDX-License-Identifier: Apache-2.0
"""Refuses to run anywhere but in the disposable guest that machine.py starts.

At each boot the guest gets this file from the virtual firmware and runs it by itself, so it
uses only the standard library. It checks, unpacks the files of the run at the first boot,
and starts the guest script that the plan names. Everything else that runs in the guest calls `require` first.

No argument or variable takes part in the answer. The run's name comes from the virtual
firmware and has to be in the serial number of the disk that holds the root file system. A
development host, a container and an unrelated guest have neither. The checks are ordinary
conditions, not `assert`, so an optimizing Python keeps them.
"""

import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tarfile

NONCE = "run/credentials/@system/qualification.nonce"
PLAN = "run/credentials/@system/qualification.json"  # Digest and size of the payload, the script and the mode.
PAYLOAD = "/dev/disk/by-id/virtio-payload"
INSTALLED = "opt/qualification"
ENTRIES = ("guest.py", "network_guest.py")
SHARED = ("9p", "virtiofs", "nfs", "nfs4", "cifs", "smb3", "vboxsf", "vmhgfs")
# None of this may exist before the installation.
FOREIGN = ("etc/marketdata", "var/lib/marketdata", "etc/systemd/system/marketdata.service", "etc/openbao",
           "var/lib/openbao", "usr/bin/bao", "usr/local/bin/bao", "etc/vault.d", "var/lib/systemd/credential.secret",
           "root/administrator", "run/provisioner", INSTALLED)


class Refused(RuntimeError):
    """This is not the disposable guest, or not in the expected state."""


def serial(nonce):
    """The serial number of the disposable disk. Virtio allows 20 characters."""
    return "secrets-004-" + nonce[:8]


def problems(fresh, root=Path("/"), uid=None, device=None):
    """Names every reason to refuse. `fresh` also requires that nothing is installed. The
    other parameters exist for the offline tests."""
    uid = os.geteuid() if uid is None else uid
    device = os.stat(root).st_dev if device is None else device

    def text(path):
        try:
            return (root / path).read_text(encoding="utf-8", errors="replace").strip("\0\n ")
        except OSError:
            return ""
    found = []
    if uid != 0:
        found.append("not root")
    if text("proc/1/comm") != "systemd":
        found.append("process 1 is not systemd")
    if (root / "run/systemd/container").exists():
        found.append("a container")
    if text("sys/class/dmi/id/sys_vendor") != "QEMU":
        found.append("not a QEMU guest")
    release = dict(line.partition("=")[::2] for line in text("etc/os-release").splitlines())
    if (release.get("ID"), release.get("VERSION_ID")) != ("debian", '"13"'):
        found.append("not Debian 13")
    try:
        interfaces = os.listdir(root / "sys/class/net")
    except OSError:
        interfaces = []
    if interfaces != ["lo"]:
        found.append("a network interface other than loopback, or none")
    nonce = text(NONCE)
    if not re.fullmatch("[0-9a-f]{32}", nonce):
        found.append("no run name from the firmware")
    # The directory of a partition is below that of its disk.
    disk = (root / f"sys/dev/block/{os.major(device)}:{os.minor(device)}").resolve().parent
    try:
        marked = (disk / "serial").read_text().strip()
    except OSError:
        marked = ""
    if not nonce or marked != serial(nonce):
        found.append("the root file system is not on the disposable disk")
    mounts = [line.partition(" - ")[2].split(" ")[0] for line in text("proc/self/mountinfo").splitlines()]
    if not mounts or any(kind in SHARED for kind in mounts):
        found.append("a shared directory, or an unknown list of mounts")
    if fresh:
        found += [f"/{path} exists already" for path in FOREIGN if os.path.lexists(root / path)]
    elif text(INSTALLED + "/ready") != nonce or not nonce:
        found.append("not installed by this run")
    return found


def require(fresh=False):
    """Returns the run's name, or raises Refused."""
    found = problems(fresh)
    if found:
        raise Refused("REFUSED, this is not the disposable guest: " + ", ".join(found))
    return Path("/", NONCE).read_text().strip()


def entry():
    """The script of this run, which has to be one of ENTRIES."""
    name = json.loads(Path("/", PLAN).read_text()).get("entry")
    if name not in ENTRIES:
        raise Refused("REFUSED, the plan names no known script")
    return name


def unpack(nonce):
    """Unpacks the read-only payload disk after checking its digest."""
    plan = json.loads(Path("/", PLAN).read_text())
    digest, left = hashlib.sha256(), plan["size"]
    with open(PAYLOAD, "rb") as disk:
        while left:
            block = disk.read(min(left, 1 << 20))
            if not block:
                raise Refused("REFUSED, the payload is too short")
            digest.update(block)
            left -= len(block)
        if digest.hexdigest() != plan["sha256"]:
            raise Refused("REFUSED, the payload is not the one of this run")
        disk.seek(0)
        target = Path("/", INSTALLED)
        target.mkdir(mode=0o755)  # Nothing in it is private.
        with tarfile.open(fileobj=disk, mode="r:") as archive:
            archive.extractall(target, filter="data")
    (target / "ready").write_text(nonce)


if __name__ == "__main__":
    first = not os.path.lexists(Path("/", INSTALLED))
    try:
        run = require(fresh=first)
        if first:
            unpack(run)
        require()
        script = entry()
    except Refused as refusal:
        sys.exit(str(refusal))
    os.execv(sys.executable, [sys.executable, "-B", f"/{INSTALLED}/deploy/examples/openbao/{script}"])
