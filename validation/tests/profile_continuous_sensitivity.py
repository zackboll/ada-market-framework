#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Measure each synthetic workload in its own Linux RSS observer."""

from pathlib import Path
import re
import resource
import subprocess
import sys


binary = Path(sys.argv[1]).resolve()

if len(sys.argv) == 5:
    run = subprocess.run([binary, *sys.argv[2:]], check=True, capture_output=True, text=True, timeout=120)
    print(run.stdout, end="")
    print(f"peak_rss_kib={resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss}")
else:
    for sessions in (252, 1260):
        baseline = None
        for scenarios in (1, 4, 36):
            experiment = None
            for policy in ("seq", "par"):
                run = subprocess.run([sys.executable, __file__, binary, str(sessions), str(scenarios), policy],
                                     check=True, capture_output=True, text=True, timeout=130)
                print(f"policy={policy}\n{run.stdout}", end="", flush=True)
                current_base, current_experiment = re.findall(r"(?:baseline|experiment)=([0-9a-f]{64})", run.stdout)
                if baseline not in (None, current_base) or experiment not in (None, current_experiment):
                    raise SystemExit("continuous sensitivity: baseline or deterministic experiment identity changed")
                baseline, experiment = current_base, current_experiment