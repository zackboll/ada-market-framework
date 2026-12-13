#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run synthetic, identity-checked benchmark cases in separate Linux processes."""

import argparse
from pathlib import Path
import re
from statistics import median
import subprocess


ROOT = Path(__file__).resolve().parents[2]
BINARY = ROOT / "build/bin/optimization-opt/benchmark_optimization"
KNOWN = {
    "192": "2868c33ac327df245316077c759e7cf714aaaafc4c18d7a357126ff3b323634b",
    "1024": "e3c58f73b99239bd87d9c94afc0ec3a82f608e31da68050753faca55d19c671e",
    "max-replay": "06373db90a3967b2039e9163bae5a09c91b064cca00053413e6ced5d25de6b82",
}
SEQUENTIAL_BASELINE = tuple(KNOWN)
KNOWN.update({
    "4096": "d741a9180111320c126ac883082b85106daa52f75bfbaf5194cb1cf3a90adabb",
    "max-replay-8": "2f0ede91ca8eb5d23cb9e37f42bff75a375897e4bea3d9b91111bdc965c466d5",
})
CASES = tuple(KNOWN)
WORKERS = (0, 1, 2, 4, 8, 16, 32)


def measure(case, workers):
    command = [BINARY, case, *([str(workers)] if workers else [])]
    result = subprocess.run(command, check=True, capture_output=True, text=True, timeout=120)
    if result.stderr:
        raise RuntimeError(result.stderr)
    values = dict(re.findall(r"(\w+)=\s*(\S+)", result.stdout))
    expected = KNOWN.get(case)
    if expected is not None and values["identity"] != expected:
        raise ValueError(f"{case}: expected {expected}, obtained {values['identity']}")
    cost = int(values["slots"]) * int(values["releases"])
    effective = min(workers, int(values["candidates"]), 524_288 // cost) if workers else 1
    if int(values["effective_workers"]) != effective or int(values["requested_workers"]) != workers:
        raise ValueError(f"{case}: unexpected worker counts: {values}")
    return result.stdout, values


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--parallel", action="store_true")
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--case", action="append", choices=CASES)
    args = parser.parse_args()
    if args.repeats < 2:
        parser.error("--repeats must be at least 2")
    if not args.parallel:
        for case in args.case or SEQUENTIAL_BASELINE:
            print(f"case={case}\n{measure(case, 0)[0]}", end="", flush=True)
        return

    for case in args.case or CASES:
        # Alternate requested-worker order to reduce systematic warm-up/load bias.
        groups = {workers: [] for workers in WORKERS}
        for repetition in range(args.repeats):
            for workers in WORKERS if repetition % 2 == 0 else reversed(WORKERS):
                groups[workers].append(measure(case, workers)[1])
        reference = groups[0][0]
        identity = reference["identity"]
        baseline = median(float(row["wall_s"]) for row in groups[0])
        print(f"case={case} shape={reference['slots']}x{reference['releases']} candidates={reference['candidates']} "
              f"repeats={args.repeats} identity={identity}", flush=True)
        print("requested effective wall_s[min,max] candidates/s speedup efficiency peak_RSS_KiB "
              "median_preflight/startup/shutdown/simulation/hash/summary_s", flush=True)
        for workers, rows in groups.items():
            if any(row["identity"] != identity for row in rows):
                raise ValueError(f"{case}: identity mismatch at {workers} requested workers")
            effective = int(rows[0]["effective_workers"])
            walls = [float(row["wall_s"]) for row in rows]
            wall = median(walls)
            speedup = baseline / wall
            phases = ("preflight_s", "startup_s", "shutdown_s", "simulation_s", "trace_encode_and_hash_s", "summary_s")
            timings = "/".join(f"{median(float(row[phase]) for row in rows):.6f}" for phase in phases)
            rss = max(int(row["peak_rss"]) for row in rows)
            print(f"{workers or 'seq':>9} {effective:>9} {wall:.6f}[{min(walls):.6f},{max(walls):.6f}] "
                  f"{int(reference['candidates']) / wall:.2f} {speedup:.3f} {speedup / effective:.3f} {rss} {timings}",
                  flush=True)


if __name__ == "__main__":
    main()