# SPDX-License-Identifier: Apache-2.0
"""Independent scheduled and endpoint analytics from the Python settlement ledger."""
from collections import Counter
from datetime import date
from decimal import Decimal, getcontext
from fractions import Fraction
from itertools import groupby
from pathlib import Path
import random
import subprocess
import tempfile

import portfolio_minute_oracle as ledger
from allocation_minute_oracle import Planner
from portfolio_minute_oracle import START, MIN, DAY, UNIT, bar, replay

getcontext().prec = 90
counts = Counter()


def decimal(x):
    return Decimal(x.numerator) / Decimal(x.denominator)


def view(tag, groups, base):
    # Locations are tuples: evaluation, sequence, day, interval, label,
    # availability, phase, valuation instant, integer equity.
    curve = [base] + [group[-1][0] for group in groups]
    returns, rows = [], []
    for j, group in enumerate(groups, 1):
        end, held, flat = group[-1]
        before = curve[j-1][-1]
        change = end[-1] - before
        period = Fraction(change, before) if before else None
        returns.append(period)
        peak = max(curve[:j+1], key=lambda x: x[-1])
        loss = peak[-1] - end[-1]
        rows.append(['@'+tag, group[0][0][0], len(group), *end, held, flat, any(h for _, h, _ in group),
                     change, period, *peak, loss, Fraction(loss, peak[-1])])
    # Exhaustive peak/trough pairs; prefer first trough, then earliest peak.
    worst, t, p = max((Fraction(a[-1]-b[-1], a[-1]), -j, -i)
                      for j, b in enumerate(curve) for i, a in enumerate(curve[:j+1]) if a[-1])
    peak, trough = curve[-p], curve[-t]
    recovery = next((v for v in curve[1-t:] if v[-1] >= peak[-1]), None) if worst else None
    n = len(groups)
    missing = returns.count(None)
    mean = sigma = sharpe = None
    if not missing:
        mean = sum(returns) / n
        if n > 1:
            variance = sum((v-mean)**2 for v in returns)/(n-1)
            sigma = decimal(variance).sqrt()
            if sigma:
                sharpe = decimal(mean)/sigma
    net = curve[-1][-1] - base[-1]
    stats = ['@'+('releases' if tag == 'r' else 'sessions'), n, n-missing, missing,
             sum(g[-1][1] > 0 for g in groups), net, Fraction(net, base[-1]), mean, sigma, sharpe,
             peak[-1]-trough[-1], worst, bool(worst), bool(recovery)]
    if worst:
        stats.extend((*peak, *trough, *(recovery or ())))
    return stats, rows


def expected(result, width, capital, digest):
    # All inputs here come from ledger.oracle, never probe output.
    _, callbacks, _, events, records, curve, _ = result
    meta = {int(r.split()[1]): r.split()[1:] for r in callbacks if r.startswith('C ')}
    releases = {r[1]: r for r in records if r[0] == 'release'}
    points = []
    for idx, (seq, equity) in enumerate(curve, 1):
        held, flat = releases[seq][-width-2:-width]
        points.append(((idx, *meta[seq], meta[seq][4], equity), held, flat))
    first = points[0][0]
    base = (0, *first[1:7], first[4], capital)
    groups = [list(g) for _, g in groupby(points, key=lambda row: row[0][2])]
    r, releases = view('r', [[v] for v in points], base)
    s, sessions = view('s', groups, base)
    days = (date.fromisoformat(points[-1][0][2])-date.fromisoformat(first[2])).days
    final = curve[-1][-1]
    annual = [v * Decimal(250).sqrt() if v is not None else None for v in s[8:10]]
    cagr = (Decimal(final)/capital)**(Decimal(365)/days)-1 if days else None
    header = ['@meta', digest, *base, final, sum(v[1] for v in points), sum(v[2] for v in points),
              sum(any(h for _, h, _ in g) for g in groups), 250, *annual, cagr]
    counts.update(cases=1, releases=len(points), sessions=len(groups), held=header[-7],
                  deferred=sum(e[1] == 'INSUFFICIENT_CASH' for e in events),
                  partial=sum(e[1] == 'FILLED' and e[5] == 'SELL' and Decimal(e[-7]) > 0 for e in events))
    return [header, r, s, *releases, *sessions]


def compare(f, spans, req, keys, rows, script, ceiling, capital, fixed, rate, slip, policy='plain'):
    digest = replay.oracle(replay.calendar(spans), req, keys, rows)[0]
    outputs = []

    def verify(backend, lines, result):
        want = expected(result, len(keys), capital, digest)
        for i, (line, row) in enumerate(zip(lines, want, strict=True)):
            for j, (actual, value) in enumerate(zip(line.split(), row, strict=True)):
                if isinstance(value, (Fraction, Decimal)):
                    x = decimal(value) if isinstance(value, Fraction) else value
                    ok = actual != '-' and abs(Decimal(actual)-x) <= Decimal('2e-12')*abs(x)
                else:
                    ok = actual == ('-' if value is None else str(value).upper() if isinstance(value, bool) else str(value))
                assert ok, (backend, req, i, j, actual, value)
                counts['fields'] += 1
        outputs.append(lines)

    result = ledger.compare(f, spans, req, keys, rows, script, ceiling, capital, fixed, rate, slip,
                            policy=policy, performance=verify)
    assert outputs[0] == outputs[1]
    return outputs[0], result


