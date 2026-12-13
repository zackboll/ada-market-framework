# SPDX-License-Identifier: Apache-2.0
"""Measure each strategy in a separate process, on identical invented inputs."""
import os
from pathlib import Path
import subprocess
import tempfile
import time

from test_research import AUDIT, ROOT, STRATEGIES, fixture, make_db, set_kind, write_private


def measure(path):
    binary = ROOT / 'build/bin/research-opt/benchmark_research'
    output = subprocess.check_output([binary, path], stderr=subprocess.STDOUT, timeout=60,
                                     env=dict(os.environ, LD_PRELOAD=str(AUDIT)), text=True)
    return dict(line.split() for line in output.splitlines())


for count, sessions in ((10, 2520), (32, 4096)):
    with tempfile.TemporaryDirectory(prefix='invented-research-bench-') as temp:
        root = Path(temp)
        before = time.monotonic()
        cfg, _, rows = fixture(root, count, sessions, warm=50)
        make_db(Path(cfg['database']), rows)
        cfg['starting_capital'] = '10000.00000000'
        del rows
        print(f'{count} x {sessions}, synthetic fixture setup {(time.monotonic() - before)*1000:.1f} ms', flush=True)
        for kind in STRATEGIES:
            set_kind(cfg, kind, dict(fast_period=20, slow_period=50, target_shares='1.25000000') if kind == 'dual_sma'
                     else dict(period=14, entry_threshold=30, exit_threshold=70, target_shares='1.25000000') if kind == 'rsi' else None)
            print(kind, measure(write_private(root / 'benchmark.json', cfg)), flush=True)