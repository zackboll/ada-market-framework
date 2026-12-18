# SPDX-License-Identifier: Apache-2.0
"""Exact allocation oracle. Supply requests, never the Ada decisions, to the ledger."""
from fractions import Fraction
from itertools import product
from math import ceil
from pathlib import Path
import hashlib
import os
import random
import sys
import tempfile

import portfolio_minute_oracle as ledger
from portfolio_minute_oracle import START, MIN, DAY, MAX, UNIT, bar, dec, replay

REASONS = '''FULLY_ACCEPTED INDIVIDUAL_LIMIT AGGREGATE_LIMIT CASH_RESERVE_LIMIT
PURCHASE_BUDGET SHARE_CEILING PENDING_COMMITMENTS MISSING_OBSERVATION MISSING_VALUATION
UNUSABLE_EXECUTION_PRICE EXISTING_BREACH STALE_VALUATION WARM_UP'''.split()
GOLDEN = Path(__file__).with_name('minute_allocation.golden')


def line(*terms):
    return ' '.join(str(int(v)) if isinstance(v, bool) else str(v) for v in terms)


def target(q):
    return '-' if q is None else dec(q)


class Planner:
    def __init__(self, requests, ranks, limits):
        self.requests, self.ranks, self.limits = requests, ranks, limits
        self.decisions = {}
        self.history = []

    def write(self, out, n, width):
        print('allocation', *self.limits[:3], dec(self.limits[3]), n, sep='\n', file=out)
        for i in range(1, n+1):
            for j in range(1, width+1):
                print(self.ranks.get((i, j), 0), file=out)

    def __call__(self, i, meta, cash, h, mv, basis, old, mark, close, refused, script, ceiling, fixed, rate, slip):
        warm = meta.endswith('WARM_UP')
        equity = cash + sum(mv.values())
        individual, aggregate, reserve = [Fraction(equity*b, 10000) for b in self.limits[:3]]
        ic, ac, keep = int(individual), int(aggregate), ceil(reserve)
        cap = min(ceiling, self.limits[3])
        want = {j: self.requests.get((i, j)) for j in h}
        rank = {j: self.ranks.get((i, j), 0) if want[j] is not None else 0 for j in h}
        active = {j for j in h if not warm and mark[j] == i and want[j] is not None}
        price = {j: ceil(Fraction(close[j]*(10000+slip), 10000)) for j in h}

        def exposure(j, q):
            return ceil(Fraction(q*close[j], UNIT))

        def cost(j, q):
            if not q or not 0 < price[j] <= MAX:
                return 0
            v = round(Fraction(price[j]*q, UNIT))
            return v + fixed + round(Fraction(v*rate, 10000))

        def extra(j, targets):
            return max(0, (targets[j] or 0) - h[j])

        def total(targets):
            # Recompute from the complete hypothetical target book, never
            # subtract the old commitment or add rounded exposure deltas.
            qty = {j: h[j] + extra(j, targets) for j in h}
            value = sum(exposure(j, q) for j, q in qty.items())
            spend = sum(cost(j, q-h[j]) for j, q in qty.items())
            return (value, spend, all(mark[j] or not qty[j] for j in h),
                    all(not extra(j, targets) or 0 < price[j] <= MAX for j in h),
                    any(q and 0 < mark[j] < i for j, q in qty.items()), value > ac, spend+keep > cash)

        held, prior = total(h), total(old)
        final = {j: None if j in active else old[j] for j in h}
        retained = total(final)
        flags = {j: set() for j in h}
        for j in h:
            if retained[4]:
                flags[j].add('STALE_VALUATION')
            if held[5] or keep > cash or exposure(j, h[j]) > ic or h[j] > cap:
                flags[j].add('EXISTING_BREACH')
            if want[j] is not None:
                if warm:
                    flags[j].add('WARM_UP')
                if mark[j] != i:
                    flags[j].add('MISSING_OBSERVATION')
                if not mark[j] and want[j] > h[j]:
                    flags[j].add('MISSING_VALUATION')
            if extra(j, final):
                flags[j].add('PENDING_COMMITMENTS')
                if price[j] > MAX:
                    flags[j].add('UNUSABLE_EXECUTION_PRICE')

        for j in sorted(active, key=lambda j: (rank[j], j)):
            q, base, f = want[j], h[j], flags[j]
            if q > base:
                q = base
                if want[j] > cap:
                    f.add('SHARE_CEILING')
                if not retained[3]:
                    f.add('PENDING_COMMITMENTS')
                # Value the entire candidate book at completed marks. No
                # execution price enters either of these comparisons.
                value, spend, known = total(final)[:3]
                here = exposure(j, base)
                if here >= ic or exposure(j, want[j]) > ic:
                    f.add('INDIVIDUAL_LIMIT')
                if known and (value >= ac or total(final | {j: want[j]})[0] > ac):
                    f.add('AGGREGATE_LIMIT')
                    if retained[0] > held[0]:
                        f.add('PENDING_COMMITMENTS')
                if price[j] > MAX or not retained[3]:
                    f.add('UNUSABLE_EXECUTION_PRICE')
                else:
                    allowance = min(ic, ac-value+here)*UNIT//close[j]
                    if here >= ic or value >= ac:
                        allowance = base
                    # Invert both half-even steps algebraically (not binary search).
                    def buy(budget):
                        return ledger.affordable(budget, close[j], fixed, rate, slip, want[j]-base)
                    raw = buy(cash-spend)
                    net = buy(cash-spend-keep)
                    if raw < want[j]-base:
                        f.add('PURCHASE_BUDGET')
                    if net < raw:
                        f.add('CASH_RESERVE_LIMIT')
                    if retained[1] and net < want[j]-base:
                        f.add('PENDING_COMMITMENTS')
                    q = max(base, min(base+net, cap, allowance))
                if q == base and old[j] in (None, base):
                    final[j] = old[j]
                    continue
            if q == want[j]:
                f.add('FULLY_ACCEPTED')
            final[j] = self.decisions[i, j] = script[i, j] = q

        projected = total(final)
        lines = [line('T', meta, cash, equity, sum(mv.values()), ic, ac, keep, dec(cap), held[0], held[2],
                      max(0, ac-held[0]), max(0, ac-prior[0]), held[5], keep > cash, *prior, *projected)]
        for j in h:
            q = script.get((i, j))
            outcome = ('RETAINED' if want[j] is None else 'BLOCKED' if q is None else
                       'ACCEPTED' if want[j] == q else 'REDUCED')
            past = extra(j, old)
            now, committed = exposure(j, h[j]), exposure(j, h[j]+past)
            lines.append(line('R', j, dec(h[j]), basis[j], mv[j], refused[j], mv[j]*10000//equity if equity else '-',
                              'CURRENT' if mark[j] == i else 'STALE' if mark[j] else 'UNMARKED', dec(past),
                              dec(max(0, h[j]-old[j]) if old[j] is not None else 0), now, committed, cost(j, past),
                              not past or 0 < price[j] <= MAX, now > ic, committed > ic, h[j] > cap, h[j]+past > cap,
                              target(want[j]), rank[j], outcome, target(q), target(final[j]), cost(j, extra(j, final)),
                              *(name for name in REASONS if name in flags[j])))
        self.history.append((cash, equity, prior, projected, lines))
        return lines


