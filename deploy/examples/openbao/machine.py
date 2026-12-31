# SPDX-License-Identifier: Apache-2.0
"""The host's side of the disposable guest: its disks, its start and its reports.

The guest is a QEMU/KVM machine without a network device or shared directory. Its base is a
sealed copy in memory of the recorded Debian image. What it writes goes to a file that has
no name from the start (O_TMPFILE), so the kernel frees it when the last process that has it
open ends, however that happens. A third, read-only disk brings the files in PAYLOAD.

Nothing here needs privileges, and nothing is installed or changed on the host.
"""

import base64
from contextlib import ExitStack
import hashlib
import io
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import stat
import subprocess
import tarfile
import time

import disposable
import qualification
from synthetic import ENV, HERE, ROOT

QEMU = "qemu-system-x86_64"
TOOLS = (QEMU, "qemu-img")
FIRMWARE = Path("/usr/share/OVMF/OVMF_CODE_4M.fd")  # With SeaBIOS the image's boot loader resets in a loop.
STORAGE = "/var/tmp"  # Has to be on a disk.
DEADLINE = 900  # Seconds for a whole run of the guest, with its reboot.
EXAMPLE = "deploy/examples/openbao/"
PROGRAMS = tuple("build/bin/" + name for name in (
    "market-data-service", "market-data-service-tls-test", "market-data-request"))
# Every file that enters the guest, except the verified `bao`.
PAYLOAD = (*PROGRAMS, *(EXAMPLE + name for name in (
    "adapter.py", "disposable.py", "guest.py", "integration_persistence.py", "isolation.py", "openbao-release.json",
    "policies/marketdata-provisioner.hcl", "provisioning.py", "qualification.py", "supervision.py", "synthetic.py",
    "test_provisioning.py", "test_systemd_creds.py")),
    "deploy/systemd/marketdata.service", "deploy/systemd/policy.json",
    "services/market_data/tests/test_data_access.py", "providers/alpaca/tests/https_fixture.py")
BOOT = f"""\
[Unit]
After=basic.target dbus.service
OnFailure=poweroff.target
[Service]
ExecStart=/usr/bin/python3 -I -B /run/credentials/@system/qualification.py
StandardOutput=null
StandardError=journal+console
"""


class Broken(RuntimeError):
    """The machine did not do what a run needs."""


def lacking(image, programs=PROGRAMS):
    """Names what this system does not offer for a real guest that needs these programs."""
    found = [str(path) for path, mode in ((Path("/dev/kvm"), os.R_OK | os.W_OK), (FIRMWARE, os.R_OK))
             if not os.access(path, mode)]
    found += [name for name in TOOLS if not shutil.which(name, path=ENV["PATH"])]
    found += [name for name in programs if not os.access(ROOT / name, os.X_OK)]
    if not (os.path.isabs(image) and os.path.isfile(image)):
        found.append("GUEST_IMAGE, the absolute path of " + IMAGE["name"])
    elif not recorded(image):
        found.append("GUEST_IMAGE with the recorded digest")
    try:
        os.close(nameless())
    except OSError:
        found.append("files without a name in " + STORAGE)
    if filesystem() in ("tmpfs", "ramfs"):
        found.append(STORAGE + " on a disk")
    return found


def recorded(path):
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest() == IMAGE["sha256"]


def nameless():
    return os.open(STORAGE, os.O_TMPFILE | os.O_RDWR | os.O_CLOEXEC, 0o600)


def filesystem():
    """The type of the file system that holds the disposable disk, or None if unknown."""
    device = os.stat(STORAGE).st_dev
    for line in Path("/proc/self/mountinfo").read_text(errors="surrogateescape").splitlines():
        place, _, origin = line.partition(" - ")
        if place.split()[2] == f"{os.major(device)}:{os.minor(device)}":
            return origin.split()[0]
    return None


def reading(descriptor, flags=os.O_RDONLY):
    """Opens the same file again, only for reading or, with O_WRONLY, only for writing. QEMU
    accepts no descriptor that allows more than it asks for."""
    return os.open(f"/proc/self/fd/{descriptor}", flags | os.O_CLOEXEC)


def pinned_path(stack, path, parent=None, directory=False):
    """Pin each component without opening it for I/O. Never follow a symlink,
    even in the root path. The stack owns the descriptors until the read ends."""
    path = Path(path)
    if (parent is not None and path.is_absolute()) or ".." in path.parts or not path.parts:
        raise Broken("invalid input path")
    for index, part in enumerate(path.parts):
        flags = os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC
        if directory or index + 1 < len(path.parts):
            flags |= os.O_DIRECTORY
        parent = os.open(part, flags, dir_fd=parent)
        stack.callback(os.close, parent)
    return parent


