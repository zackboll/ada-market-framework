#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Measure the bounded synthetic run; ru_maxrss is KiB on Linux."""

import resource
import subprocess
import sys
from time import monotonic


started = monotonic()
subprocess.run([sys.argv[1], '--measure'], check=True, timeout=120)
print(f'peak RSS {resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss} KiB; '
      f'process elapsed {monotonic() - started:.3f} s')