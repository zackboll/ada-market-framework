# SPDX-License-Identifier: Apache-2.0
"""Run from the root with make benchmark-allocation-minute. Linux, no speed gate."""
from pathlib import Path
import subprocess
import tempfile

from portfolio_minute_oracle import ROOT, START, UNIT, bar, replay


def run(f):
    binary = ROOT/'build/bin/allocation-minute-opt/minute_portfolio_probe'
    print('minutes width stride mode sample capture construct inline saved allocation ideal simulation encode '
          'events points fills refusals bytes KiB payload financial')
    for n, width in [(390, 1), (1950, 1), (9750, 1), (100000, 1), (100000, 10), (31250, 32)]:
        doc = replay.workload(n)
        times = [t for _, _, t in replay.schedule(doc)]
        keys = [replay.key('S'+str(i)) for i in range(width)]
        for stride in ([1, 20] if n >= 31250 else [1]):
            rows = (bar(k, t, UNIT+1) for k in keys for t in times[::stride])
            scope = replay.scope(START, START, times[-1], 604800 if stride > 1 else 120)
            f.load(doc, scope, keys, rows, memory=False)
            with f.path.open('a') as out:
                print('2.0', '1.75', '0', 0, 0, 0, 0, sep='\n', file=out)
            identities = {}
            for mode in ('bench', 'feedback', 'assess', 'plan', 'mixed', 'keep'):
                for sample in (1, 2):
                    fields = subprocess.check_output([binary, f.db, f.path, mode], text=True, timeout=480).split()
                    if mode in ('bench', 'feedback'):
                        fields[1:1] = ['0', '0', '0', '-']
                    assert len(fields) == 16 and int(fields[9]) == n, fields
                    assert int(fields[3]) == (n if mode == 'keep' else 0)
                    key = (fields[4], fields[-1])
                    assert identities.setdefault(mode, key) == key
                    if mode in ('feedback', 'assess'):
                        assert identities['bench'][1] == key[1]
                    if mode == 'keep':
                        assert identities['plan'] == key
                    print(n, width, stride, mode, sample, *fields, flush=True)


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as directory:
        run(replay.Fixture(Path(directory)))
