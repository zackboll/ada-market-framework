# SPDX-License-Identifier: Apache-2.0
"""Linux fresh-process measurements; no time gates."""
from pathlib import Path
from subprocess import check_output
from tempfile import TemporaryDirectory
import sys

sys.path.insert(0, 'backtest/tests')
from portfolio_minute_oracle import ROOT, START, UNIT, bar, replay


def run(f):
    binary = ROOT/'build/bin/opt-minute-O2/minute_portfolio_probe'
    print('minutes width candidates stride mode admission_s preflight_s simulation_s hash_s summary_s '
          'total_s rows/s summary_B capture_B peak_KiB result')
    row_bytes = None
    for n, width, count in [(7, 1, 4096), (390, 10, 10), (9750, 10, 10), (100000, 10, 10)]:
        doc = replay.workload(n)
        times = [t for _, _, t in replay.schedule(doc)]
        keys = [replay.key('S'+str(i)) for i in range(width)]
        for stride in (1, 20):
            rows = (bar(k, t, UNIT+1, UNIT+i % 15) for k in keys for i, t in enumerate(times[::stride]))
            f.load(doc, replay.scope(START, START, times[-1], 120), keys, rows, memory=False)
            with f.path.open('a') as out:
                print('2.0', '7.75', '0', 0, 0, 0, 0, sep='\n', file=out)
            for mode in ('sweep', 'curve'):
                fields = check_output([binary, f.db, f.path, mode, str(count)], text=True).split()
                assert len(fields) == 11, fields
                row_bytes = row_bytes or int(fields[7]) // count
                assert int(fields[7]) == count * row_bytes
                if mode == 'sweep':
                    expected = fields[-1]
                    assert int(fields[8]) == 0
                else:
                    assert fields[-1] == expected and int(fields[8]) > 0
                print(n, width, count, stride, mode, *fields, flush=True)


if __name__ == '__main__':
    with TemporaryDirectory() as directory:
        run(replay.Fixture(Path(directory)))
