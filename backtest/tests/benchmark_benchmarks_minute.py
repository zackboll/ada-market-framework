# SPDX-License-Identifier: Apache-2.0
"""Linux, fresh process per measurement, no time gates. Run via Make."""
from pathlib import Path
from subprocess import check_output
from tempfile import TemporaryDirectory

from portfolio_minute_oracle import ROOT, START, UNIT, bar, replay


def run(f):
    binary = ROOT/'build/bin/benchmarks-minute-opt/minute_portfolio_probe'
    print('minutes width stride input_s admission_s passive_s pairs_s analytics_s identity_s bytes peak_KiB evaluations days')
    for n in (390, 9750, 100000):
        doc = replay.workload(n)
        times = [t for _, _, t in replay.schedule(doc)]
        for width in (1, 10):
            keys = [replay.key('S'+str(i)) for i in range(width)]
            for stride in (1, 20, 'cancel'):
                if stride == 'cancel':
                    # Constant openings, alternating one-tick closes on the passive key.
                    rows = (bar(k, t, UNIT, UNIT + (i % 2 if k == keys[0] else 0))
                            for k in keys for i, t in enumerate(times))
                else:
                    rows = (bar(k, t, UNIT+1, UNIT+(i % 15)) for k in keys for i, t in enumerate(times[::stride]))
                f.load(doc, replay.scope(START, START, times[-1], 120), keys, rows, memory=False)
                with f.path.open('a') as out:
                    print('2.0', '7.75', '0', 0, 0, 0, 0, sep='\n', file=out)
                fields = check_output([binary, f.db, f.path, 'relative'], text=True, timeout=480).split()
                assert len(fields) == 10 and int(fields[-2]) == n and int(fields[-1]) == len(doc['sessions'])
                print(n, width, stride, *fields, flush=True)


if __name__ == '__main__':
    with TemporaryDirectory() as directory:
        run(replay.Fixture(Path(directory)))
