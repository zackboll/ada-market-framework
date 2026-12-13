#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Measure analysis of fabricated summaries, without backtest simulation."""

import argparse
from pathlib import Path
import re
from statistics import median
import subprocess


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--repeats", type=int, default=5)
args = parser.parse_args()
if args.repeats < 2:
    parser.error("--repeats must be at least 2")
root = Path(__file__).resolve().parents[2]
binary = root / "build/bin/optimization-analysis-opt/benchmark_optimization_analysis"

print("Fabricated summaries; import and simulation excluded from measured intervals.")
print("Pareto: every pair visits all 17 objectives; all rows on the frontier.")
for size in (192, 1024, 4096):
    samples = []
    for _ in range(args.repeats):
        run = subprocess.run([binary, str(size)], capture_output=True, text=True, check=True, timeout=120)
        if run.stderr:
            raise RuntimeError(run.stderr)
        samples.append(dict(re.findall(r"(\w+)=\s*(\S+)", run.stdout)))
    print(f"candidates={size} processes={len(samples)} unordered_pairs={size * (size - 1) // 2}")
    for key in samples[0]:
        if key.endswith("_s"):
            values = [float(row[key]) for row in samples]
            print(f"  {key}: {median(values):.9f} [{min(values):.9f}, {max(values):.9f}]")
        elif key == "peak_rss_kib":
            values = [int(row[key]) for row in samples]
            print(f"  {key}: {median(values)} [{min(values)}, {max(values)}]")
        else:
            assert all(row[key] == samples[0][key] for row in samples)
            print(f"  {key}: {samples[0][key]}")