def worked(f):
    spans, req, keys, original, _, *settings = ledger.worked()
    golden = []
    prefix = None
    for case in 'ABCD':
        requests = {(2, 1): 6*UNIT, (2, 2): 3*UNIT}
        ranks = {(2, 1): 1 if case == 'B' else 2, (2, 2): 1}
        if case == 'C':
            requests[3, 2] = 2*UNIT
        rows = [(*r[:8], 25*UNIT if case == 'C' else r[8], 30*UNIT, UNIT, *r[11:])
                if r[1] == 'B' and r[7] == replay.stamp(START+4*MIN) else r for r in original
                if not (case == 'D' and r[1] == 'B' and r[7] == replay.stamp(START+4*MIN))]
        policy = Planner(requests, ranks, (6000, 9000, 1000, 10*UNIT))
        result = ledger.compare(f, spans, req, keys, rows, requests, *settings, policy=policy)
        plain = ledger.compare(f, spans, req, keys, rows, policy.decisions, *settings)
        assert plain[0] == result[0]
        history = policy.history
        if case == 'B':
            assert policy.decisions == {(2, 1): 545454545, (2, 2): 140000000}
        else:
            assert history[1][3][:2] == (8799999994, 8999999994)
            assert policy.decisions[2, 1] == 254545454 and policy.decisions[2, 2] == 3*UNIT
            assert 254545455*11+UNIT == 2900000005 > 29*UNIT
            if prefix is None:
                prefix = history[:2]
            assert history[:2] == prefix
        if case == 'A':
            assert history[2][:2] == (1254545460, 10354545454)
            assert history[-1][1] == 11163636362
        if case in 'CD':
            assert history[2][:2] == (7354545460, 10154545454)
            assert history[2][2][:2] == (9099999994, 64*UNIT) and history[2][2][-1]
            if case == 'C':
                assert history[2][3][:2] == (6999999994, 43*UNIT)
                assert history[3][:2] == (3254545460, 10509090908) and history[-1][1] == 10963636362
            else:
                assert history[2][2] == history[2][3] and history[3][0] == 1254545460
        stream = '\n'.join(x for x in result[1] if x.startswith(('T ', 'R ')))+'\n'
        golden.append(case+' '+hashlib.sha256(stream.encode()).hexdigest()+' '+hashlib.sha256(result[0].encode()).hexdigest())
    return '\n'.join(golden)+'\n'