def fixtures(f):
    args = ledger.worked()
    a, ledger_a = compare(f, *args)
    assert [v for _, v in ledger_a[5]] == [v*UNIT for v in (100, 105, 111, 117, 106, 114, 116, 116, 116)]
    assert compare(f, *args, policy='parity')[0] == a
    for fee, final in [(1, 11361904760), (2, 10942857142)]:
        _, result = compare(f, *args[:4], {}, *args[5:7], fee*UNIT, 0, 0, policy='worked')
        assert result[5][-1][1] == final
    for case, final in [('ranked', 11163636362), ('equal', 11716363635),
                        ('refused', 10963636362), ('missing', 11163636362)]:
        requests = {(2, 1): 6*UNIT, (2, 2): 3*UNIT}
        if case == 'refused':
            requests[3, 2] = 2*UNIT
        ranks = {(2, 1): 1 if case == 'equal' else 2, (2, 2): 1}
        planner = Planner(requests, ranks, (6000, 9000, 1000, 10*UNIT))
        rows = []
        for row in args[3]:
            if row[1] == 'B' and row[7] == replay.stamp(START+4*MIN):
                if case == 'missing':
                    continue
                row = (*row[:8], (25 if case == 'refused' else 20)*UNIT, 30*UNIT, UNIT, *row[11:])
            rows.append(row)
        planned, result = compare(f, *args[:3], rows, requests, *args[5:], policy=planner)
        assert result[5][-1][1] == final
        assert compare(f, *args[:3], rows, planner.decisions, *args[5:])[0] == planned

    spans = [(START, 2), (START.replace(hour=23, minute=59), 2),
             ((START+DAY).replace(hour=0, minute=2), 2), (START+365*DAY, 1)]
    times = [t for _, _, t in replay.schedule(replay.calendar(spans))]
    req = replay.scope(START, START, times[-1], 0)
    k = replay.key('A')
    closes = [100, 100, 120, 110, 88, 99, 121]
    rows = [bar(k, t, (50 if i == 1 else 100)*UNIT, closes[i]*UNIT) for i, t in enumerate(times)]
    settings = ({(1, 1): UNIT}, UNIT, 100*UNIT, 0, 0, 0)
    b, result = compare(f, spans, req, [k], rows, *settings)
    assert [v for _, v in result[5]] == [v*UNIT for v in closes]
    assert len(result[3]) == 1 and result[3][0][:2] == (3, 'FILLED') and result[3][0][7] == ledger.dec(100*UNIT)
    for future in ([], [bar(k, times[-1], 200*UNIT, 70*UNIT)]):
        changed, _ = compare(f, spans, req, [k], rows[:-1]+future, *settings)
        # Exclude retrospective summaries, recovery and global digest.
        assert b[3:9] == changed[3:9] and b[10:12] == changed[10:12]
        assert b[9] != changed[9] and b[12] != changed[12]
    print('A and B, fixed/account/allocator parity and future perturbations passed', flush=True)


def generated(f):
    rng = random.Random(6006)
    for case in range(1002):
        start = START+case*DAY
        spans = [(start, 6), (start+90*MIN, 4), (start.replace(hour=23, minute=59), 3),
                 (start+2*DAY, 4), (start+365*DAY, 3)]
        times = [t for _, _, t in replay.schedule(replay.calendar(spans))]
        times = times[case % 2:len(times)-case % 3]
        warm = case % 4
        keys = [replay.key(k) for k in 'ABC'[:rng.randint(1, 3)]]
        req = replay.scope(times[0], times[warm], times[-1], rng.choice([0, 1, 59, 60, 61, 120, 604800]))
        rows, targets = [], {}
        for i, t in enumerate(times, 1):
            for j, key in enumerate(keys, 1):
                present = i != 8 and rng.random() < .8
                if present:
                    rows.append(bar(key, t, rng.randint(UNIT, 35*UNIT), rng.randint(UNIT, 40*UNIT)))
                if ((present and i > warm and case % 3 == 0) or case % 3 == 2) and rng.random() < .6:
                    targets[i, j] = rng.choice([0, UNIT, 3*UNIT, rng.randint(1, 10*UNIT)])
        policy = ('plain', 'resize', Planner(targets, {k: rng.randrange(4) for k in targets},
                                             (7000, 9000, 500, 10*UNIT)))[case % 3]
        compare(f, spans, req, keys, rows, targets, 10*UNIT, rng.randint(30, 200)*UNIT,
                rng.choice([0, 1, UNIT, 2*UNIT]), rng.randrange(500), rng.randrange(100), policy)
    assert counts['cases'] == 2034 and min(counts[k] for k in ('held', 'partial', 'deferred')) > 0
    print('seed 6006, 1002 generated + 15 controls per backend; combined', dict(counts), flush=True)


def boundary(f):
    # A single admission hits all three limits, with no observed bars.
    spans = [(START+i*DAY, 25 if i < 1696 else 24) for i in range(4096)]
    doc = replay.calendar(spans)
    end = spans[-1][0]+23*MIN
    f.load(doc, replay.scope(START, START, end, 0), [replay.key('S'+str(i)) for i in range(10)], [])
    with f.path.open('a') as out:
        print('2.0\n1.0\n0.0\n0\n0\n0\n0', file=out)
    result = subprocess.check_output([ledger.sql.PROBE, f.db, f.path, 'boundary'], text=True, timeout=180)
    assert result.split()[4:] == ['100000', '4096', '100000000'], result
    print('100000 releases, 4096 days, 1000000 slots passed')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as directory:
        fixture = replay.Fixture(Path(directory))
        fixtures(fixture)
        generated(fixture)
        boundary(fixture)
