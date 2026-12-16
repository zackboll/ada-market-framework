#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run twice per synthetic geometry, measuring child peak RSS independently."""
import resource
import subprocess
import sys

if len(sys.argv) > 1:
    first = subprocess.check_output(sys.argv[1:], text=True, timeout=300)
    second = subprocess.check_output(sys.argv[1:], text=True, timeout=300)
    assert [x.split()[-1] for x in first.splitlines()] == [x.split()[-1] for x in second.splitlines()]
    print(first.strip(), resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss, flush=True)
else:
    print("N T S retained cells pairs splits evaluations capture inference pairs_s cscv sort BY4096 total bytes id peak_KiB", flush=True)
    for sessions in (252, 1260):
        for n in (16, 64, 256):
            for blocks in (4, 6):
                for retain in (False, True):
                    subprocess.run([sys.executable, __file__, "./build/bin/test_overfitting", str(sessions),
                                    str(n), str(blocks), str(retain)], check=True)
        subprocess.run([sys.executable, __file__, "./build/bin/test_capture", str(sessions)], check=True)
