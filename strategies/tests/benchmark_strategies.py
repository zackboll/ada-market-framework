#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0

import os
from pathlib import Path
import subprocess


PROBE = Path(__file__).resolve().parents[2] / 'build/bin/strategy-opt/benchmark_strategies'

for keys, days in [(10, 2609), (32, 4096)]:
    print(f'{keys} series × {days} sessions = {keys * days} observations', flush=True)
    for mode in ('replay_only', 'dispatch', 'indicators', 'decisions'):
        child = subprocess.Popen([PROBE, mode, str(keys), str(days)])
        _, status, usage = os.wait4(child.pid, 0)
        child.returncode = os.waitstatus_to_exitcode(status)
        if child.returncode:
            raise SystemExit(f'{mode} exited with {child.returncode}')
        print(f'process peak RSS: {usage.ru_maxrss} KiB', flush=True)
