# SPDX-License-Identifier: Apache-2.0
"""Linux address-space regression; only the compiled probe is constrained."""
from pathlib import Path
import resource
import subprocess
import sys


def bound():
    resource.setrlimit(resource.RLIMIT_AS, (96000*1024,)*2)


def probe(binary, mode, calls, bounded=True):
    p = subprocess.run([binary, '--ownership', mode, str(calls)], text=True, capture_output=True,
                       preexec_fn=bound if bounded else None, timeout=120)
    lines = p.stdout.splitlines()
    completed = [s for s in lines if s.startswith('completed')]
    print(binary, mode, 'bounded' if bounded else 'RSS only', len(completed),
          [s for s in lines if s.startswith('VmRSS:')], p.stderr.strip(), flush=True)
    if p.returncode:
        p.check_returncode()
    assert completed == [f'completed {i}' for i in range(1, calls+1)]
    assert lines[-1] == 'reuse passed' and not p.stderr


if __name__ == '__main__' and sys.platform == 'linux':
    for folder in ('', 'benchmarks-minute-opt'):
        binary = Path('build/bin')/folder/'test_benchmarks_minute'
        for mode in ('valid', 'strategy', 'benchmark'):
            probe(binary, mode, 250)
