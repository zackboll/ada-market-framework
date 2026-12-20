# SPDX-License-Identifier: Apache-2.0
"""Independent chronological ledger. All numeric inputs are integer ticks."""
from fractions import Fraction
from math import ceil, floor
import datetime as dt
import hashlib
import os
from pathlib import Path
import random
import re
import subprocess
import sys
import tempfile

import minute_oracle as ideal

replay, sql = ideal.replay, ideal.sql
ROOT, START, MIN, DAY = ideal.ROOT, ideal.START, ideal.MIN, ideal.DAY
UNIT, MAX = ideal.UNIT, ideal.MAX
sql.PROBE = ROOT / 'build/bin/minute_portfolio_probe'
sql.AUDIT = ROOT / 'build/obj/portfolio_minute_probe/audit.so'
GOLDEN = Path(__file__).with_name('minute_portfolio.golden')


def once(source, old, new):
    if source.count(old) != 1:
        raise AssertionError((old, source.count(old)))
    return source.replace(old, new)


def audit_settings(source):
    # Keep declarations and nested closures, not just the statement parts.
    code = ' '.join(re.sub(r'"(?:[^"]|"")*"|--[^\n]*', ' ', source.lower()).split())
    paths = {
        'run': '(standalone (input, self, settings, null));',
        'run_with_account': "return standalone (input, self, settings, notify'access);",
        'standalone': 'return execute (input, input.all, [(1, 1, m.totals (input.all).releases)], settings, false, '
                      "create'access, prepare'access, null, null, inspect'access);",
        'run_segmented': "return execute (live'access, input, plan, settings, true, null, prepare, fixed, aware, inspect);",
        'execute': 'data.settings := settings;',
    }
    for name, forwarding in paths.items():
        start = 'function ' + name + ' ('
        end = 'function run_with_account (' if name == 'run' else 'end ' + name + ';'
        assert code.count(start) == code.count(end) == 1, name
        scope = code.split(start)[1].split(end)[0]
        scope = once(scope, 'settings : configuration', '')
        if name == 'execute':
            check = 'check_configuration (input.all, settings);'
            assert scope.index(check) < scope.index(forwarding) < scope.index('prepare (i);')
            # Calls inside declarations are nested in Lifetime/Capture. No
            # dispatch may be inserted in the outer body before admission.
            assert 'end lifetime; begin ' + forwarding in scope
            assert 'begin ' + check + ' return item : result do' in scope
            scope = once(scope, check, '')
            for owned in ('account.config := data.settings;', 'intent.target > data.settings.ceiling',
                          'stats.final.equity - data.settings.starting_capital',
                          'r.run (driver, releases, data.settings.ceiling,'):
                assert owned in scope, owned
            scope = once(scope, forwarding, '')
            scope = re.sub(r'\bdata\.settings\b', '', scope)
        else:
            scope = once(scope, forwarding, '')
        assert not re.search(r'\bsettings\b', scope), 'caller settings read in ' + name


def check_settings_ownership():
    source = (ROOT / 'backtest/src/market-backtest-intraday-portfolios.adb').read_text()
    audit_settings(source)
    for anchor in ('Standalone (Input, Self, Settings, null)',
                   'On_Account_Release (Self, Batch, Account, Decisions);',
                   'Play (Self, Notify);', 'Check_Plan (Input, Plan);',
                   'Active : S.Strategy\'Class := Fixed (Current);',
                   'Active : Account_Strategy\'Class := Aware (Current);',
                   'Account.Config := Data.Settings;', 'Warm.Config := Data.Settings;',
                   'S.Start (Self);', 'S.Finish (Self, Outcome);', 'Single (Play\'Access);',
                   'On_Account_Release (Active, Batch, Account, Decisions);',
                   'Prepare (I);', 'Stats.Net_Profit := Stats.Final.Equity - Data.Settings.Starting_Capital;'):
        if anchor.startswith('Standalone'):
            fault = anchor.replace('Settings', '(if Settings.Ceiling > 0.0 then Settings else Settings)')
        elif anchor.startswith('Active'):
            fault = 'Bad : constant Configuration := Settings; ' + anchor
        else:
            fault = 'pragma Assert (Settings.Ceiling >= 0.0); ' + anchor
        mutant = once(source, anchor, fault)
        try:
            audit_settings(mutant)
        except AssertionError:
            continue
        raise AssertionError('undetected caller read: ' + anchor)


def dec(x):
    return ('-' if x < 0 else '') + ideal.decimal(abs(x))


def bar(k, t, price, close=None):
    close = close if close is not None else price
    return (*k, replay.stamp(t), price, max(price, close), min(price, close), close, UNIT)


def wire(fields):
    return ''.join(f'{len(v)}:{v}' for v in map(str, fields))


