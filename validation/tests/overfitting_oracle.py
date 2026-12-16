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

def partitions(initial, left, right):
    """Rank signed squared Sharpes exactly; take roots only for display."""
    series = [[F(x - p, p) for p, x in zip([initial] + path, path)] for path in (left, right)]
    width = len(left) // 4
    rows = {}
    ranks = []
    for blocks in combinations(range(4), 2):
        def score(path, inside):
            values = [x for k, x in enumerate(path) if (k // width in blocks) == inside]
            mu = mean(values)
            return mu * abs(mu) / variance(values)

        train, test = ([score(r, side) for r in series] for side in (True, False))
        w = train.index(max(train))
        ties = test.count(test[w])
        rank = F(ties + 1, 2) + sum(x < test[w] for x in test)
        ranks.append(rank)
        scores = [(1 if x >= 0 else -1) * sqrt(abs(x)) for x in (train[w], test[w])]
        rows[sum(2**b for b in blocks)] = [w + 1, train.count(train[w]), ties, rank, *scores]
    below = sum(x < F(3, 2) for x in ranks)
    median = ranks.count(F(3, 2))
    return rows, [6, below, median, 6 - below - median, F(below + median, 6)]


n = 2**40
tie = ([10600, 10000, 10100, 10302], [10700, 10000, 10100, 10302])
other = [n + n//8, n, n + n//16, n - n//16]
fixtures = {
    'tie': partitions(10000, *tie),
    'moved': partitions(10000, [10500, 10000, 10100, 10302], tie[1]),
    'wide': partitions(10000*n*n, *[[v*n*n for v in path] for path in tie]),
    'multi': partitions(10000, [10600, 10000, 10400, 10000, 10100, 10302, 10100, 10403],
                         [10700, 10000, 10800, 10000, 10100, 10302, 10100, 10403]),
    'tiny': partitions(n, [n + n//16, n, n + 1, n + 2], other),
    'changed': partitions(n, [n + n//2**20, n, n + 1, n + 2], other),
}
for name, (rows, summary) in fixtures.items():
    # Subtracting a constant benchmark's zero return leaves all scores unchanged.
    for basis in ('ABSOLUTE_RETURN', 'ACTIVE_RETURN'):
        label = name + '_' + basis
        expected['coverage', label] = summary
        for mask, row in rows.items():
            expected['sharpe', label, mask] = row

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
        if kind == 'sharpe':
            key = kind, fields.pop(0), int(fields.pop(0))
        elif kind == 'coverage':
            key = kind, fields.pop(0)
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
print('independent synthetic overfitting oracles passed, including 72 Sharpe orientations')
