# SPDX-License-Identifier: Apache-2.0
"""Independently settle passive intent and reconstruct exact paired evidence."""
from collections import Counter
from decimal import Decimal, getcontext
from fractions import Fraction as F
from hashlib import sha256
from itertools import groupby
from pathlib import Path
from tempfile import TemporaryDirectory

import subprocess
import sys

import portfolio_minute_oracle as ledger
import performance_minute_oracle as absolute
from portfolio_minute_oracle import START, MIN, DAY, UNIT, replay, dec, bar, wire

getcontext().prec = 150
counts = Counter()


def digest(fields):
    return sha256(wire(fields).encode('ascii')).hexdigest()


def points(result, width):
    stamps = {int(v.split()[1]): v.split()[1:] for v in result[1] if v.startswith('C ')}
    releases = {r[1]: r for r in result[4] if r[0] == 'release'}
    return [(stamps[i], equity, *releases[i][-width-2:-width]) for i, equity in result[5]]


def view(groups, capital):
    rows, active = [], []
    wealth = [(F(1), 0)]
    prior = [capital, capital]
    for group in groups:
        end = group[-1][0]
        row = ['@pair', group[0][0], len(group)]
        returns = []
        for side in (1, 2):
            clock, equity, held, flat = group[-1][side]
            change = equity-prior[side-1]
            period = F(change, prior[side-1]) if prior[side-1] else None
            returns.append(period)
            row.extend([*clock, equity, held, flat, any(p[side][2] for p in group), change, period])
            prior[side-1] = equity
        a, b = prior
        ratio = F(a, b) if b else None
        wealth.append((ratio, end))
        diff = returns[0]-returns[1] if None not in returns else None
        active.append(diff)
        loss = None if any(w is None for w, _ in wealth) else 1-ratio/max(w for w, _ in wealth)
        rows.append(row+[F(a, capital), F(b, capital), ratio, ratio-1 if b else None, diff, loss])
    # Exhaustive pairs prefer earliest trough, then earliest peak.
    loss, peak, trough, recovery = None, 0, 0, 0
    if all(w is not None for w, _ in wealth):
        loss, t, p = max((1-y/x, -j, -i) for y, j in wealth for x, i in wealth if i <= j and x)
        peak, trough = -p, -t
        level = dict((i, x) for x, i in wealth)[peak]
        if loss:
            recovery = next((j for x, j in wealth if j > trough and x >= level), 0)
    n = len(active)
    mean = sigma = ir = None
    if None not in active:
        mean = sum(active)/n
        if n > 1:
            sigma = absolute.decimal(sum((x-mean)**2 for x in active)/(n-1)).sqrt()
            if sigma:
                ir = absolute.decimal(mean)/sigma
    signs = [None if x is None else (x > 0)-(x < 0) for x in active]
    streaks = [(s, len(list(g))) for s, g in groupby(signs)]
    stats = ['@view', n, *(signs.count(s) for s in [None, 1, -1, 0]),
             *(max((k for v, k in streaks if v == s), default=0) for s in [1, -1]),
             mean, sigma, ir, loss, peak, trough, recovery]
    return [stats, *rows]


