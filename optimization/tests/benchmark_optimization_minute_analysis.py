# SPDX-License-Identifier: Apache-2.0
"""Repeat the checked O2 intraday analysis benchmark in fresh processes.

usage: benchmark_optimization_minute_analysis.py [--runs R]

Runs build/bin/minute-analysis-O2/benchmark_optimization_minute_analysis for
64, 256, 1024 and 4096 FABRICATED candidates and the conflict (every row on
the frontier), identical (every tuple ties) and mixed patterns, R >= 3
fresh processes each (default 3). Prints median [min, max] per metric. No
timing threshold is applied: the numbers describe this machine only.
"""
from statistics import median
import re
import subprocess
import sys

BINARY = 'build/bin/minute-analysis-O2/benchmark_optimization_minute_analysis'
SIZES = [64, 256, 1024, 4096]
PATTERNS = ['conflict', 'identical', 'mixed']
METRICS = ['projection_s', 'filter_s', 'rank1_s', 'rankk_s', 'pareto_s', 'neighborhoods_s', 'axis_slices_s',
           'rectangle_s', 'assessment_bytes', 'selection_bytes', 'cell_bytes', 'peak_rss_kib']


def run(size, pattern):
    out = subprocess.run([BINARY, str(size), pattern], check=True, capture_output=True, text=True,
                         timeout=600).stdout
    # Ada 'Image values carry a leading space; peak RSS is followed by "kB".
    fields = dict(re.findall(r'(\w+)=\s*(\S+)', out))
    return {k: float(fields[k]) for k in METRICS}, int(fields['frontier'])


def main():
    runs = int(sys.argv[sys.argv.index('--runs') + 1]) if '--runs' in sys.argv else 3
    assert runs >= 3, 'at least three fresh processes per configuration'
    print('| N | pattern | frontier | ' + ' | '.join(METRICS) + ' |')
    print('|' + '---|' * (len(METRICS) + 3))
    for size in SIZES:
        for pattern in PATTERNS:
            samples = [run(size, pattern) for _ in range(runs)]
            fronts = {f for _, f in samples}
            assert len(fronts) == 1, 'nondeterministic frontier'
            cells = []
            for metric in METRICS:
                values = [s[metric] for s, _ in samples]
                if metric.endswith('_s'):
                    cells.append(f'{median(values):.6f} [{min(values):.6f}, {max(values):.6f}]')
                elif metric == 'peak_rss_kib':
                    cells.append(f'{median(values):,.0f} [{min(values):,.0f}, {max(values):,.0f}]')
                else:
                    assert len(set(values)) == 1, metric
                    cells.append(f'{values[0]:,.0f}')
            print(f'| {size:,} | {pattern} | {fronts.pop():,} | ' + ' | '.join(cells) + ' |', flush=True)


if __name__ == '__main__':
    main()
