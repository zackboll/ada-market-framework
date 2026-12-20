# SPDX-License-Identifier: Apache-2.0
"""Independent integer ledger for the invented trading days. No Ada imports."""
from pathlib import Path
import subprocess
import sys

UNIT = 10**8


def training():
    # A decision at label t becomes known at t+1, *after* that opening.
    opens = {30: 10, 31: 1, 32: 11, 34: 10, 35: 9}
    rows = []
    for ordinal, (shares, signal) in enumerate(
            ((n, t) for n in (3, 6, 10) for t in (30, 31)), 1):
        if (shares, signal) == (3, 31):
            continue
        refused = 0
        for minute, price in opens.items():
            if minute <= signal + 1:
                continue
            cost = shares * price + 1
            if cost <= 100:
                rows.append((ordinal, (100 - cost + shares * 13) * UNIT, refused))
                break
            refused += 1
    return rows


def allocation(b_first):
    # $10 reserve, two $1 fees, 60% per-name cap. Allocate at $11/$20,
    # floor each to a share quantum, settle at $10/$20 and mark $13/$22.
    a = (28 if b_first else 60) * UNIT // 11
    b = (60 if b_first else 28) * UNIT // 20
    return 98 * UNIT + 3 * a + 2 * b


def check(program):
    output = subprocess.run([program, 'benchmark'], timeout=90, check=True,
                            text=True, capture_output=True).stdout.splitlines()
    observed = [tuple(map(int, row.split())) for row in output]
    rows = training()
    best = min(rows, key=lambda row: (-row[1], row[2], row[0]))[0]
    shares = (3, 6, 10)[(best - 1) // 2]
    # Retrospective only: all admitted signals can settle at $9. Do not
    # feed these rankings to the validator or dispatch alternate tests.
    alternatives = {n: 100 - (9 * n + 1) + 8 * n for n in (3, 6, 10)}
    if max(alternatives, key=alternatives.get) != 3 or alternatives[3] != 96 or alternatives[shares] != 89:
        raise AssertionError((alternatives, shares))
    marks = [8, 12] + [1 + i % 30 for i in range(3, 201)]
    expected = rows + [(allocation(True), allocation(False))]
    expected += [(price, (99 + shares * (price - 9)) * UNIT) for price in marks]
    if observed != expected:
        raise AssertionError((observed[:10], expected[:10], len(observed)))
    print('Case A/B and 200 chronological perturbations passed')


if __name__ == '__main__':
    check(Path(sys.argv[1]).resolve())
