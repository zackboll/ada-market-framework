# SPDX-License-Identifier: Apache-2.0
"""Private namespaces for the checks that run a real tool.

`launch` starts a script as root of a new user namespace, with marked, empty
tmpfs mounts over the given directories. `verified` asks the kernel whether this
process is in such a place. Arguments and environment variables play no part in
that answer, so importing or discovering a test module cannot enable its tests.
"""

import os
import shutil
import subprocess
import sys

from synthetic import ENV

MARK = "secrets-001-disposable"
UNSHARE = ["unshare", "--user", "--map-root-user", "--mount", "--net", "--propagation", "private"]


def _marked(path):
    """Whether the visible mount at path is a tmpfs that `launch` made."""
    status = os.stat(path)
    device = f"{os.major(status.st_dev)}:{os.minor(status.st_dev)}"
    with open("/proc/self/mountinfo", encoding="utf-8", errors="surrogateescape") as mounts:
        for line in mounts:
            place, _, origin = line.partition(" - ")
            place = place.split()
            if place[2] == device and place[4] == path and origin.split()[:2] == ["tmpfs", MARK]:
                return True
    return False


def verified(*paths):
    """Whether this process is root of a one-user namespace in which every path
    is an empty mount made by `launch`. Only reads; any doubt means no."""
    try:
        with open("/proc/self/uid_map", encoding="ascii") as users:
            inside, _, count = users.read().split()
        return (inside, count) == ("0", "1") and all(_marked(path) for path in paths) \
            and not any(os.listdir(path) for path in paths)
    except (OSError, ValueError):
        return False


def command(script, paths, *options, words=()):
    """Returns the command that runs `script isolated *words` in new namespaces, or
    None if they are unavailable. The words select the child's branch; the child must
    still call `verified`."""
    hide = " && ".join(f"mount -t tmpfs -o mode=0755 {MARK} {path}" for path in paths)
    shell = [*UNSHARE, *options, "sh", "-c"]
    if not shutil.which("unshare", path=ENV["PATH"]) \
            or subprocess.run([*shell, hide], env=ENV, capture_output=True).returncode:
        return None
    return [*shell, hide + ' && exec "$@"', "sh", sys.executable, "-B", script, "isolated", *words]


def launch(script, paths, *options, env=ENV, words=()):
    """Runs that command and returns its exit status, or None without namespaces."""
    arguments = command(script, paths, *options, words=words)
    return None if arguments is None else subprocess.run(arguments, env=env).returncode