def compare(f, spans, req, keys, rows, script, ceiling, capital, fixed, rate, slip, policy='plain', mode=None, bps=None, shares=None):
    case = counts['cases']
    mode = mode or ['CASH', 'FIXED_SHARES', 'ALLOCATED_CAPITAL'][(case//3) % 3]
    key = min(keys)
    size = min(ceiling, 6*UNIT) if shares is None else shares
    allocation = [0, 1, 3333, 9999, 10000][case % 5] if mode == 'ALLOCATED_CAPITAL' else 0
    if bps is not None:
        allocation = bps
    doc = replay.calendar(spans)
    times = [replay.stamp(t) for _, _, t in replay.schedule(doc) if req[0] <= replay.stamp(t) <= req[2]]
    selected = sorted((r[7], r[11]) for r in rows if r[:7] == key and req[1] <= r[7] <= req[2])
    origin = quantity = None
    passive = {}
    if mode != 'CASH' and selected:
        label, close = selected[0]
        origin = times.index(label)+1
        quantity = size if mode == 'FIXED_SHARES' else ledger.affordable(
            capital*allocation//10000, close, fixed, rate, slip, ceiling)
        passive[origin, 1] = quantity
    other = ledger.oracle(doc, req, keys, rows, passive, ceiling, capital, fixed, rate, slip)
    traces = []

    def verify(backend, lines, result):
        a, b = (points(r, len(keys)) for r in (result, other))
        pairs = [(i, x, y) for i, (x, y) in enumerate(zip(a, b, strict=True), 1)]
        groups = [list(g) for _, g in groupby(pairs, key=lambda row: row[1][0][1])]
        releases = view([[p] for p in pairs], capital)
        sessions = view(groups, capital)
        fields = ['market-relative-minute-v1', dec(capital), 250, len(a)]
        for _, x, y in pairs:
            for clock, eq, held, flat in [x, y]:
                fields.extend([*clock[:5], dec(eq), held, flat])
        relative = digest(fields+[len(groups), *(g[-1][0] for g in groups)])
        left, right = [sha256(r[0].encode('ascii')).hexdigest() for r in (result, other)]
        detail = [] if mode == 'CASH' else [*key, dec(size) if mode == 'FIXED_SHARES' else allocation]
        bench = digest(['market-passive-benchmark-minute-v1', right, mode, *detail])
        combined = digest(['market-benchmark-comparison-minute-v1', left, bench, relative])
        fill = next((e[0] for e in other[3] if e[1] == 'FILLED'), None)
        deferrals = sum(e[1] == 'INSUFFICIENT_CASH' for e in other[3])
        cash, fees, drag = (int(Decimal(other[-1][i])*UNIT) for i in [-11, -5, -4])
        x, y = a[-1][1], b[-1][1]
        want = [['@ids', left, right, bench, relative, combined],
                ['@run', 1, len(passive), int(bool(fill)), deferrals, int(bool(quantity and not fill)),
                 dec(quantity if fill else 0), cash, fees, drag, origin, dec(quantity) if origin else None, fill],
                ['@totals', x-capital, y-capital, x-y, F(x-y, capital), F(x, y) if y else None,
                 F(x-y, y) if y else None, *(z*Decimal(250).sqrt() if z is not None else None for z in sessions[0][9:11])],
                *releases, *sessions]
        for i, (line, row) in enumerate(zip(lines, want, strict=True)):
            for j, (actual, v) in enumerate(zip(line.split(), row, strict=True)):
                if isinstance(v, (F, Decimal)):
                    expected = absolute.decimal(v) if isinstance(v, F) else v
                    ok = actual != '-' and abs(Decimal(actual)-expected) <= Decimal('2e-12')*abs(expected)
                else:
                    ok = actual == ('-' if v is None else str(v).upper() if isinstance(v, bool) else str(v))
                assert ok, (case, backend, i, j, actual, v, line)
                counts['fields'] += 1
        counts.update([backend, mode, 'allocation' if callable(policy) else policy])
        counts.update(releases=len(a), sessions=len(groups), deferrals=deferrals, stale=sum(p[2] for p in b))
        traces.append(lines)

    verify.request = f'compare\n{mode}\n{dec(size)}\n{allocation}'
    ledger.compare(f, spans, req, keys, rows, script, ceiling, capital, fixed, rate, slip,
                   policy=policy, performance=verify)
    assert traces[0] == traces[1]
    counts['cases'] += 1
    return traces[0], other


def controls(f):
    a, other = compare(f, *ledger.worked(), mode='FIXED_SHARES')
    assert [x for _, x in other[5]] == [x*UNIT for x in (100, 105, 111, 117, 111, 111, 117, 117, 117)]
    assert compare(f, *ledger.worked(), mode='FIXED_SHARES')[0] == a
    cash, _ = compare(f, *ledger.worked(), mode='CASH')
    assert cash[0].split()[1] == a[0].split()[1] and cash[0].split()[2:] != a[0].split()[2:]
    print('A', *a[:4], *cash[2:4], sep='\n')
    k = replay.key('A')
    spans = [(START, 2), (START.replace(hour=23, minute=59), 2),
             ((START+DAY).replace(hour=0, minute=2), 2), (START+365*DAY, 1)]
    times = [t for _, _, t in replay.schedule(replay.calendar(spans))]
    req = replay.scope(START, START, times[-1], 0)
    rows = [bar(k, t, (50 if i == 1 else 100)*UNIT, close*UNIT)
            for i, (t, close) in enumerate(zip(times, [100, 100, 120, 110, 88, 99, 121], strict=True))]
    args = ({(1, 1): UNIT}, UNIT, 100*UNIT, 0, 0, 0)
    b, other = compare(f, spans, req, [k], rows, *args, mode='FIXED_SHARES', shares=UNIT//2)
    assert other[3][0][0] == 3 and other[3][0][7] == dec(100*UNIT)
    print('B', *b[1:4], b[11], sep='\n')
    for future in ([], [bar(k, times[-1], 90*UNIT, 70*UNIT)]):
        changed, _ = compare(f, spans, req, [k], rows[:-1]+future, *args, mode='FIXED_SHARES', shares=UNIT//2)
        assert changed[4:10] == b[4:10] and changed[12:14] == b[12:14]
        assert all(x != y for x, y in zip(changed[0].split()[1:], b[0].split()[1:]))
    rows = [bar(k, START+i*MIN, o*UNIT, (11 if i == 4 else 10)*UNIT)
            for i, o in enumerate([10, 1, 11, 0, 10]) if o]
    req = replay.scope(START, START, START+4*MIN, 0)
    for funding, bars in [(100*UNIT, rows), (10**35, rows), (100*UNIT, []), (100*UNIT, rows[-1:])]:
        c, other = compare(f, [(START, 5)], req, [k], bars, {}, 10*UNIT, funding, UNIT, 0, 0,
                           mode='ALLOCATED_CAPITAL', bps=10000)
        if bars == rows and funding == 100*UNIT:
            assert other[5][-1][1] == 10890000000 and points(other, 1)[3][-2] == 1
            print('C', *c[1:4], sep='\n', flush=True)


def numerical(binary):
    # Independent stress: the absolute R1 cancellation corpus against cash,
    # then matched near-unity paths with sub-ulp differences and holes.
    trials = [(name, initial, path, [initial]*len(path))
              for name, initial, path, _ in absolute.numerical_cases()]
    for exponent in range(4, 37):
        m = 10**exponent
        trials.extend([('D', m, [m+1, m+2], [m, m+1]),
                       ('hole', m, [0, 0, m, m+1], [m, 0, m, m-1]),
                       ('tiny', m, [m+1, m, m+2, m], [m+2, m, m+1, m]),
                       ('opposed', m, [m+1, m, m+1], [m-1, m, m-1])])
    payload = []
    for _, initial, left, right in trials:
        payload.extend((initial, len(left)))
        for j, (a, b) in enumerate(zip(left, right, strict=True)):
            payload.extend(((START+j*DAY).date(), a, b))
    text = subprocess.check_output([binary, '--stream'], input=''.join(f'{x}\n' for x in payload),
                                   text=True, timeout=120)
    fields = 0
    for (name, initial, left, right), line in zip(trials, text.splitlines(), strict=True):
        groups = [[(j, ([], a, 0, 0), ([], b, 0, 0))] for j, (a, b) in enumerate(zip(left, right), 1)]
        stats, *pairs = view(groups, initial)
        want = stats[8:12]*2+[x*Decimal(250).sqrt() if x is not None else None for x in stats[9:11]]
        want.extend(pair[-2] for pair in pairs for _ in range(2))
        if name == 'D' and initial == 10**34:
            assert pairs[-1][-2] == F(-1, initial*(initial+1)) and stats[11] == F(1, (initial+1)**2)
            print('D', line)
        for actual, expected in zip(line.split(), want, strict=True):
            if expected is None:
                assert actual == '-'
            else:
                value = absolute.decimal(expected) if isinstance(expected, F) else expected
                assert abs(Decimal(actual)-value) <= Decimal('2e-12')*abs(value), (name, actual, value)
            fields += 1
    print(binary, len(trials), 'typed paths', fields, 'fields, zero discrepancies', flush=True)


def boundary(f):
    spans = [(START+i*DAY, 25 if i < 1696 else 24) for i in range(4096)]
    end = spans[-1][0]+23*MIN
    f.load(replay.calendar(spans), replay.scope(START, START, end, 0), [replay.key('S'+str(i)) for i in range(10)], [])
    with f.path.open('a') as out:
        print('2.0\n1.0\n0.0\n0\n0\n0\n0', file=out)
    result = subprocess.check_output([ledger.sql.PROBE, f.db, f.path, 'relative'], text=True, timeout=240)
    assert result.split()[-2:] == ['100000', '4096'], result
    print('100000 releases, 4096 days, 1000000 slots:', result)


if __name__ == '__main__':
    if sys.argv[1:] == ['--numerical']:
        for directory in ('', 'benchmarks-minute-opt'):
            numerical(ledger.ROOT/'build/bin'/directory/'test_benchmarks_minute')
        sys.exit(0)
    with TemporaryDirectory() as tmp:
        f = replay.Fixture(Path(tmp))
        controls(f)
        start = counts['cases']
        absolute.generated(f, compare)
        assert counts['cases']-start == 1002 and counts['memory'] == counts['sqlite'] == counts['cases']
        print('1002 generated per backend; zero discrepancies including controls:', dict(counts))
        boundary(f)
