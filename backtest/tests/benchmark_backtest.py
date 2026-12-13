#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0

import os
from pathlib import Path
import subprocess
import sys


portfolio = sys.argv[1:] == ['--portfolio']
profile = 'portfolio-opt' if portfolio else 'backtest-opt'
PROBE = Path(__file__).resolve().parents[2] / f'build/bin/{profile}/benchmark_backtest'

for keys, days in [(10, 2520), (32, 4096)]:
    print(f'{keys} series × {days} sessions = {keys * days} observations', flush=True)
    for mode in (('fills', 'portfolio') if portfolio else ('runner', 'flat', 'fills')):
        print(mode, flush=True)
        child = subprocess.Popen([PROBE, str(keys), str(days), mode])
        _, status, usage = os.wait4(child.pid, 0)
        child.returncode = os.waitstatus_to_exitcode(status)
        if child.returncode:
            raise SystemExit(f'{mode} exited with {child.returncode}')
        print(f'process peak RSS: {usage.ru_maxrss} KiB', flush=True)