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
    fixed_trace = None
    for mode in (('fills', 'portfolio', 'account') if portfolio else ('runner', 'flat', 'fills')):
        print(mode, flush=True)
        child = subprocess.Popen([PROBE, str(keys), str(days), mode], stdout=subprocess.PIPE, text=True)
        with child.stdout:
            output = child.stdout.read()
        _, status, usage = os.wait4(child.pid, 0)
        child.returncode = os.waitstatus_to_exitcode(status)
        print(output, end='', flush=True)
        if child.returncode:
            raise SystemExit(f'{mode} exited with {child.returncode}')
        print(f'process peak RSS: {usage.ru_maxrss} KiB', flush=True)
        if mode in ('portfolio', 'account'):
            trace, = (line for line in output.splitlines() if line.startswith('fills=') and 'sha256=' in line)
            if mode == 'portfolio':
                fixed_trace = trace
            elif trace != fixed_trace:
                raise SystemExit('fixed and account strategies with equal targets produced different traces')