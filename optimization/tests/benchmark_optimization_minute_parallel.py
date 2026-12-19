# SPDX-License-Identifier: Apache-2.0
"""Linux fresh-process measurements; no time gates."""
from pathlib import Path
from subprocess import run as execute
from statistics import median
from tempfile import TemporaryDirectory
import sys

sys.path.insert(0, 'backtest/tests')
from portfolio_minute_oracle import ROOT, START, UNIT, bar, replay


def run(f):
    binary = ROOT/'build/bin/opt-minute-O2/minute_portfolio_probe'
    print('minutes width candidates stride mode requested admission_s preflight_s simulation_s hash_s summary_s '
          'wall_s rows/s summary_B capture_B peak_KiB effective startup_s shutdown_s slots/s speedup efficiency result')
    for n, width, count in [(7, 1, 4096), (390, 10, 128), (9750, 10, 32), (100000, 1, 16), (100000, 10, 10)]:
        doc = replay.workload(n)
        times = [t for _, _, t in replay.schedule(doc)]
        keys = [replay.key('S'+str(i)) for i in range(width)]
        for stride in (1, 20):
            rows = (bar(k, t, UNIT+1, UNIT+i % 15) for k in keys for i, t in enumerate(times[::stride]))
            f.load(doc, replay.scope(START, START, times[-1], 120), keys, rows, memory=False)
            with f.path.open('a') as out:
                print('2.0', '7.75', '0', 0, 0, 0, 0, sep='\n', file=out)
            identities = {}
            for mode in ('sweep', 'curve'):
                size = min(count, 1_000_000 // n) if mode == 'curve' else count
                for workers in [0, 1, 2, 4, 8, 16, 32]:
                    samples = []
                    effective = min(size, workers, 524288 // (width * n))
                    for _ in range(3):
                        result = execute([binary, f.db, f.path, mode, str(size), str(workers)],
                                         text=True, capture_output=True, timeout=300)
                        if workers and not effective:
                            assert result.returncode > 0 and 'parallel_capacity_per_candidate' in result.stderr, result
                            break
                        result.check_returncode()
                        fields = result.stdout.split()
                        assert len(fields) == 14 and int(fields[10]) == effective, fields
                        assert (int(fields[8]) > 0) == (mode == 'curve')
                        assert identities.setdefault(size, fields[-1]) == fields[-1]
                        samples.append(list(map(float, fields[:-1])))
                    if not samples:
                        print(n, width, size, stride, mode, workers, 'capacity rejected', flush=True)
                        continue
                    if workers == 0:
                        baseline = median(row[5] for row in samples)
                    for row in samples:
                        speed = baseline / row[5]
                        row.extend([size * width * n / row[5], speed, speed / max(1, effective)])
                    def describe(values):
                        return f'{median(values):.8g}[{min(values):.8g},{max(values):.8g}]'
                    print(n, width, size, stride, mode, workers, *map(describe, zip(*samples)),
                          identities[size], flush=True)


if __name__ == '__main__':
    with TemporaryDirectory() as directory:
        run(replay.Fixture(Path(directory)))
