# SPDX-License-Identifier: Apache-2.0
"""Systems that lack something, for the offline tests.

The real checks refuse a system that lacks what they need. The tests of that refusal, and
of everything that does not depend on it, must give the same answer on every machine. So
they set what is there instead of assuming it. No real check uses this module.
"""

import contextlib
import fcntl
import os
from pathlib import Path
import sys
import sysconfig

ABSENT = object()
REQUESTS = {"prctl(PR_SET_CHILD_SUBREAPER)": 36, "prctl(PR_GET_CHILD_SUBREAPER)": 37}
# The kernel's own numbers, the same on every architecture. A build of Python omits the
# names if its C library's headers did, although the kernel seals all the same.
SEALS = {
    os: {"MFD_CLOEXEC": 0x1, "MFD_ALLOW_SEALING": 0x2},
    fcntl: {"F_ADD_SEALS": 1033, "F_GET_SEALS": 1034, "F_SEAL_SEAL": 0x1, "F_SEAL_SHRINK": 0x2,
            "F_SEAL_GROW": 0x4, "F_SEAL_WRITE": 0x8},
}

# Runs at the start of the Python that `python` makes.
HIDE = r'''
import importlib, os, re, sys
def refuse(event, arguments):
    if event == "open" and re.fullmatch(r"/proc/[^/]+/task/\d+/children", str(arguments[0])):
        raise FileNotFoundError(2, "hidden", arguments[0])
def status(path, *arguments, real=os.stat, **options):
    refuse("open", (path,))
    return real(path, *arguments, **options)
for module, numbers in SEALS.items():
    for name, number in numbers.items():
        vars(importlib.import_module(module)).setdefault(name, number)
denied = {REQUESTS[name] for name in MISSING if name in REQUESTS}
if denied:  # The C library's prctl fails for these requests, as under a filter.
    import ctypes
    class Library(ctypes.CDLL):
        def __getattr__(self, name):
            real = self[name]  # Unlike the original, this does not keep it as an attribute.
            def prctl(option, *arguments):
                if option not in denied:
                    return real(option, *arguments)
                ctypes.set_errno(1)  # EPERM
                return -1
            return prctl if name == "prctl" else real
    ctypes.CDLL = Library
for name in MISSING:
    if name.startswith("/proc/"):
        os.stat = status
        sys.addaudithook(refuse)
    elif name not in REQUESTS:
        module, _, name = name.partition(".")
        vars(importlib.import_module(module)).pop(name, None)
os.defpath = PATH
'''


@contextlib.contextmanager
def changed(module, **values):
    """Sets names of a module, or removes those that are ABSENT, and restores them."""
    def put(values):
        for name, value in values.items():
            if value is not ABSENT:
                setattr(module, name, value)
            elif hasattr(module, name):
                delattr(module, name)
    before = {name: getattr(module, name, ABSENT) for name in values}
    try:
        put(values)
        yield
    finally:
        put(before)


def name_seals():
    """Adds the names for sealing that this build lacks, for the rest of the process. What
    is sealed with them is really sealed."""
    for module, numbers in SEALS.items():
        for name, number in numbers.items():
            if not hasattr(module, name):
                setattr(module, name, number)


@contextlib.contextmanager
def seals_named():
    """Does the same for a while."""
    with contextlib.ExitStack() as stack:
        for module, numbers in SEALS.items():
            stack.enter_context(changed(module, **{name: getattr(module, name, ABSENT) for name in numbers}))
        name_seals()
        yield


def python(directory, missing, path):
    """Makes a Python that lacks what `missing` names, written as the checks print it, and
    finds programs in `path`. It has all other names for sealing. Returns its executable.
    Every Python that is started through `sys.executable` is the same, whatever its
    environment. Made by such a Python, the new one lacks the same, except for the seals."""
    seals = {module.__name__: numbers for module, numbers in SEALS.items()}
    supplied = {f"{module}.{name}" for module, names in seals.items() for name in names}
    missing = (*missing, *(name for name in getattr(sys.modules.get("hide"), "MISSING", ()) if name not in supplied))
    base = Path(sys._base_executable)
    executable = Path(directory, "bin", "python")
    packages = Path(sysconfig.get_path("purelib", "venv", {"base": directory, "platbase": directory}))
    executable.parent.mkdir(parents=True)
    packages.mkdir(parents=True)
    executable.symlink_to(base)
    Path(directory, "pyvenv.cfg").write_text(f"home = {base.parent}\n")
    (packages / "hide.py").write_text(
        f"MISSING, PATH, SEALS, REQUESTS = {missing!r}, {path!r}, {seals!r}, {REQUESTS!r}\n{HIDE}")
    (packages / "hide.pth").write_text("import hide\n")
    return executable
