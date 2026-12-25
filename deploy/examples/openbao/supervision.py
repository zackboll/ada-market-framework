# SPDX-License-Identifier: Apache-2.0
"""The parent's side of the persistence check: interruption, leftovers, verdict.

The isolated child cannot show that nothing outlives it, so its parent looks. The parent
first ends two prepared runs on purpose and then does the real one. It prints the verdict
only if the child reported every required scenario and nothing of the run is left.

The parent looks only at what it owns. While it supervises, the kernel gives it every
descendant whose own parent has ended, also one that is detached or has another
environment. So it has a child as long as any descendant exists, and `waitid` answers
whether it has one. No other process is listed, read or signaled. Files are found by the
run's random name, which is in the path of its scratch directories.

Nothing is started that could not be owned: `Child` refuses where `lacking` names
something or this process does not adopt orphans. If a process survives the cleanup all
the same, `NotEnded` says so.
"""

import ctypes
import os
from pathlib import Path
import secrets
import select
import signal
import socket
import subprocess
import tempfile
import threading
import time

RUN = "QUALIFICATION_RUN"
CHANNEL = "QUALIFICATION_CHANNEL"
READY = "ready"
PATIENCE = 90  # Seconds for a prepared run to be ready.
GRACE = 10  # Seconds for the kernel to end the processes of a namespace.
PR_SET_CHILD_SUBREAPER = 36
PR_GET_CHILD_SUBREAPER = 37
WALL = 0x40000000  # __WALL: children of every kind. Python does not name it.


class NotEnded(RuntimeError):
    """A descendant is still there after the cleanup."""


def listed():
    """Whether the kernel lists the children of a thread (CONFIG_PROC_CHILDREN)."""
    try:
        Path(f"/proc/self/task/{threading.get_native_id()}/children").read_text()
        return True
    except OSError:
        return False


def handles():
    """Whether the kernel, and not only this Python, has process handles and answers by
    one whether it is of a child. Asks about this process, which is not its own child."""
    try:
        handle = os.pidfd_open(os.getpid())
    except OSError:
        return False
    try:
        signal.pidfd_send_signal(handle, 0)  # Sends nothing.
        os.waitid(os.P_PIDFD, handle, os.WEXITED | os.WNOHANG | os.WNOWAIT | WALL)
    except ChildProcessError:
        return True
    except OSError:
        pass
    finally:
        os.close(handle)
    return False


def adopting():
    """Whether this process adopts its orphaned descendants; None if it cannot."""
    enabled = ctypes.c_int()
    try:
        failed = ctypes.CDLL(None).prctl(PR_GET_CHILD_SUBREAPER, ctypes.byref(enabled),
                                         *map(ctypes.c_ulong, (0, 0, 0)))
    except AttributeError:
        return None
    return None if failed else bool(enabled.value)


def lacking():
    """Names what this Python build or kernel does not offer for owning processes."""
    names = [f"{module.__name__}.{name}" for module, names in (
        (os, ("waitid", "pidfd_open", "P_PIDFD")), (signal, ("pidfd_send_signal",)),
        (socket, ("send_fds", "recv_fds"))) for name in names if not hasattr(module, name)]
    return ["/proc/self/task/*/children"] * (not listed()) + names \
        + ["process handles in the kernel"] * (not names and not handles()) \
        + unadoptable()


def adopt(enabled):
    """Sets whether this process becomes the parent of its orphaned descendants. Raises
    OSError if the kernel refuses."""
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.prctl(PR_SET_CHILD_SUBREAPER, *map(ctypes.c_ulong, (enabled, 0, 0, 0))):
        raise OSError(ctypes.get_errno(), "prctl")


def restored(enabled):
    """Sets it back and returns whether the kernel accepted that."""
    try:
        adopt(enabled)
        return True
    except OSError:
        return False


def unadoptable():
    """Names the request about orphans that the kernel does not serve, if any. A kernel or
    a filter can answer the question and still refuse the change, so this tries it, and
    leaves the setting as it was. A process that adopts orphans never stops meanwhile."""
    before = adopting()
    if before is None:
        return ["prctl(PR_GET_CHILD_SUBREAPER)"]
    try:
        adopt(True)
        works = adopting()
    except OSError:
        works = False
    return [] if restored(before) and works else ["prctl(PR_SET_CHILD_SUBREAPER)"]


def remaining(process=None):
    """Whether this process still has a child. Reaps those that have ended; `process`
    keeps its own exit status."""
    while True:
        try:
            ended = os.waitid(os.P_ALL, 0, os.WEXITED | os.WNOHANG | os.WNOWAIT | WALL)
        except ChildProcessError:
            return False
        if ended is None:
            return True
        if process and process.returncode is None and ended.si_pid == process.pid:
            process.wait()
        else:
            os.waitid(os.P_PID, ended.si_pid, os.WEXITED | WALL)


def children():
    """The process numbers of this process's own children, from the kernel."""
    found = []
    for task in Path("/proc/self/task").iterdir():
        try:
            found += map(int, (task / "children").read_text().split())
        except OSError:
            pass  # The thread has ended.
    return found


def end(process=None):
    """Kills the remaining descendants. The children of a killed one become ours, so this
    repeats until none is left. A number is never enough: the signal goes through a
    handle, and only after `waitid` has confirmed that the handle is of our child.
    Raises NotEnded if one is still there after GRACE seconds."""
    deadline = time.monotonic() + GRACE
    while remaining(process):
        if time.monotonic() > deadline:
            raise NotEnded("the cleanup could not end every process of the run")
        for number in children():
            try:
                handle = os.pidfd_open(number)
            except ProcessLookupError:
                continue
            try:
                os.waitid(os.P_PIDFD, handle, os.WEXITED | os.WNOHANG | os.WNOWAIT | WALL)
                signal.pidfd_send_signal(handle, signal.SIGKILL)
            except (ChildProcessError, ProcessLookupError):
                pass
            finally:
                os.close(handle)
        time.sleep(0.01)


