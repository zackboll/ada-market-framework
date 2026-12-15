#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Independent rational return, pairwise variance and ledger oracles."""

from collections import defaultdict
from decimal import Decimal
from fractions import Fraction as F
from itertools import combinations
import subprocess
import sys


def labels(prices):
    for i in range(len(prices)):
        def prior(lag):
            if i <= lag:
                return "INSUFFICIENT_HISTORY"
            sample = prices[i-lag-1:i]
            if not all(sample):
                return "MISSING_BAR"
            return [F(b, a) - 1 for a, b in zip(sample, sample[1:])]

        one, two = prior(1), prior(2)
        trend = one[0] if isinstance(one, list) else one
        if isinstance(two, str):
            yield "UNKNOWN", trend, two
            continue
        # Sum of squared pair distances / n(n-1) is sample variance.
        var = sum((x-y)**2 for x, y in combinations(two, 2)) / 2
        name = "RISING" if trend >= F(1, 10) else "FALLING" if trend <= -F(1, 10) else "SIDEWAYS"
        yield name, trend, var


def classify(row, threshold):
    name, change, variance = row
    if name == "UNKNOWN":
        return name, change, variance
    return (name + ("_HIGH" if variance >= threshold**2 else "_LOW"), change,
            (Decimal(variance.numerator) / variance.denominator).sqrt())


def lines(executable):
    return subprocess.check_output([executable], text=True, timeout=60).splitlines()


sample = [100, 110, 99, 99, 99, 0, 110, 110, 121, 121, 140, 160, 100]
actual = lines(sys.argv[1])
assert len(actual) == len(sample)
for index, (line, expected) in enumerate(zip(actual, labels(sample)), 1):
    prefix, n, label, trend, sigma = line.split()
    name, move, vol = classify(expected, F(1, 10))
    assert (prefix, int(n), label) == ("Synthetic", index, name), line
    for text, value in ((trend, move), (sigma, vol)):
        if isinstance(value, str):
            assert text == value, line
        else:
            assert abs(F(text) - F(value)) < F(1, 10**14), line

proxy = [100, 100, 100, 110, 121, 121, 110, 0, 100, 100, 100, 90, 81, 100, 120, 120]
active = [10, 10, 10, 10, 10, 10, 8, 5, 4, None, 12, 14, 12, 9, 8, 13]
rankings = [sorted(range(1, 4), key=lambda shares: shares * (10 - active[i])) for i in (3, 7, 11)]
winners = [r[0] for r in rankings]
assert winners == [1, 1, 3] and len(set(rankings[1][:2]) & set(rankings[2][:2])) == 1
out = lines(sys.argv[2])
assert out[0].startswith("Synthetic training: " + " ".join(map(str, winners)) + ";")
expected = defaultdict(lambda: [0, 0, 0])
for side, (picks, fee) in enumerate(((winners, 0), ([2]*3, 0), (winners, 1))):
    cash, equity, held = 100, 100, 0
    for i, row in enumerate(list(labels(proxy))[4:], 4):
        name = classify(row, F(1, 20))[0]
        target = held if i % 4 == 0 else picks[i//4-1]
        if active[i] is not None:
            cash -= (target-held)*10 + (target != held)*fee
            held = target
            mark = active[i]
        after = cash + mark*held
        expected[name][side] += after-equity
        equity = after
    assert sum(bucket[side] for bucket in expected.values()) == equity-100
observed = {row.split()[0]: list(map(F, row.split(maxsplit=1)[1].split(" / "))) for row in out[2:-1]}
assert observed == expected, (observed, expected)
print("Synthetic Fraction/Decimal clock, rankings and three exact contribution columns passed")