def grid(f):
    # Pack 36 identical releases per admission. Seven cash ticks; maximum
    # lag puts every opening before the first decision. Every slot gets an explicit
    # replacement to avoid hidden commitments.
    keys = list(map(replay.key, 'AB'))
    count = 0
    for a, b, r, fee in product(range(5), range(5), range(5), range(3)):
        requests, expected = {}, {}
        for n, (x, y) in enumerate(product(range(1, 7), repeat=2), 1):
            requests[n, 1], requests[n, 2] = x, y
            # Exhaustively enumerate all pairs and choose lexicographically.
            limits = min(5, 7*a//4), 7*b//4
            choices = [(u, v) for u in range(x+1) for v in range(y+1)
                       if max(u, v) <= limits[0] and u+v <= limits[1]
                       and u+v+fee*((u > 0)+(v > 0)) <= 7-ceil(Fraction(7*r, 4))]
            expected[n] = max(choices)
        plan = Planner(requests, {}, (a*2500, b*2500, r*2500, 5))
        rows = [bar(k, START+t*MIN, UNIT) for t in range(36) for k in keys]
        ledger.compare(f, [(START, 36)], replay.scope(START, START, START+35*MIN, 604800),
                       keys, rows, requests, 6, 7, fee, policy=plan)
        for n, pair in expected.items():
            assert tuple(plan.decisions.get((n, j), 0) for j in (1, 2)) == pair
            count += 1
    print('enumerated', count, 'pairs per backend')


def diagnostics(f, case=None):
    # All ten openings precede the first release. Only A can be retained.
    keys = list(map(replay.key, 'AB'))
    for name, prior, left, right, qty, ic, ac, expected in [
            ('A', False, MAX, UNIT, UNIT, 6000, 9000, 'IA'),
            ('B', True, MAX, 11*UNIT, 6*UNIT, 6000, 9000, 'IAP'),
            ('C', True, MAX, 11*UNIT, UNIT, 10000, 10000, 'AP'),
            ('D', True, UNIT, MAX, 1, 10000, 10000, 'AP'),
            ('alone', False, UNIT, MAX, 1, 10000, 10000, ''),
            ('individual', False, UNIT, MAX, 1, 9999, 10000, 'I'),
            ('ceiling', False, UNIT, MAX, 11*UNIT, 10000, 10000, 'IAS'),
            ('stale', True, None, MAX, 1, 10000, 10000, 'APT')]:
        if case and name != case:
            continue
        j = 1 if name == 'A' else 2
        requests = {(2, j): qty}
        if prior:
            requests[1, 1] = UNIT
        rows = [bar(k, START+t*MIN, UNIT, p) for t in range(10)
                for k, p in zip(keys, (left, right) if t == 1 else (UNIT, UNIT)) if p]
        for slip in (0, 1):
            plan = Planner(requests, {}, (ic, ac, 0, 10*UNIT))
            plan.diagnostic = name
            ledger.compare(f, [(START, 10)], replay.scope(START, START, START+9*MIN, 600),
                           keys, rows, requests, 10*UNIT, 100*UNIT, slip=slip, policy=plan)
            if prior:
                assert plan.decisions[1, 1] == UNIT
            if slip:
                projected, lines = plan.history[1][3:]
                assert projected[2] and projected[3] == (name not in ('B', 'C'))
                assert projected[0] == (left or UNIT if prior else 0)
                assert projected[1] == (100010000 if name in ('D', 'stale') else 0)
                fields = lines[j].split()
                assert fields[20:24] == ['BLOCKED', '-', '-', '0']
                flags = dict(I='INDIVIDUAL_LIMIT', A='AGGREGATE_LIMIT', P='PENDING_COMMITMENTS',
                             S='SHARE_CEILING', T='STALE_VALUATION')
                assert set(fields[24:]) == {'UNUSABLE_EXECUTION_PRICE', *(flags[x] for x in expected)}
    print('independent exposure diagnostics passed', case or 'all')


def adversarial(f):
    rng = random.Random(50051)
    keys = list(map(replay.key, 'ABC'))
    for n in range(240):
        slip = (1, 10, 500, 9999)[n % 4]
        edge = MAX*10000//(10000+slip)
        rows, ranks, requests = [], {}, {(1, 1): UNIT}
        for i in range(1, 11):
            for j, k in enumerate(keys, 1):
                price = UNIT if i == 1 else rng.choice([MAX, MAX-1, edge, edge+1, UNIT, 99*UNIT, 100*UNIT])
                rows.append(bar(k, START+(i-1)*MIN, UNIT, price))
                if i > 1 and rng.randrange(3):
                    requests[i, j] = rng.choice([0, 1, 1, 2, UNIT, 11*UNIT])
                    ranks[i, j] = rng.randrange(2)
        limits = (rng.choice([6000, 10000]), rng.choice([9000, 10000]), 0, 10*UNIT)
        ledger.compare(f, [(START, 10)], replay.scope(START, START, START+9*MIN, 600), keys, rows,
                       requests, 10*UNIT, 100*UNIT, slip=slip, policy=Planner(requests, ranks, limits))
    print('seed 50051: 240 boundary scenarios per backend')


def controls(f):
    assert worked(f) == GOLDEN.read_text()
    a, b = map(replay.key, 'AB')

    def run(prices, requests, capital=10*UNIT, fixed=UNIT, rate=0, slip=0, lag=0, warm=0,
            limits=(10000, 10000, 0, MAX), spans=None, keys=(a,), ceiling=MAX):
        spans = spans or [(START, len(prices))]
        times = [start+n*MIN for start, length in spans for n in range(length)]
        rows = [bar(k, t, *pair) for t, price in zip(times, prices, strict=True)
                for k, pair in zip(keys, price, strict=True) if pair]
        plan = Planner(requests, {}, limits)
        result = ledger.compare(f, spans, replay.scope(times[0], times[warm], times[-1], lag), keys,
                                rows, requests, ceiling, capital, fixed, rate, slip, policy=plan)
        return plan, result

    def flags(prices, intents, expected, fee=1, spans=None):
        plan, result = run([[(p*UNIT,)] if p else [None] for p in prices],
                           {(i, 1): q*UNIT for i, q in intents.items()}, fixed=fee*UNIT, spans=spans)
        assert ''.join(row.split()[-1][0] for row in result[1] if row.startswith('H ')) == expected
        return plan

    flags([1, 1, 20, 0, 20, 5], {1: 1}, 'FTTTFF')
    flags([1, 1, 0, 20, 0], {1: 1}, 'FFTTT')
    flags([1, 1, 20, 0, 0, 5], {1: 1}, 'FTTTFF', spans=[(START, 3), (START+DAY, 3)])
    for replacement in (2, 1, 0):
        flags([1, 1, 20, 0, 1], {1: 1, 2: replacement}, 'FTFFF')
    flags([1, 1, 8, 1, 3], {1: 1, 2: 0}, 'FFTFF', fee=2)
    # Refused, then an unusable close: publish held zero to cancel.
    plan, _ = run([[(UNIT,)], [(UNIT, MAX)], [(20*UNIT,)], [None]], {(1, 1): UNIT, (2, 1): 2*UNIT}, slip=1)
    assert plan.decisions[2, 1] == 0
    # Appreciation takes four shares above 50% of marked equity. Refuse
    # another share, then honor explicit liquidation while still in breach.
    plan, _ = run([[(UNIT,)], [(UNIT, 5*UNIT)], [(UNIT, 5*UNIT)], [(UNIT,)]],
                  {(1, 1): 4*UNIT, (2, 1): 5*UNIT, (3, 1): 0}, limits=(5000, 10000, 0, MAX))
    assert (2, 1) not in plan.decisions and plan.decisions[3, 1] == 0
    assert 'EXISTING_BREACH' in plan.history[1][-1][1]
    # No free purchases even when notional rounds down to zero. A missing
    # opening across a calendar pause must not create a refusal either.
    plan, _ = run([[(1,)]], {(1, 1): 1}, fixed=0, limits=(10000, 10000, 10000, MAX))
    assert not plan.decisions
    flags([1, 1, 0, 5], {1: 1}, 'FFFF', spans=[(START, 2), (START+70*MIN, 2)])
    pair = [[(UNIT,), (UNIT,)]]*4
    run(pair, {(1, 1): UNIT, (2, 1): 0, (2, 2): MAX}, keys=(a, b), capital=2*UNIT)
    run(pair, {(1, 1): MAX, (1, 2): MAX}, keys=(a, b), limits=(5000, 6000, 0, 4*UNIT),
        capital=10*UNIT+1, rate=5000, slip=200, fixed=1, ceiling=5*UNIT)
    run(pair, {(1, 1): MAX, (1, 2): MAX}, keys=(a, b), limits=(9000, 9000, 5001, MAX),
        capital=10*UNIT+1, rate=5000, slip=200, fixed=1, ceiling=5*UNIT)
    run(pair, {(1, 1): 1, (2, 2): 1}, keys=(a, b), capital=5, fixed=0, warm=1)
    run([[(UNIT,)], [(UNIT,)]], {(1, 1): MAX}, capital=10*UNIT, fixed=1, limits=(10000, 10000, 0, MAX))
    run([[(1,)], [(1,)], [(1,)]], {(1, 1): 1, (2, 1): 2}, capital=1, fixed=1)
    run([[(MAX,)]], {(1, 1): MAX}, capital=10**35, fixed=10**28, rate=10000)
    run([[(UNIT,), (UNIT,)], [None, (UNIT,)], [(20*UNIT,), (UNIT,)]],
        {(1, 1): 9*UNIT, (2, 1): 0, (2, 2): MAX}, keys=(a, b))
    # Retained purchase has no representable adjusted close. It blocks B even
    # with spare cash and exposure. No actual opening uses the extreme close.
    run([[(UNIT,), (UNIT,)], [(UNIT, MAX), (UNIT,)], [(20*UNIT,), (UNIT,)]],
        {(1, 1): 1, (2, 2): UNIT}, keys=(a, b), slip=1, lag=604800, capital=1000*UNIT)
    # Perturb only one field of a future observation. Before an opening can
    # settle, even its presence is invisible; HLCV wait for actual release.
    spans, req, keys, rows, _, *settings = ledger.worked()
    row = next(r for r in rows if r[1] == 'B' and r[7] == replay.stamp(START+4*MIN))
    wide = (*row[:9], 30*UNIT, UNIT, *row[11:])
    requests = {(2, 2): 3*UNIT, (2, 1): 6*UNIT}
    baseline = None
    for index, value in [(8, 20), (8, 25), (9, 31), (10, 2), (11, 23), (12, 9), (None, None)]:
        changed = [r for r in rows if r != row]
        if index:
            changed.append((*wide[:index], value*UNIT, *wide[index+1:]))
        policy = Planner(requests, {(2, 1): 2}, (6000, 9000, 1000, 10*UNIT))
        result = ledger.compare(f, spans, req, keys, changed, requests, *settings, policy=policy)
        if baseline is None:
            baseline = result
        n = 2 if index in (None, 8) else 4
        assert baseline[1][:9*n] == result[1][:9*n]
        assert [x for x in result[2] if x.startswith('D ')] == [x for x in baseline[2] if x.startswith('D ')]
    print('worked A-D, costs, ties, unknowns, refusals and six independent perturbations passed')


def generated(f):
    rng = random.Random(5005)
    evidence, financial = hashlib.sha256(), hashlib.sha256()
    counts = [0]*5
    for case in range(2000):
        start = START+case*DAY
        spans = [(start, 5), (start+70*MIN, 3), (start.replace(hour=23, minute=59), 3), (start+2*DAY, 3)]
        times = [t+n*MIN for t, length in spans for n in range(length)]
        keys = [replay.key('S%02d' % j) for j in range(32 if case < 2 else rng.randint(1, 5))]
        rows, requests, ranks = [], {}, {}
        for i, t in enumerate(times, 1):
            for j, key in enumerate(keys, 1):
                if rng.random() < [1, .8, .5, .2, .9][case % 5]:
                    rows.append(bar(key, t, rng.randint(10000, 60*UNIT), rng.randint(1, 30*UNIT)))
                if rng.random() < .6:
                    requests[i, j] = rng.choice([0, 1, UNIT, MAX, rng.randint(1, 6*UNIT)])
                    ranks[i, j] = rng.choice([0, 0, 1, 2, 2147483647])
        rng.shuffle(keys)
        limits = (rng.randint(1000, 10000), rng.randint(4000, 10000), rng.randint(0, 3000), rng.choice([MAX, 3*UNIT]))
        plan = Planner(requests, ranks, limits)
        req = replay.scope(start, times[case % 3], times[-1], rng.choice([0, 59, 60, 61, 120, 604800]))
        result = ledger.compare(f, spans, req, keys, rows, requests, rng.choice([MAX, 2*UNIT]),
                                rng.randint(10, 200)*UNIT, rng.choice([0, 1, UNIT]), rng.randint(0, 10000),
                                rng.randint(0, 9999), forward=bool(case % 2), policy=plan)
        financial.update(result[0].encode())
        evidence.update(('\n'.join(result[1])+'\n').encode())
        for _, _, _, _, lines in plan.history:
            positions = [row.split() for row in lines[1:]]
            conditions = [sum(r[8] != dec(0) for r in positions) >= 2, any(r[7] == 'STALE' for r in positions),
                          any(r[5] == '1' for r in positions), any(r[2] != dec(0) for r in positions)]
            for k, yes in enumerate(conditions+[all(conditions)]):
                counts[k] += yes
    print('seed 5005, 2000 scenarios per backend; multi-pending stale refused held combined', *counts)
    print('callback', evidence.hexdigest(), 'financial', financial.hexdigest())
    assert counts == [4520, 11884, 3314, 14040, 277]
    assert evidence.hexdigest() == '199a7b16f7a408c320acf35c2569821665b170907b90e542c48df5389b8e5277'
    assert financial.hexdigest() == '4402f52ab868b85bb96b9eba14f4e7135f1c3794dcb1193d4d0334aa3e26d74c'


if __name__ == '__main__':
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as directory:
        fixture = replay.Fixture(Path(directory))
        if '--diagnostics-only' not in sys.argv:
            controls(fixture)
        diagnostics(fixture)
        if '--controls' not in sys.argv:
            adversarial(fixture)
            grid(fixture)
            generated(fixture)
