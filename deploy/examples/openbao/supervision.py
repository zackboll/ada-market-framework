# SPDX-License-Identifier: Apache-2.0
"""The parent's side of the persistence check: interruption, leftovers, verdict.

The isolated child cannot show that nothing outlives it, so its parent looks. Every
process of a run has the run's random name in its environment, and scratch directories
have it in their path. The parent first ends two prepared runs on purpose and then does
the real one. It prints the verdict only if the child reported every required scenario
and nothing with the run's name is left.
"""

import os
from pathlib import Path
import secrets
import select
import subprocess
import tempfile
import threading
import time

RUN = "QUALIFICATION_RUN"
PIPES = "QUALIFICATION_PIPES"
READY = "ready"
PATIENCE = 90  # Seconds for a prepared run to be ready.
GRACE = 10  # Seconds for the kernel to end the processes of a namespace.


def carriers(run):
    """Command lines of the visible processes that belong to the run."""
    found = []
    for entry in Path("/proc").iterdir():
        if entry.name.isdigit():
            try:
                if f"{RUN}={run}".encode() in (entry / "environ").read_bytes().split(b"\0"):
                    found.append((entry / "cmdline").read_bytes().split(b"\0"))
            except OSError:
                pass  # It has ended, or it belongs to another user.
    return found


def files(run):
    """Names in the shared temporary directories that contain the run's name."""
    found = []
    for place in {tempfile.gettempdir(), "/tmp", "/var/tmp", "/dev/shm", "/run"}:
        try:
            found += [name for name in os.listdir(place) if run in name]
        except FileNotFoundError:
            pass
    return found


def leftovers(run):
    """Names what is left of the run, after giving it time to end."""
    deadline = time.monotonic() + GRACE
    while True:
        left = [name for name, found in (("processes", carriers(run)), ("files", files(run))) if found]
        if not left or time.monotonic() > deadline:
            return left
        time.sleep(0.05)


def attach():
    """Child's side. Ends this process when the parent is gone, however it ended, and
    returns the function that reports to the parent."""
    receipt, lifeline = map(int, os.environ[PIPES].split(","))

    def watch():
        os.read(lifeline, 1)  # Returns only when the parent's end is closed.
        os._exit(1)  # Process 1 of its namespace: the kernel ends all others.
    threading.Thread(target=watch, daemon=True).start()
    return lambda *lines: os.write(receipt, "\n".join(lines).encode())


class Child:
    """A started run, a pipe for its report and one that shows it that we live."""

    def __init__(self, command, env):
        self.receipt, receipt = os.pipe()
        lifeline, self.lifeline = os.pipe()
        try:
            self.process = subprocess.Popen(command, pass_fds=(receipt, lifeline),
                                            env={**env, PIPES: f"{receipt},{lifeline}"})
        finally:
            os.close(receipt)
            os.close(lifeline)

    def report(self, patience=0):
        if not select.select([self.receipt], [], [], patience)[0]:
            return []
        return os.read(self.receipt, 65_536).decode().splitlines()

    def abandon(self):
        """What the kernel does if this process dies."""
        if self.lifeline is not None:
            os.close(self.lifeline)
            self.lifeline = None

    def close(self):
        self.abandon()
        self.process.kill()
        self.process.wait()
        os.close(self.receipt)


def interrupt(title, command, env):
    """Ends two prepared runs. Returns None, or a message if one left something."""
    for ending in ("killed", "abandoned"):
        arguments = command("interrupted")
        if arguments is None:
            return title + ": NOT RUN, private namespaces are unavailable"
        child = Child(arguments, env)
        try:
            # Also the control for `leftovers`: it has to see a server that runs.
            if child.report(PATIENCE) != [READY] or not any(b"server" in line for line in carriers(env[RUN])):
                return title + ": FAILED, the run to interrupt did not start"
            if ending == "killed":
                child.process.kill()
            else:
                child.abandon()
            left = leftovers(env[RUN])
        finally:
            child.close()
        if left:
            return f"{title}: FAILED, a run that was {ending} left {' and '.join(left)}"
    print(title + ": two interrupted runs, killed and abandoned, left nothing", flush=True)
    return None


def complete(title, command, env, required, verdict):
    """Does the real run; returns 0, its exit status or a message."""
    arguments = command()
    if arguments is None:
        return title + ": NOT RUN, private namespaces are unavailable"
    child = Child(arguments, env)
    try:
        status = child.process.wait()
        passed = child.report()
        left = leftovers(env[RUN])
    finally:
        child.close()
    if left:
        return f"{title}: FAILED, the run left {' and '.join(left)}"
    if status or required is None:
        return status
    missing = sorted(set(required) - set(passed))
    if not required or missing:
        return f"{title}: FAILED, not reported as passed: {', '.join(missing) or 'any scenario'}"
    print(title + ": the complete run left nothing", flush=True)
    print(verdict, flush=True)
    return 0


def supervise(title, command, env, required, verdict):
    """Runs the check and returns the parent's exit status or final message.

    `command` returns the command line for a child with the given mode, or None if
    there are no namespaces. `required` is None for an exploratory run, which goes
    through the same steps but never prints the verdict.
    """
    env = {**env, RUN: secrets.token_hex(16)}
    return interrupt(title, command, env) or complete(title, command, env, required, verdict)
