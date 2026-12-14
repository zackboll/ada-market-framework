# SPDX-License-Identifier: Apache-2.0
"""Measure independent processes and verify training work and identity reuse."""

from pathlib import Path
import resource
import subprocess
import sys


exe = Path("build/bin/sensitivity-opt/example_sensitivity").resolve()
if len(sys.argv) == 2:
    run = subprocess.run([exe, sys.argv[1]], check=True, capture_output=True, text=True, timeout=120)
    print(run.stdout, end="")
    # Each helper process has exactly one measured child, so its high-water
    # mark cannot include a previous benchmark mode (Linux reports KiB).
    print(f"peak_RSS_KiB={resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss}")
    sys.exit(0)

results = []
for mode in ("baseline", "sequential", "parallel"):
    run = subprocess.run([sys.executable, "-B", __file__, f"--{mode}"],
                         check=True, capture_output=True, text=True, timeout=130)
    values = {key: value.strip() for key, value in (line.split("=", 1) for line in run.stdout.splitlines())}
    total = int(values["training"]) + int(values["stress"]) + int(values["folds"])
    throughput = total / float(values["total_seconds"])
    print(mode, *(f"{key}={value}" for key, value in values.items()), f"evaluations_per_second={throughput:.2f}")
    results.append(values)

solo, serial, parallel = results
assert solo["stress"] == "0" and serial["stress"] == parallel["stress"] != "0"
assert solo["training"] == serial["training"] == parallel["training"]
assert solo["baseline"] == serial["baseline"] == parallel["baseline"]
assert serial["result"] == parallel["result"]