def regular(path, parent=None):
    """Read only the pinned regular file, not a second resolution of its name."""
    with ExitStack() as stack:
        pinned = pinned_path(stack, path, parent)
        if not stat.S_ISREG(os.fstat(pinned).st_mode):
            raise Broken(f"{path} is not a regular file")
        with open(f"/proc/self/fd/{pinned}", "rb") as file:
            return file.read()


IMAGE = json.loads(regular(HERE / "guest-image.json"))


def pack(bao, root=ROOT, names=PAYLOAD, extra=()):
    """Puts exactly the named files, and the (name, content) pairs of `extra`, into memory.
    Returns the descriptor, the digest of the whole and the digest of each file."""
    with ExitStack() as stack:
        parent = pinned_path(stack, root, directory=True)
        memory = os.memfd_create("payload")  # Default is MFD_CLOEXEC.
        stack.callback(os.close, memory)
        with open(memory, "w+b", closefd=False) as output:
            digests = write_payload(output, parent, bao, names, extra)
            output.seek(0)
            digest = hashlib.file_digest(output, "sha256").hexdigest()
        return os.dup(memory), digest, digests


def write_payload(output, parent, bao, names=PAYLOAD, extra=()):
    digests, extra = {}, dict(extra)
    with tarfile.open(fileobj=output, mode="w:") as archive:
        for name in (*names, *extra, "bao"):
            if name == "bao":
                content = Path(f"/proc/self/fd/{bao}").read_bytes()
            else:
                content = extra[name] if name in extra else regular(name, parent)
            member = tarfile.TarInfo(name)
            member.size, member.mode = len(content), 0o755 if name in (*PROGRAMS, "bao") else 0o644
            archive.addfile(member, io.BytesIO(content))
            digests[name] = hashlib.sha256(content).hexdigest()
    return digests


def arguments(base, disk, payload, report, console, credentials, name, data=()):
    """The machine. The first five are descriptors, and so are the empty disks in `data`."""
    files = {"base": (base, "on"), "disk": (disk, "off"), "payload": (payload, "on")}
    line = [QEMU, "-nodefaults", "-no-user-config", "-machine", "q35,accel=kvm,pflash0=firmware", "-cpu", "host", "-smp", "4",
            "-m", "4096", "-display", "none", "-nic", "none", "-sandbox",
            "on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny",
            "-blockdev", f"driver=file,node-name=firmware,read-only=on,filename={FIRMWARE}"]
    for number, (node, (descriptor, readonly)) in enumerate(files.items(), 1):
        line += ["-add-fd", f"fd={descriptor},set={number}", "-blockdev",
                 f"driver=file,node-name={node}-file,filename=/dev/fdset/{number},read-only={readonly}"]
    line += ["-blockdev", "driver=qcow2,node-name=base,file=base-file,read-only=on",
             "-blockdev", "driver=qcow2,node-name=disk,file=disk-file,backing=base",
             "-blockdev", "driver=raw,node-name=payload,file=payload-file,read-only=on",
             "-device", f"virtio-blk-pci,drive=disk,serial={disposable.serial(name)},bootindex=1",
             "-device", "virtio-blk-pci,drive=payload,serial=payload",
             "-chardev", "file,id=console,path=/dev/fdset/9", "-add-fd", f"fd={console},set=9", "-serial", "chardev:console",
             "-device", "virtio-serial-pci", "-chardev", f"socket,id=report,fd={report}",
             "-device", "virtserialport,chardev=report,name=report"]
    for number, descriptor in enumerate(data):
        line += ["-add-fd", f"fd={descriptor},set={10 + number}", "-blockdev",
                 f"driver=file,node-name=data-{number}-file,filename=/dev/fdset/{10 + number},read-only=off",
                 "-blockdev", f"driver=raw,node-name=data-{number},file=data-{number}-file",
                 "-device", f"virtio-blk-pci,drive=data-{number},serial=data-{number}"]
    values = [f"value=io.systemd.credential.binary:{key}={base64.b64encode(value.encode()).decode()}"
              for key, value in credentials.items()]
    return [*line, "-smbios", ",".join(["type=11", *values])]


