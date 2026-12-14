#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Bounded Linux synthetic continuous-capital workload; no timing threshold."""

import re
import resource
import subprocess
import sys
import time
from pathlib import Path


binary = Path(sys.argv[1]).resolve()
identities = []
if len(sys.argv) == 3:
    # Each helper has one child, so RUSAGE_CHILDREN describes that run alone.
    mode = sys.argv[2]
    started = time.monotonic()
    run = subprocess.run([str(binary), f"--{mode}"], timeout=120, capture_output=True, text=True, check=True)
    print(run.stdout, end="")
    print(f"peak_rss_kib={resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss} wall_s={time.monotonic() - started:.3f}")
else:
    for mode in ("sequential", "parallel"):
        run = subprocess.run([sys.executable, __file__, str(binary), mode],
                             timeout=125, capture_output=True, text=True, check=True)
        print(f"Synthetic continuous training: {mode}")
        print(run.stdout, end="")
        identities.append(re.findall(r"^(?:trace|identity)=([0-9a-f]{64})$", run.stdout, re.MULTILINE))
    if len(identities[0]) != 2 or identities[0] != identities[1]:
        raise SystemExit("continuous sequential and parallel identities did not match")
    print("Continuous trace and selection/run identities match across training policies.")