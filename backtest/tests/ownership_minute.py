# SPDX-License-Identifier: Apache-2.0
"""Linux address-space regression; only the compiled probe is constrained."""
from pathlib import Path
import subprocess
import sys


def bound():
    import resource
    resource.setrlimit(resource.RLIMIT_AS, (96000*1024,)*2)


def probe(binary, mode, calls, *, mutant=False):
    p = subprocess.run([binary, '--ownership', mode, str(calls)], text=True, capture_output=True,
                       preexec_fn=bound, timeout=120)
    lines = p.stdout.splitlines()
    completed = [s for s in lines if s.startswith('completed')]
    print(binary, mode, 'bounded', len(completed),
          [s for s in lines if s.startswith('VmRSS:')], p.stderr.strip(), flush=True)
    if mutant:
        if (p.returncode <= 0 or not 5 <= len(completed) < calls or
                p.stderr.strip() != 'raised STORAGE_ERROR : System.Memory.Alloc: heap exhausted'):
            raise RuntimeError('expected aggregate leak, got', p.returncode, p.stderr)
        return
    p.check_returncode()
    assert completed == [f'completed {i}' for i in range(1, calls+1)]
    assert lines[-1] == 'reuse passed' and not p.stderr
    return lines


if __name__ == '__main__' and sys.platform == 'linux':
    for folder in ('', 'benchmarks-minute-opt'):
        binary = Path('build/bin')/folder/'test_benchmarks_minute'
        for mode in ('valid', 'strategy', 'benchmark'):
            probe(binary, mode, 250)
        probe(binary, 'benchmark', 400)