def affordable(cash, close, fixed, rate, slip, limit):
    # Invert the two half-even roundings separately. For maximum notional v,
    # 2*q*price may reach (2*v+1)*UNIT exactly iff v is even. Likewise the
    # fee must round to at most cash-fixed-v. Correct the continuous bound
    # by at most one tick; no search over shares or Ada output.
    budget = cash - fixed
    if cash <= 0 or budget < 0:
        return 0
    v = budget*10000//(10000+rate)
    if v+1+round(Fraction((v+1)*rate, 10000)) <= budget:
        v += 1
    price = ceil(Fraction(close*(10000+slip), 10000))
    return min(limit, ((2*v+1)*UNIT-v%2)//(2*price))


def oracle(doc, req, keys, rows, script, ceiling, capital, fixed, rate, slip, policy='plain'):
    keys = sorted(keys)
    slots = range(1, len(keys)+1)
    times = [x for x in replay.schedule(doc) if req[0] <= replay.stamp(x[2]) <= req[2]]
    index = {r[:8]: r[8:] for r in rows}
    data, meta, releases = {}, {}, {}
    clock, callbacks, evidence, events = [], [], [], []
    for i, (ordinal, day, t) in enumerate(times, 1):
        available = releases[i] = t + dt.timedelta(seconds=60+req[3])
        label = replay.stamp(t)
        stage = 'WARM_UP' if label < req[1] else 'EVALUATION'
        meta[i] = f'{i} {day} {ordinal} {label} {replay.stamp(available)} {stage}'
        callbacks.append('C '+meta[i])
        clock.extend([(available, 'release', i), (t, 'opening', i)])
        for j, k in enumerate(keys, 1):
            r = index.get((*k, label))
            if r:
                data[i, j] = r
            callbacks.append('K '+' '.join(k)+' '+(sql.bar_csv((*k, label, *r)) if r else '-'))
    header = ['market-portfolio-minute-v1', replay.oracle(doc, req, keys, rows)[0],
              'CASH_CONSTRAINED_NEXT_ELIGIBLE_MINUTE_OPEN', 'weighted-average-usd-v1',
              dec(capital), dec(ceiling), dec(fixed), rate, slip, len(keys),
              *(v for k in keys for v in k), len(times)]
    cash = capital
    shares, basis, gains, values = [dict.fromkeys(slots, 0) for _ in range(4)]
    purchases = sales = fees = slippage = stale_held = stale_flat = 0
    curve, records, retained = [], [], []
    planner = callable(policy)
    if planner or policy in ('worked', 'resize'):
        assert not script
        script = {}

    def origin(j, when=None):
        return max((i for i, slot in script if slot == j and (when is None or releases[i] < when)), default=0)

    def intent(i, j):
        return [i, dec(script[i, j])] if i else [0]

    def product(p, q):
        return round(Fraction(p*q, UNIT))

    def account():
        mv, cost = sum(values.values()), sum(basis.values())
        assert cash >= 0 and cash == capital+sales-purchases-fees
        assert cash+mv == capital+sum(gains.values())+mv-cost
        return list(map(dec, [cash, cost, sum(gains.values()), mv-cost, mv, cash+mv,
                              fees, slippage, purchases, sales]))

    def prior(n, j):
        if not n:
            return ['-']
        return [n, *meta[n].split()[3:5], dec(script[n, j])]

    def refused(i, j):
        # Look back only through the independent event prefix. Matching the
        # accepted release, not quantity, excludes even identical replacements.
        n = origin(j, releases[i])
        return bool(n and script[n, j] != shares[j] and any(
            event[1:4] == ('INSUFFICIENT_CASH', j, n) for event in events))

    def snapshot(i):
        result = [['A', meta[i], len(keys), header[2], *header[4:9], *account()]]
        for j in slots:
            old = origin(j, releases[i])
            pending = old if old and script[old, j] != shares[j] else 0
            m = max((n for n, slot in data if slot == j and n <= i), default=0)
            mark = [meta[m], dec(data[m, j][3]), str(m != i).upper()] if m else ['-']
            result.append(['H', j, *keys[j-1], dec(shares[j]), dec(basis[j]), dec(gains[j]),
                           dec(values[j]), dec(values[j]-basis[j]), *prior(old, j), *prior(pending, j), *mark,
                           str(refused(i, j)).upper()])
        return [' '.join(map(str, line)) for line in result]

    def decide(i):
        def increase(j):
            return shares[j]+affordable(cash, data[i, j][3], fixed, rate, slip, ceiling-shares[j])
        if policy == 'resize':
            for j in slots:
                if (i, j) in data:
                    script[i, j] = increase(j) if i % 4 else 0
        elif policy == 'worked':
            if i == 2:
                script[i, 2] = (cash+sum(values.values()))*3*UNIT//(5*data[i, 2][3])
                script[i, 1] = 66*UNIT**2//data[i, 1][3]
            elif i == 3 and refused(i, 2) and not shares[2] and script[2, 2] > 0:
                script[i, 2] = increase(2)
            elif i == 4 and shares[2]:
                script[i, 1] = 24*UNIT**2//data[i, 1][3]
            elif i == 5 and shares[2] and gains[1] > 0:
                script[i, 2] = 0
            elif i == 10:
                script[i, 1] = 0

    for instant, kind, i in sorted(clock):
        record = [kind, i]
        records.append(record)
        if kind == 'opening':
            ordinal, day, _ = times[i-1]
            record += [day, ordinal, replay.stamp(instant)]
            proposals = []
            for j in slots:
                n = origin(j, instant)
                delta = script[n, j]-shares[j] if n else 0
                if (i, j) not in data or delta:
                    proposals.append((0 if (i, j) not in data else (1 if delta < 0 else 2), j, n if delta else 0, delta))
            for priority, j, n, delta in sorted(proposals):
                before, funds, cost = shares[j], cash, basis[j]
                released = profit = 0
                outcome, proposal = 'MISSING_OPENING', []
                if priority:
                    raw = data[i, j][0]
                    buy = delta > 0
                    price = (ceil if buy else floor)(raw*(1+Fraction(slip if buy else -slip, 10000)))
                    assert 0 < price <= MAX
                    q = abs(delta)
                    value = product(price, q)
                    fee = fixed+round(Fraction(rate*value, 10000))
                    drag = abs(value-product(raw, q))
                    new_cash = cash-product(price, delta)-fee
                    fill = new_cash >= 0
                    outcome = 'FILLED' if fill else 'INSUFFICIENT_CASH'
                    proposal = ['BUY' if buy else 'SELL', *map(dec, [q, raw, price, value, fee, drag,
                                                                      fee*fill, drag*fill])]
                    if fill:
                        cash = new_cash
                        fees += fee
                        slippage += drag
                        shares[j] += delta
                        if buy:
                            purchases += value
                            basis[j] += value+fee
                        else:
                            sales += value
                            released = round(Fraction(cost*q, before))
                            basis[j] -= released
                            profit = value-fee-released
                            gains[j] += profit
                        assert shares[j] or not basis[j]
                event = [outcome, j, *intent(n, j), *proposal,
                         *map(dec, [before, shares[j], funds, cash, cost, basis[j], released, profit])]
                record.extend(event)
                events.append((i, *event))
        else:
            stage = meta[i].split()[-1]
            record += [replay.stamp(instant), stage]
            evidence.append('M '+meta[i])
            held = flat = 0
            for j in slots:
                n = max((m for m, slot in data if slot == j and releases[m] <= instant), default=0)
                record.append(n)
                if n:
                    close = data[n, j][3]
                    record += [dec(close), 'fresh' if n == i else 'stale']
                    held += n != i and shares[j] > 0
                    flat += n != i and shares[j] == 0
                    values[j] = product(close, shares[j])
                else:
                    assert not shares[j]
            if policy != 'plain':
                retained.extend(snapshot(i))
            if planner:
                marks = {j: max((n for n, slot in data if slot == j and n <= i), default=0) for j in slots}
                last = {j: script.get((origin(j, instant), j)) for j in slots}
                retained.extend(policy(i, meta[i], cash, shares, values, basis, last, marks,
                                       {j: data[m, j][3] if m else 0 for j, m in marks.items()},
                                       {j: refused(i, j) for j in slots}, script, ceiling, fixed, rate, slip))
            if stage == 'EVALUATION':
                decide(i)
                stale_held += held
                stale_flat += flat
                record += account()+[held, flat]+[dec(script[i, j]) if (i, j) in script else '' for j in slots]
                curve.append((i, cash+sum(values.values())))
            for j in slots:
                if (i, j) in script:
                    evidence.append(f'D {i} {j} {dec(script[i, j])}')
                n = max((m for m, slot in data if slot == j and releases[m] <= instant), default=0)
                if n:
                    evidence.append(f'P {j} {meta[n]} {dec(data[n, j][3])} {str(n != i).upper()}')
    evidence.extend(f'V {i} {dec(v)}' for i, v in curve)
    final = ['final']
    unresolved = 0
    for j in slots:
        n = origin(j)
        pending = n if n and script[n, j] != shares[j] else 0
        unresolved += bool(pending)
        final += [*map(dec, [shares[j], basis[j], gains[j], values[j], values[j]-basis[j]]),
                  *intent(n, j), *intent(pending, j)]
    counts = [len(times)-len(curve), len(curve), len(keys)*len(times), len(data), len(script),
              *(sum(e[1] == 'FILLED' and e[5] == side for e in events) for side in ('BUY', 'SELL')),
              *(sum(e[1] == x for e in events) for x in ('INSUFFICIENT_CASH', 'MISSING_OPENING')),
              len(events), unresolved, stale_held, stale_flat]
    final += counts+account()+[dec(curve[-1][1]-capital)]
    trace = wire(header)+''.join(map(wire, records))+wire(final)
    if retained:
        width = len(keys)+1
        factor = 2 if planner else 1
        callbacks = [line for n in range(0, len(callbacks), width)
                     for line in callbacks[n:n+width]+retained[n*factor:(n+width)*factor]]
        evidence.extend(retained)
    return trace, callbacks, evidence, events, records, curve, final


def compare(f, spans, req, keys, rows, script, ceiling=MAX, capital=10**35, fixed=0, rate=0, slip=0,
            forward=False, page=8, failure=None, policy='plain', performance=None):
    doc = replay.calendar(spans)
    f.load(doc, req, keys, rows, replay.LIMITS[:-1] + [page])
    n = sum(req[0] <= replay.stamp(t) <= req[2] for _, _, t in replay.schedule(doc))
    with f.path.open('a') as out:
        print(dec(ceiling), dec(capital), dec(fixed), rate, slip, int(forward), 0, n, sep='\n', file=out)
        for i in range(1, n+1):
            for j in range(1, len(keys)+1):
                print(dec(script[i, j]) if (i, j) in script else '-1.0', file=out)
        if callable(policy):
            policy.write(out, n, len(keys))
        elif policy != 'plain' or performance:
            print(policy, file=out)
        if performance:
            print(getattr(performance, 'request', 'performance'), file=out)
    if failure:
        f.run('memory', failure)
        f.run('capture', failure)
        return
    result = oracle(doc, req, keys, rows, {} if callable(policy) else script, ceiling, capital, fixed, rate, slip, policy)
    trace, callbacks, evidence, events = result[:4]
    expected = ['admitted', *callbacks, trace, hashlib.sha256(trace.encode('ascii')).hexdigest(), *evidence]
    actual = [('memory', f.run('memory'))]
    with sql.audited(f.db, f.path, 'db', shifted_clock=True) as (proc, changes, _):
        sql.receive(changes, b'C')
        proc.stdin.write('run\n')
        proc.stdin.flush()
        actual.append(('sqlite', sql.completed(proc).splitlines()))
    for backend, output in actual:
        if performance:
            analytics = [row for row in output if row.startswith('@')]
            performance(backend, analytics, result)
            output = [row for row in output if not row.startswith('@')]
        for line, (a, b) in enumerate(zip(output, expected, strict=True)):
            if a != b:
                if getattr(policy, 'diagnostic', None) and b.startswith('R '):
                    got, want = a.split(), b.split()
                    if got[:24] == want[:24]:
                        missing = sorted(set(want[24:])-set(got[24:]))
                        extra = sorted(set(got[24:])-set(want[24:]))
                        raise AssertionError(f'{policy.diagnostic} reasons missing={missing} extra={extra}')
                pos = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                raise AssertionError(('trace mismatch', backend, req[0], line, pos, a[pos:pos+50], b[pos:pos+50]))
    if policy in ('plain', 'parity') and capital == 10**35 and fixed == rate == slip == 0:
        # Same economics, not necessarily the same ordering within one opening.
        old = ideal.oracle(doc, req, keys, rows, script, ceiling)[-1]
        assert sorted((e[0], e[2], e[3], e[-2], e[-1]) if e[1] == 'fill' else (e[0], e[2], e[3])
                      for e in old) == sorted((e[0], e[2], e[3], e[-8], e[-7]) if e[1] == 'FILLED'
                                              else (e[0], e[2], e[3]) for e in events)
    return result


def worked():
    a, b = replay.key('A'), replay.key('B')
    rows = [bar(k, START+i*MIN, o*UNIT, c*UNIT) for k, opens, closes in
            [(a, [10,10,0,10,10,12,12,13,13,13], [10,11,0,12,13,12,12,13,13,13]),
             (b, [20,20,20,20,20,20,20,0,22,22], [20,20,21,21,22,19,18,0,22,22])]
            for i, (o, c) in enumerate(zip(opens, closes)) if o]
    return ([(START, 10)], replay.scope(START, START+MIN, START+9*MIN, 60), [b, a], rows,
            {(2, 1): 6*UNIT, (2, 2): 3*UNIT, (4, 1): 2*UNIT, (5, 2): 0, (10, 1): 0},
            10*UNIT, 100*UNIT, UNIT, 0, 0)


def hand(f, policy='plain'):
    from functools import partial
    controls(f, partial(compare, policy=policy))


def controls(f, compare):
    args = worked()
    trace, _, _, events, records, curve, final = compare(f, *args)
    raw = trace.encode('ascii')
    print('golden', len(raw), hashlib.sha256(raw).hexdigest(), flush=True)
    assert hashlib.sha256(raw).hexdigest() == '85fc351754ed5f321398688fd28fbeeba7faa199097878b30c1ade35205d049e'
    assert raw == GOLDEN.read_bytes()
    assert [v for _, v in curve] == [x*UNIT for x in [100,105,111,117,106,114,116,116,116]]
    assert [e[-5] for e in events] == [dec(x*UNIT) for x in [100,39,39,39,86,25,25,90]]
    assert events[4][-2] == '40.66666667' and events[-1][-2] == '61.00000000'
    assert final[-24:-11] == [1,9,20,18,5,2,2,2,2,8,1,1,1]
    assert final[-11:] == ['90.00000000','20.33333333','10.33333333','5.66666667','26.00000000',
                           '116.00000000','4.00000000','0.00000000','120.00000000','114.00000000','16.00000000']
    assert compare(f, *args, forward=True)[0] == trace
    # Perturb each unreleased bar separately. Includes fills occurring before
    # their own closes. Compare verified record bytes, not the global digest.
    for index, r in enumerate(args[3]):
        changed = args[3].copy()
        changed[index] = (*r[:9], r[9]+2, r[10]-1, r[11]+1, r[12]+3)
        other = compare(f, *args[:3], changed, *args[4:])
        seq = 1+int((dt.datetime.fromisoformat(r[7])-START)/MIN)
        cut = next(i for i, row in enumerate(records) if row[:2] == ['release', seq])
        assert records[:cut] == other[4][:cut] and trace != other[0]
    a, b = replay.key('A'), replay.key('B')

    def simple(prices, targets, **kw):
        n = len(prices[0])
        keys = [a, b][:len(prices)]
        rows = [bar(k, START+i*MIN, p) for k, ps in zip(keys, prices) for i, p in enumerate(ps) if p]
        return compare(f, [(START, n)], replay.scope(START, START, START+(n-1)*MIN, 0), keys, rows, targets, **kw)

    _, _, _, trades, _, _, end = simple([[UNIT, UNIT, 100*UNIT, 110*UNIT]], {(1,1): UNIT, (2,1): 0},
                                        capital=200*UNIT, fixed=UNIT//2, rate=100, slip=100)
    assert trades[0][8:11] == ('101.00000000','101.00000000','1.51000000') and trades[0][-5] == '97.49000000'
    assert trades[1][8:11] == ('108.90000000','108.90000000','1.58900000')
    assert end[-11] == end[-6] == '204.80100000' and end[-9] == '4.80100000'
    assert end[-5:-3] == ['3.09900000', '2.10000000']
    # Exact funding, one tick short, later slot sells to finance earlier slot.
    pair = [[UNIT]*8]*2
    # Repeating a deferred target must not mistakenly satisfy it.
    simple(pair, {(1,1): UNIT, (2,1): UNIT}, capital=UNIT-1)
    simple(pair, {(1,2): UNIT, (2,2): 0, (2,1): UNIT}, capital=UNIT)
    simple(pair, {(1,1): UNIT, (1,2): UNIT, (2,2): UNIT-1, (4,2): 0}, capital=UNIT)
    simple(pair, {(1,1): UNIT, (3,1): 0}, capital=UNIT-1)
    simple([[1]*6], {(1,1): 1, (2,1): 0}, fixed=10, capital=10)
    simple([[1,1,1,3,5,7,9,11]], {(i,1): i*UNIT//2 for i in range(1,7)}, fixed=1)
    simple([[UNIT+1]*12], {(i,1): q for i,q in enumerate([1,UNIT,UNIT+9,UNIT+3,UNIT,11,7,2,1,0],1)},
           fixed=13, rate=5000, slip=1)
    simple([[UNIT]*5], {(1,1): MAX, (2,1): 0}, fixed=10**28, rate=10000, slip=9999)
    simple([[MAX]*6], {(1,1): MAX, (2,1): 0})
    simple([[UNIT]*4], {(1,1): 0}, ceiling=0)
    simple([[MAX]*4], {(1,1): MAX}, capital=1, slip=1, failure='INVALID_EXECUTION_PRICE')
    simple([[1]*4], {(1,1): UNIT, (2,1): 0}, slip=1, failure='INVALID_EXECUTION_PRICE')
    # Several releases in a break, then an absent opening and all-missing release.
    spans = [(START,3), (START+90*MIN,4)]
    compare(f, spans, replay.scope(START,START,START+93*MIN,120), [a],
            [bar(a,t,UNIT) for _,_,t in replay.schedule(replay.calendar(spans)) if t != START+90*MIN],
            {(1,1): 1, (2,1): 0, (3,1): 2})


def account_controls(f):
    args = list(worked())
    args[4] = {}  # neither simulator receives any expected targets
    result = compare(f, *args, policy='worked')
    trace, callbacks, decisions, trades, _, curve, final = result
    assert 'D 3 2 1.80952380' in decisions
    assert [21*q+UNIT for q in (180952380, 180952381)] == [3899999980, 3900000001]
    assert [v for _, v in curve] == [10000000000, 10500000000, 11180952380, 11461904760,
                                     10719047620, 11161904760]+[11361904760]*3
    assert final[-11:] == ['87.61904760', '20.33333333', '7.95238093', '5.66666667', '26.00000000',
                           '113.61904760', '4.00000000', '0.00000000', '96.19047600', '87.80952360', '13.61904760']
    assert trace.encode() == GOLDEN.with_name('minute_account.golden').read_bytes()
    assert callbacks == GOLDEN.with_name('minute_account.callbacks').read_text().splitlines()
    assert [e[0] for e in trades if e[1] == 'FILLED'] == [5, 6, 7, 9]
    args[7] = 2*UNIT
    other = compare(f, *args, policy='worked')
    assert 'D 3 2 1.71428571' in other[2]
    assert other[-1][-11:] == ['83.42857142', '20.66666667', '4.09523809', '5.33333333', '26.00000000',
                               '109.42857142', '8.00000000', '0.00000000', '94.28571420', '85.71428562', '9.42857142']
    for wire_image in (trace, other[0]):
        print('dynamic', len(wire_image), hashlib.sha256(wire_image.encode()).hexdigest(), flush=True)
    args[7] = UNIT
    for rate, slip in [(100, 0), (0, 100), (100, 100)]:
        costed = compare(f, *args[:-2], rate, slip, policy='worked')
        assert 'D 3 2 1.80952380' not in costed[2]
    # B opens at $23 instead of $20. The $21 estimate no longer fits.
    rows = [bar(r[:7], START+5*MIN, 23*UNIT, r[11]) if r[1] == 'B' and r[7] == replay.stamp(START+5*MIN)
            else r for r in args[3]]
    gap = compare(f, *args[:3], rows, *args[4:], policy='worked')
    assert gap[3][3][:5] == (6, 'INSUFFICIENT_CASH', 2, 3, '1.80952380')

    # Widen ranges first so each perturbation changes exactly one valid
    # market field. Compare all verified accounts and targets strictly before
    # that field becomes knowable, never the future-dependent replay digest.
    rows = [(*r[:9], r[9]+10, r[10]-10, *r[11:]) for r in args[3]]
    original = compare(f, *args[:3], rows, *args[4:], policy='worked')
    for j, row in enumerate(rows):
        seq = 1+int((dt.datetime.fromisoformat(row[7])-START)/MIN)
        for field in range(8, 13):
            altered = rows.copy()
            altered[j] = (*row[:field], row[field]+1, *row[field+1:])
            changed = compare(f, *args[:3], altered, *args[4:], policy='worked')
            count = max(0, seq-(3 if field == 8 else 1))
            assert changed[0] != original[0] and changed[1][:6*count] == original[1][:6*count]
            def prefix(run):
                return [s for s in run[2] if s.startswith('D ') and int(s.split()[1]) <= count]
            assert prefix(changed) == prefix(original)

    # Buy at a cheaper opening, then size an additional purchase with a
    # positive holding. Repeating a satisfied target refreshes its origin.
    a = replay.key('A')
    rows = [bar(a, START+i*MIN, price*UNIT, 10*UNIT) for i, price in enumerate([10, 10, 5, 10, 10])]
    small = ([(START, 5)], replay.scope(START, START, START+4*MIN, 0), [a], rows)
    add = compare(f, *small, {}, 20*UNIT, 100*UNIT, policy='resize')
    assert 'D 3 1 15.00000000' in add[2]
    compare(f, *small, {(1, 1): UNIT, (2, 1): UNIT, (4, 1): 0}, policy='parity')
    compare(f, *small[:3], [], {}, policy='parity')
    deferral_controls(f)


def deferral_controls(f):
    def flags(result, slot):
        return ''.join(s.split()[-1][0] for s in result[1] if s.startswith(f'H {slot} '))

    # Vary just B's opening inside the same wide high/low range. No
    # difference until the tie at 14:34. No decision can see the price.
    spans, req, keys, rows, _, *settings = worked()
    opening = replay.stamp(START+4*MIN)
    def change(price, policy='parity', calendar=spans):
        changed = []
        for r in rows:
            if r[7] == opening and calendar != spans:
                continue
            if r[1] == 'B' and r[7] == opening:
                if price:
                    changed.append((*r[:8], price*UNIT, 55*UNIT, 19*UNIT, *r[11:]))
            else:
                changed.append(r)
        script = {} if policy == 'worked' else {(2, 2): 3*UNIT}
        return compare(f, calendar, req, keys, changed, script, *settings, policy=policy)

    declined, filled, missing = change(50), change(20), change(None)
    pause = change(None, calendar=[(START, 4), (START+5*MIN, 5)])
    for other in (filled, missing, pause):
        assert declined[1][:12] == other[1][:12]
        assert [s for s in other[2] if s.startswith('D ')] == ['D 2 2 3.00000000']
        assert flags(other, 2)[:3] == 'FFF'
    assert flags(declined, 2)[:4] == 'FFTF'
    assert missing[1][:18] == pause[1][:18]
    assert declined[1][12:17] == missing[1][12:17]
    assert declined[1][17].rsplit(' ', 1)[0] == missing[1][17].rsplit(' ', 1)[0]
    waiting = change(None, 'worked')
    assert flags(waiting, 2)[:4] == 'FFFT'  # First attempt one minute later.
    assert not any(s.startswith('D 3 ') for s in waiting[2])

    # Single slot, zero lag: opening 3 settles before callback 2. A zero
    # price below represents a missing observation, never an admitted bar.
    key = replay.key('A')
    def check(prices, intents, expected, capital=10, fee=1, overnight=False):
        calendar = ([(START, 3), (START+DAY, len(prices)-3)] if overnight else [(START, len(prices))])
        labels = [t+i*MIN for t, count in calendar for i in range(count)]
        bars = [bar(key, t, p*UNIT) for t, p in zip(labels, prices) if p]
        result = compare(f, calendar, replay.scope(START, START, labels[-1], 0), [key], bars,
                         {(i, 1): q*UNIT for i, q in intents.items()}, 10*UNIT, capital*UNIT, fee*UNIT,
                         policy='parity')
        assert flags(result, 1) == expected, (expected, flags(result, 1))
        return result

    check([1, 1, 20, 0, 20, 5], {1: 1}, 'FTTTFF')  # Omit, gap, retry and fill.
    check([1, 1, 0, 20, 0], {1: 1}, 'FFTTT')       # Missing first, refused at EOF.
    check([1, 1, 20, 0, 0, 5], {1: 1}, 'FTTTFF', overnight=True)
    for replacement in (2, 1, 0):  # Replace, repeat, cancel; no attempt at opening 4.
        check([1, 1, 20, 0, 1], {1: 1, 2: replacement}, 'FTFFF')
    # Buy one at $8 plus $2, leaving no cash. A $1 sale cannot pay
    # commission. Its later $3 retry succeeds without another instruction.
    sale = check([1, 1, 8, 1, 3], {1: 1, 2: 0}, 'FFTFF', fee=2)
    assert sale[3][1][1:6] == ('INSUFFICIENT_CASH', 1, 2, '0.00000000', 'SELL')
    check([1, 1, 8, 20, 0, 2], {1: 1, 2: 2, 3: 0}, 'FFTFFF')


def generated(f, feedback=False):
    rng = random.Random(4004 if feedback else 3003)
    aggregate = hashlib.sha256()
    observations = hashlib.sha256()
    legacy = hashlib.sha256()
    sized = 0
    counts = [0]*4
    for case in range(2000):
        start = START + case*DAY
        size = rng.randint(3, 9)
        spans = [(start, size), (start+(size+(0 if case%3 else 63))*MIN, 5),
                 (start.replace(hour=23, minute=59), 4), (start+3*DAY, 4)]
        labels = [t+i*MIN for t, n in spans for i in range(n)]
        lo = rng.randrange(size)
        hi = len(labels)-rng.randint(1, 4)
        warm = rng.choice([0, 1, rng.randrange(hi-lo+1)])
        lag = rng.choice([0, 1, 59, 60, 61, 119, 120, 14200, 604800])
        req = replay.scope(labels[lo], labels[lo+warm], labels[hi], lag)
        keys = [replay.key(chr(65+i), f'2024-01-0{i+1}') for i in range(rng.randint(1, 5))]
        rows, script = [], {}
        for slot, k in enumerate(keys, 1):
            for i, t in enumerate(labels):
                if rng.randrange(100) < [0, 12, 65, 90, 100][case % 5]:
                    rows.append(bar(k, t, rng.randrange(10000, 200*UNIT), rng.randrange(1, 100*UNIT)))
                    if lo+warm <= i <= hi and rng.randrange(4):
                        script[i-lo+1, slot] = rng.choice([0, 0, 1, UNIT, MAX, rng.randrange(MAX)])
        rng.shuffle(keys)
        costs = {} if case%4 == 0 else dict(
            capital=rng.choice([1, UNIT, 100*UNIT, 1000*UNIT, 10**35]),
            fixed=rng.choice([0, 1, UNIT//2, 10**28]), rate=rng.choice([0, 1, 5000, 10000]),
            slip=rng.choice([0, 1, 100, 9999]))
        policy = 'plain'
        if feedback:
            policy = 'parity'
            if case % 5 >= 3:
                policy, script = 'resize', {}
                costs.update(capital=rng.randint(10, 1000)*UNIT, fixed=rng.randint(0, 2*UNIT), ceiling=100*UNIT)
        page = rng.choice([1, 4, 16])
        trace, callbacks, evidence, events, *_ = compare(f, spans, req, keys, rows, script,
                                                       page=page, policy=policy, **costs)
        if policy == 'parity' and case % 20 in (0, 1, 2):
            plain = compare(f, spans, req, keys, rows, script, page=page, **costs)
            assert plain[0] == trace and plain[2] == evidence[:len(plain[2])]
        observations.update(('\n'.join(callbacks)+'\n').encode('ascii'))
        if feedback:
            # Removing exactly the appended H field must recover the reviewed
            # callback identity, not just the same financial trace.
            for line in callbacks:
                if line.startswith('H '):
                    line, flag = line.rsplit(' ', 1)
                    assert flag in ('TRUE', 'FALSE')
                legacy.update((line+'\n').encode('ascii'))
        decisions = [s for s in evidence if s.startswith('D ')]
        if policy == 'resize' and any(not s.endswith(' 0.00000000') for s in decisions):
            sized += 1
        aggregate.update(trace.encode('ascii'))
        counts[0] += hi-lo+1
        counts[1] += len(decisions)
        counts[2] += len(events)
        counts[3] += sum(e[1] == 'FILLED' for e in events)
    if feedback:
        print('nonzero sizing cases', sized, 'callback aggregate', observations.hexdigest())
        assert sized >= 500
        assert legacy.hexdigest() == 'f7d02d42de5d6087ba68bb94bae81d515bb81b76386403cc56e9a21ee35a5531'
        assert observations.hexdigest() == 'c17828e5b1ce18d5e0c662d06b3a2a6555f8edbd0735aaa140ba23bd9fbc564b'
        assert aggregate.hexdigest() == '1aefbc506b81969ce80b798b41f8767f1b8db4af6c12d271b1b6979639213a58'
    else:
        assert aggregate.hexdigest() == 'b7d8af6f1efa144bf962d59fb978a034e5004ec5c2b3b62831c7e4b884fdcd44'
    print('2000 per backend: releases targets events fills', *counts, 'aggregate', aggregate.hexdigest())


def boundaries(f):
    for n, width in [(100001, 1), (100000, 11), (1, 33), (31250, 32), (100000, 10)]:
        doc = replay.workload(n)
        end = list(replay.schedule(doc))[-1][2]
        f.load(doc, replay.scope(START, START, end, 0), [replay.key('S'+str(i)) for i in range(width)], [])
        with f.path.open('a') as out:
            print('2.0\n1.0\n0.0\n0\n0\n0\n0', file=out)
        p = subprocess.run([sql.PROBE, f.db, f.path, 'bench'], capture_output=True, text=True, timeout=180)
        if width > 32 or n > 100000 or width*n > 1000000:
            assert p.returncode and 'LIMIT_EXCEEDED' in p.stderr, p.stderr
        else:
            assert p.returncode == 0 and int(p.stdout.split()[4]) == n*width and int(p.stdout.split()[5]) == n, p.stderr
    print('exact and oversized geometries passed')


def benchmark(f, feedback=False):
    # Instrument the valuation call only in a temporary copy. Compare its
    # digest against two ordinary runs; never import clocks in the library.
    import shutil
    probe = ROOT / 'build/bin/portfolio-opt/minute_portfolio_probe'
    with tempfile.TemporaryDirectory(prefix='minute-profile-') as tmp:
        dest = Path(tmp)
        for folder in ('gpr', 'src', 'backtest', 'storage/interface', 'storage/sqlite/src', 'replay/src',
                       'replay/sqlite', 'strategies/src', 'sync/calendar', 'filesystem', 'sync/planner'):
            if (ROOT / folder).exists():
                shutil.copytree(ROOT / folder, dest / folder)
        body = dest / 'backtest/src/market-backtest-intraday-portfolios.adb'
        local = '            Data : Result_Data renames Item.Data.all;'
        source = once(body.read_text(), local, '            Elapsed : Time_Span := Time_Span_Zero;\n' + local)
        if feedback:
            # Measure declaration and population only, never client dispatch.
            start = 'Account : Account_Snapshot (Width);'
            stop = 'Notify (Batch, Account, Decisions);'
            source = once(source, start, 'T : constant Time := Clock; ' + start)
            source = once(source, stop, 'Elapsed := Elapsed + (Clock - T); ' + stop)
        else:
            call = 'Value_Release (Data, Batch, Released);'
            source = once(source, call, 'declare T : constant Time := Clock; begin ' + call +
                          ' Elapsed := Elapsed + (Clock - T); end;')
        end = "Accept_Batch'Access);"
        source = once(source, end, end + ' Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, '
                      "To_Duration (Elapsed)'Image);")
        body.write_text('with Ada.Real_Time; use Ada.Real_Time;\nwith Ada.Text_IO;\n' + source)
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', 'backtest/tests/portfolio_minute_probe.gpr',
                        '--subdirs=portfolio-profile', '-cargs:Ada', '-O2'], cwd=dest, check=True)
        timed = dest / 'build/bin/portfolio-profile/minute_portfolio_probe'
        print('N K stride', 'mode' if feedback else '',
              'capture ideal full encode events valuations fills deferrals bytes KiB retained hash',
              'construction' if feedback else 'value')
        for n, width in [(390,1), (1950,1), (9750,1), (100000,1), (100000,10), (31250,32)]:
            doc = replay.workload(n)
            labels = [t for _, _, t in replay.schedule(doc)]
            keys = [replay.key('S'+str(i)) for i in range(width)]
            for stride in ([1, 20] if n >= 31250 else [1]):
                rows = (bar(k, t, UNIT+1) for k in keys for t in labels[::stride])
                req = replay.scope(START, START, labels[-1], 604800 if stride > 1 else 120)
                f.load(doc, req, keys, rows, memory=False)
                with f.path.open('a') as out:
                    print('2.0', '1.75', '0', 0, 0, 0, 0, sep='\n', file=out)
                if feedback:
                    modes = ['bench', 'feedback', 'dynamic']
                    if width == 1 and stride == 1:
                        modes.append('retain')
                    for mode in modes:
                        samples = []
                        for binary in (probe, probe, timed):
                            run = subprocess.run([binary, f.db, f.path, mode], text=True, timeout=480,
                                                 capture_output=True, check=True)
                            stats = run.stdout.split()
                            samples.append(stats)
                            assert stats[4:9]+stats[10:] == samples[0][4:9]+samples[0][10:]
                            assert int(stats[5]) == n
                        assert float(run.stderr) == 0 if mode == 'bench' else float(run.stderr) > 0, mode
                        if mode == 'bench':
                            baseline = stats[-1]
                        elif mode != 'dynamic':
                            assert stats[-1] == baseline
                        print(n, width, stride, mode, *samples[0], float(run.stderr), flush=True)
                    continue
                first = None
                for binary in (probe, probe, timed):
                    run = subprocess.run([binary, f.db, f.path, 'bench'], text=True, timeout=480,
                                         capture_output=True, check=True)
                    stats = run.stdout.split()
                    if first is None:
                        first = stats
                    assert stats[-1] == first[-1] and int(stats[5]) == n
                    assert int(stats[6]) > 0 and int(stats[7]) > 0
                assert float(run.stderr) > 0
                print(n, width, stride, *first, float(run.stderr), flush=True)


if __name__ == '__main__':
    check_settings_ownership()
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='portfolio-minute-') as directory:
        fixture = replay.Fixture(Path(directory))
        if sys.argv[1:] in (['--benchmark'], ['--benchmark-account']):
            benchmark(fixture, sys.argv[1] == '--benchmark-account')
        elif sys.argv[1:] == ['--account']:
            hand(fixture, 'parity')
            account_controls(fixture)
            generated(fixture, True)
        else:
            hand(fixture)
            generated(fixture)
            boundaries(fixture)
