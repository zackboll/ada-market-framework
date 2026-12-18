# SPDX-License-Identifier: Apache-2.0
"""Linux, fresh process per measurement, no time gates. Run via Make."""
from pathlib import Path
from subprocess import check_output
from tempfile import TemporaryDirectory

from portfolio_minute_oracle import ROOT, START, UNIT, bar, replay


def run(f):
    binary = ROOT/'build/bin/performance-minute-opt/minute_portfolio_probe'
    print('minutes width stride mode capture_s analytics_s peak_KiB retained_B releases sessions equity_ticks')
    for n in (390, 9750, 100000):
        doc = replay.workload(n)
        times = [t for _, _, t in replay.schedule(doc)]
        keys = [replay.key('S'+str(i)) for i in range(10)]
        for stride in (1, 20, 'cancel'):
            if stride == 'cancel':
                # Slot 3 buys two shares and retains them. All opens and other
                # marks are flat, so equity alternates by two ticks after fill.
                rows = (bar(k, t, UNIT, UNIT + (i % 2 if k == keys[2] else 0))
                        for k in keys for i, t in enumerate(times))
            else:
                rows = (bar(k, t, UNIT+1, UNIT+(i % 15)) for k in keys for i, t in enumerate(times[::stride]))
            f.load(doc, replay.scope(START, START, times[-1], 120), keys, rows, memory=False)
            with f.path.open('a') as out:
                print('2.0', '7.75', '0', 0, 0, 0, 0, sep='\n', file=out)
            for mode in ('summary', 'detail'):
                fields = check_output([binary, f.db, f.path, mode], text=True, timeout=480).split()
                assert len(fields) == 7 and int(fields[4]) == n and int(fields[5]) == len(doc['sessions'])
                if mode == 'summary':
                    expected = fields[4:]
                else:
                    assert fields[4:] == expected
                print(n, len(keys), stride, mode, *fields, flush=True)


if __name__ == '__main__':
    with TemporaryDirectory() as directory:
        run(replay.Fixture(Path(directory)))