class Machine:
    """One run of a guest with new disks. `entry` is the script that disposable.py starts
    there, and `names` and `extra` are the files that it gets.
    `data` holds the sizes of more empty disks, which are as nameless as the first."""

    def __init__(self, image, bao, mode, entry="guest.py", names=PAYLOAD, extra=(), data=()):
        self.name, self.lines, self.held, self.process = secrets.token_hex(16), [], [], None
        self.channel = None
        try:
            self.console, self.errors = (self.hold(os.memfd_create(name)) for name in ("console", "errors"))
            self.start(image, bao, mode, entry, names, extra, data)
        except BaseException:
            self.close()
            raise

    def hold(self, descriptor):
        self.held.append(descriptor)
        return descriptor

    def start(self, image, bao, mode, entry="guest.py", names=PAYLOAD, extra=(), data=()):
        disk = self.hold(nameless())
        info = os.fstat(disk)
        self.links, self.disk = info.st_nlink, (info.st_dev, info.st_ino)
        self.data = []
        for size in data:
            self.data.append(self.hold(nameless()))
            os.truncate(self.data[-1], size)
        self.disks = [self.disk, *((os.fstat(each).st_dev, os.fstat(each).st_ino) for each in self.data)]
        base = self.hold(qualification.sealed(image))
        if not recorded(f"/proc/self/fd/{base}"):  # What was checked before may have changed.
            raise Broken("the image is not the recorded one")
        payload, digest, self.digests = pack(bao, names=names, extra=extra)
        self.hold(payload)
        made = subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", "-u", "-b", "base", "-F", "qcow2",
                               f"/proc/self/fd/{disk}", str(IMAGE["virtual_size"])], pass_fds=(disk,), env=ENV, capture_output=True, timeout=30)
        if made.returncode:
            raise Broken("the disposable disk could not be made")
        plan = {"mode": mode, "entry": entry, "sha256": digest, "size": os.fstat(payload).st_size}
        credentials = {"qualification.nonce": self.name, "qualification.json": json.dumps(plan),
                       "qualification.py": regular(HERE / "disposable.py").decode(),
                       "systemd.extra-unit.qualification.service": BOOT,
                       "systemd.unit-dropin.multi-user.target": "[Unit]\nWants=qualification.service\n",
                       "systemd.extra-unit.systemd-firstboot.service": ""}  # It would wait for a key press.
        self.channel, channel = socket.socketpair()
        with channel:
            passed = [self.hold(reading(base)), disk, self.hold(reading(payload)), channel.fileno(),
                      self.hold(reading(self.console, os.O_WRONLY))]
            self.process = subprocess.Popen(arguments(*passed, credentials, self.name, self.data), pass_fds=[*passed, *self.data], env=ENV,
                                            stdin=subprocess.DEVNULL, stdout=self.errors, stderr=self.errors)

    def reports(self, deadline=DEADLINE):
        """Yields each line of the guest until the machine has ended."""
        end, pending = time.monotonic() + deadline, b""

        def remaining():
            left = end - time.monotonic()
            if left <= 0:
                raise Broken("the guest did not end in time")
            return left

        while True:
            self.channel.settimeout(remaining())
            try:
                received = self.channel.recv(1 << 16)
            except TimeoutError:
                raise Broken("the guest did not end in time") from None
            if not received:
                break
            *lines, pending = (pending + received).split(b"\n")
            for line in lines:
                remaining()  # Readable sockets and buffered lines do not imply time remains.
                self.lines.append(line)
                yield line
        try:
            status = self.process.wait(min(30, remaining()))
        except subprocess.TimeoutExpired:
            raise Broken("the guest did not end in time") from None
        remaining()
        if pending or status:
            said = Path(f"/proc/self/fd/{self.errors}").read_text(errors="replace").strip()[-300:]
            raise Broken("the machine did not end in order" + (said and ": " + said))

    def output(self):
        """What the guest wrote to its console."""
        return Path(f"/proc/self/fd/{self.console}").read_bytes()

    def close(self):
        """Ends the machine and gives up its disks. Can be called again."""
        with ExitStack() as cleanup:
            while self.held:
                cleanup.callback(os.close, self.held.pop())
            if self.channel is not None:
                cleanup.callback(self.channel.close)
            if self.process:
                self.process.kill()
                try:
                    self.process.wait(30)  # Separate, bounded cleanup even on deadline expiry.
                except subprocess.TimeoutExpired:
                    raise Broken("the guest could not be reaped") from None
