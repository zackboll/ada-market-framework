#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Measure the bounded demonstration with Linux child peak RSS."""

from pathlib import Path
import resource
import subprocess
import time


root = Path(__file__).resolve().parents[2]
started = time.monotonic()
subprocess.run([root / "build/bin/validation-opt/example_validation", "--benchmark"],
               cwd=root, check=True, timeout=120)
print(f"wall={time.monotonic() - started:.3f} s peak_rss={resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss} KiB")
