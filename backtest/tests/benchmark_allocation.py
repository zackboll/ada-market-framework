#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Measure the full synthetic replay child process on Linux."""

import resource
import subprocess
from time import perf_counter

start = perf_counter()
subprocess.run(["./build/bin/allocation-opt/benchmark_allocation"], check=True)
print(f"elapsed={perf_counter() - start:.3f} s "
      f"peak_rss={resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss} KiB")