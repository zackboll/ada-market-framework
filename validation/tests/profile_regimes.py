#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Observe one child per synthetic Linux run so peak RSS is per case."""

import resource
import subprocess
import sys

if len(sys.argv) == 4:
    result = subprocess.check_output(sys.argv[1:], text=True, timeout=180)
    print(result.strip(), "peak_rss_kib=", resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss)
else:
    for sessions in (252, 1260):
        for candidates in (4, 64):
            subprocess.run([sys.executable, __file__, sys.argv[1], str(sessions), str(candidates)], check=True)
