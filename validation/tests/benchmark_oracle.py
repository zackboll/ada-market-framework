#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Independent rational and 70-digit Decimal qualification of emitted ratios."""

from decimal import Decimal, ROUND_HALF_EVEN, localcontext
from fractions import Fraction
import subprocess
import sys


def dec(x):
    x = Fraction(x)
    return Decimal(x.numerator) / Decimal(x.denominator)


def expected():
    s_equity = [100, 106, 104, 112, 111, 113]
    b_equity = [100, 110, 99, 121, 114, 120]
    s = [Fraction(y - x, x) for x, y in zip(s_equity, s_equity[1:])]
    b = [Fraction(y - x, x) for x, y in zip(b_equity, b_equity[1:])]
    a = [x - y for x, y in zip(s, b)]

    def mean(x):
        return sum(x) / len(x)

    def covariance(x, y):
        return sum((u - mean(x)) * (v - mean(y)) for u, v in zip(x, y)) / (len(x) - 1)

    def capture(sign):
        subset = [(x, y) for x, y in zip(s, b) if sign * y > 0]
        return sum(x for x, _ in subset) / sum(y for _, y in subset)

    beta = covariance(s, b) / covariance(b, b)
    rw = [Fraction(x, y) for x, y in zip(s_equity, b_equity)]
    losses = [1 - value / max(rw[:i + 1]) for i, value in enumerate(rw)]
    assert losses.index(max(losses)) == 3 and rw.index(max(rw[:4])) == 2
    sc = dec(Fraction(113, 100)) ** (Decimal(365) / 4) - 1
    bc = dec(Fraction(120, 100)) ** (Decimal(365) / 4) - 1
    result = dict(zip(
        ('strategy-total', 'benchmark-total', 'excess', 'terminal', 'relative', 'strategy-cagr', 'benchmark-cagr',
         'cagr-difference', 'strategy-mean', 'benchmark-mean', 'active-mean', 'strategy-variance', 'benchmark-variance',
         'active-variance', 'covariance', 'beta', 'alpha', 'upside', 'downside', 'drawdown', 'current-drawdown'),
        (Fraction(13, 100), Fraction(20, 100), Fraction(-7, 100), rw[-1], rw[-1] - 1, sc, bc, sc - bc,
         mean(s), mean(b), mean(a), covariance(s, s), covariance(b, b), covariance(a, a), covariance(s, b),
         beta, 252 * (mean(s) - beta * mean(b)), capture(1), capture(-1), max(losses), losses[-1]), strict=True))
    result['tracking'] = dec(252 * covariance(a, a)).sqrt()
    result['information'] = dec(mean(a)) * (Decimal(252) / dec(covariance(a, a))).sqrt()
    result['correlation'] = dec(covariance(s, b)) / dec(covariance(s, s) * covariance(b, b)).sqrt()
    for n, (x, y, z) in enumerate(zip(s, b, a), 1):
        result[f'strategy-return {n}'] = x
        result[f'benchmark-return {n}'] = y
        result[f'active-return {n}'] = z
        result[f'strategy-wealth {n}'] = Fraction(s_equity[n], 100)
        result[f'benchmark-wealth {n}'] = Fraction(b_equity[n], 100)
        result[f'relative-wealth {n}'] = rw[n]
    return result


def exact_execution():
    # Independent rounded cost model: first close 10, first eligible opening
    # 12, later opening 9; 100 bps adverse slippage and 1 USD + 100 bps fee.
    def buy(price, shares):
        notional = (Decimal(price) * Decimal('1.01') * Decimal(shares)).quantize(
            Decimal('0.00000001'), rounding=ROUND_HALF_EVEN)
        fee = 1 + (notional / 100).quantize(Decimal('0.00000001'), rounding=ROUND_HALF_EVEN)
        return notional, fee

    cost, fee = buy(12, 9)
    assert cost + fee > 100
    cost, fee = buy(9, 9)
    assert cost == Decimal('81.81') and fee == Decimal('1.8181')
    assert 100 - cost - fee + 90 == Decimal('106.3719')
    assert sum(buy(10, '9.70493088')) <= 100 < sum(buy(10, '9.70493089'))


with localcontext() as context:
    context.prec = 70
    run = subprocess.run([sys.argv[1]], capture_output=True, text=True, timeout=60)
    if run.returncode:
        sys.exit(run.stderr or f'Ada qualification exited {run.returncode}')
    actual = {}
    for line in run.stdout.splitlines():
        *key, value = line.split()
        actual[' '.join(key)] = Decimal(value)
    wanted = expected()
    exact_execution()
    assert actual.keys() == wanted.keys()
    for key, value in wanted.items():
        value = dec(value)
        # Relative plus absolute tolerance; decimal text has 18 significant
        # digits, and this also bounds platforms with binary64 Ratio.
        assert abs(actual[key] - value) <= Decimal('2e-13') * max(abs(value), 1), (key, actual[key], value)
    print(f'benchmark oracle: {len(wanted)} independent ratios and Ada exact/availability checks passed')