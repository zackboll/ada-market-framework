#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Independent exact-return, normal, combinatorial and adjustment oracles."""
from fractions import Fraction as F
from itertools import combinations
from math import e, erfc, isclose, log, sqrt
from statistics import mean, NormalDist, variance
import subprocess
import sys

paths = [[1100, 990, 1188, 1188, 1330, 1197, 1556, 1556],
         [900, 990, 891, 980, 882, 970, 873, 960],
         [750, 625, 750, 1100, 980, 930, 1220, 1250]]
returns = [[F(y, x) - 1 for x, y in zip([1000] + row, row)] for row in paths]
normal = NormalDist()


def sample(x, ref):
    mu = mean(x)
    dx = [v - mu for v in x]
    m2, m3, m4 = (mean(v ** k for v in dx) for k in (2, 3, 4))
    skew = m3 / float(m2) ** 1.5
    pearson = m4 / m2**2
    sr = mu / sqrt(variance(x))
    var = (1 - skew * sr + (pearson - 1) * sr**2 / 4) / (len(x) - 1)
    z = (sr - ref) / sqrt(var)
    lag = sum(a*b for a, b in zip(dx, dx[1:])) / (m2 * len(dx))
    return [mu, variance(x), m3, m4, skew, pearson, sr, sr*sqrt(252), var,
            z, normal.cdf(z), normal.cdf(-z), lag]


expected = {}
sharpes = []
for i, r in enumerate(returns, 1):
    row = sample(r, 0.02)
    expected['psr', i] = row
    sharpes.append(row[6])
for n in (1, 3, 10):
    gamma = 0.5772156649015329
    sd = sqrt(variance(sharpes))
    ref = 0 if n == 1 else sd * ((1-gamma)*normal.inv_cdf(1-1/n) + gamma*normal.inv_cdf(1-1/(n*e)))
    expected['dsr', n] = [sd**2, ref, sample(returns[0], ref)[10]]
for (i, x), (j, y) in combinations(enumerate(returns, 1), 2):
    cov = sum((a-mean(x))*(b-mean(y)) for a, b in zip(x, y))/(len(x)-1)
    expected['pair', i] = expected.get(('pair', i), []) + [[j, cov, cov/sqrt(variance(x)*variance(y))]]
for blocks in combinations(range(4), 2):
    train, test = ([mean(v for k, v in enumerate(r) if (k//2 in blocks) == side)
                    for r in returns] for side in (True, False))
    winner = train.index(max(train))
    rank = mean(i for i, value in enumerate(sorted(test), 1) if value == test[winner])
    w = rank / (len(test) + 1)
    expected['split', sum(2**b for b in blocks)] = [winner+1, train[winner], test[winner], rank, w, log(w/(1-w))]

# Direct extrema over exact rational prefix/suffix sets, including three
# charged unknown tests. No recurrence or original-order scatter.
pvals = [F(p, 1000) for p in (40, 10, 11, 40, 0, 1000)] + [F(1)] * 3
ordered = list(enumerate(sorted(pvals), 1))
harmonic = sum(F(1, i) for i, _ in ordered)
for ident, p in zip((8, 6, 2, 7, 1, 5), pvals):
    bh = min(9*q/i for i, q in ordered if q >= p)
    for name, val in [('BONFERRONI', 9*p), ('HOLM', max((10-i)*q for i, q in ordered if q <= p)),
                      ('BH', bh), ('BY_METHOD', bh*harmonic)]:
        expected[name, ident] = [min(1, val)]

seen = 0
for line in subprocess.check_output([sys.argv[1]], text=True).splitlines():
    kind, *fields = line.split()
    if kind == 'adjust':
        kind = fields.pop(0)
    if kind in ('normal', 'quantile'):
        x, actual = map(float, fields)
        target = erfc(x/sqrt(2))/2 if kind == 'normal' else normal.inv_cdf(x if x < 1 else 2**-64) * (-1 if x == 1 else 1)
        assert isclose(actual, target, rel_tol=3e-13), (line, target)
        seen += 1
    else:
        key = kind, int(fields.pop(0))
        if kind == 'pair':
            values = expected[key].pop(0)
            if not expected[key]:
                del expected[key]
        else:
            values = expected.pop(key)
        assert len(fields) == len(values), line
        for field, target in zip(fields, values):
            assert isclose(float(field), target, rel_tol=1e-11, abs_tol=2e-15), (line, target)
assert not expected and seen == 207
print('independent synthetic overfitting oracles passed')
