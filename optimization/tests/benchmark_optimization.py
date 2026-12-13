#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run each checked benchmark in its own process (Linux VmHWM in KiB)."""

from pathlib import Path
import subprocess


binary = Path(__file__).resolve().parents[2] / "build/bin/optimization-opt/benchmark_optimization"
for case in ("192", "1024", "max-replay"):
    print(f"case={case}", flush=True)
    subprocess.run([binary, case], check=True, timeout=120)