def files(run):
    """Names in the shared temporary directories that contain the run's name."""
    found = []
    for place in {tempfile.gettempdir(), "/tmp", "/var/tmp", "/dev/shm", "/run"}:
        try:
            found += [name for name in os.listdir(place) if run in name]
        except FileNotFoundError:
            pass
    return found


def leftovers(run, process=None):
    """Names what is left of the run, after giving it time to end."""
    deadline = time.monotonic() + GRACE
    while True:
        left = [name for name, found in (("processes", remaining(process)), ("files", files(run))) if found]
        if not left or time.monotonic() > deadline:
            return left
        time.sleep(0.05)


def attach():
    """Child's side. Ends this process when the parent is gone, however it ended, and
    returns the function that reports to the parent. Its `server` is the number of a
    child of the caller; the parent gets a handle of that process."""
    channel = socket.socket(fileno=int(os.environ[CHANNEL]))

    def watch():
        try:
            channel.recv(1)  # Returns only when the parent's end is closed.
        finally:
            os._exit(1)  # Process 1 of its namespace: the kernel ends all others.

    def send(*lines, server=None):
        handles = [] if server is None else [os.pidfd_open(server)]
        try:
            socket.send_fds(channel, ["\n".join(lines).encode()], handles)
        finally:
            for handle in handles:
                os.close(handle)
    threading.Thread(target=watch, daemon=True).start()
    return send


class Child:
    """A started run and a socket, which brings its report and shows it that we live.
    Raises RuntimeError, and starts nothing, if this process could not own the run."""

    def __init__(self, command, env):
        if lacking() or not adopting():
            raise RuntimeError("not started, because its processes could not be owned")
        self.handles = []
        self.channel, channel = socket.socketpair(socket.AF_UNIX, socket.SOCK_SEQPACKET)
        with channel:
            self.process = subprocess.Popen(command, pass_fds=(channel.fileno(),),
                                            env={**env, CHANNEL: str(channel.fileno())})

    def report(self, patience=0):
        if not select.select([self.channel], [], [], patience)[0]:
            return []
        content, handles, _, _ = socket.recv_fds(self.channel, 65_536, 1, socket.MSG_CMSG_CLOEXEC)
        self.handles += handles
        return content.decode().splitlines()

    def serving(self):
        """Whether the run has sent a handle of its server and that process still runs."""
        return bool(self.handles) and not select.select(self.handles, [], [], 0)[0]

    def abandon(self):
        """What the kernel does if this process dies."""
        self.channel.close()

    def close(self):
        """Ends whatever is left. The caller has looked for leftovers before."""
        self.abandon()
        while self.handles:
            os.close(self.handles.pop())
        self.process.kill()  # Without effect if its end has been noticed.
        end(self.process)


def interrupt(title, command, env):
    """Ends two prepared runs. Returns None, or a message if one left something."""
    for ending in ("killed", "abandoned"):
        arguments = command("interrupted")
        if arguments is None:
            return title + ": NOT RUN, private namespaces are unavailable"
        child = Child(arguments, env)
        try:
            # Also the control for `leftovers`: there has to be something to end.
            if child.report(PATIENCE) != [READY] or not child.serving() or not remaining(child.process):
                return title + ": FAILED, the run to interrupt did not start"
            if ending == "killed":
                child.process.kill()
            else:
                child.abandon()
            left = leftovers(env[RUN], child.process)
        finally:
            child.close()
        if left:
            return f"{title}: FAILED, a run that was {ending} left {' and '.join(left)}"
    print(title + ": two interrupted runs, killed and abandoned, left nothing", flush=True)
    return None


def complete(title, command, env, required):
    """Does the real run; returns 0, its exit status or a message."""
    arguments = command()
    if arguments is None:
        return title + ": NOT RUN, private namespaces are unavailable"
    child = Child(arguments, env)
    try:
        status = child.process.wait()
        passed = child.report()
        left = leftovers(env[RUN], child.process)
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
    return 0


def supervise(title, command, env, required, verdict):
    """Runs the check and returns the parent's exit status or final message.

    `command` returns the command line for a child with the given mode, or None if
    there are no namespaces. `required` is None for an exploratory run, which goes
    through the same steps but never prints the verdict. The caller must have no other
    children, because they could not be told from what a run left. Whether this process
    adopts orphans is afterwards as before; without that there is no verdict either.
    """
    missing = lacking()
    if missing:
        return f"{title}: NOT RUN, processes cannot be owned here. This system lacks {', '.join(missing)}"
    if remaining():
        return title + ": NOT RUN, this process already has children of its own"
    env = {**env, RUN: secrets.token_hex(16)}
    before = adopting()
    try:
        adopt(True)
    except OSError:  # It was possible a moment ago.
        return title + ": NOT RUN, processes cannot be owned here. The kernel refused prctl(PR_SET_CHILD_SUBREAPER)"
    try:
        result = interrupt(title, command, env) or complete(title, command, env, required)
    except NotEnded as error:
        result = f"{title}: FAILED, {error}"
    finally:
        kept = restored(before)
    if not kept and not result:
        result = title + ": FAILED, the setting for orphaned processes could not be restored"
    if result == 0 and required is not None:
        print(verdict, flush=True)
    return result
