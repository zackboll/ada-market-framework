# SPDX-License-Identifier: Apache-2.0
"""Benchmark comparisons of the embedded executable against independent results."""
from contextlib import closing
from copy import deepcopy
from decimal import Decimal
from fractions import Fraction
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import monotonic
from urllib.parse import urlencode

import minute_comparison_oracle as paired
import minute_fixtures as fx
import minute_research_oracle as oracle
import test_research_minute as minute
from test_research_web import PREFIX, get, read_event, request, submit

ROWS, PAIR_BUDGET, BUDGET = 112, 131_072, 65_536
VIEWS = dict(paired_releases='comparison-releases', paired_sessions='comparison-sessions')
PROBE = fx.ROOT / 'build/bin/comparison_probe'
CASH = dict(mode='cash')


def shares(series, quantity):
    return dict(mode='fixed_shares', series=series, shares=quantity)


def capital(series, bps):
    return dict(mode='allocated_capital', series=series, allocation_bps=bps)


def resource(port, name, run_id, budget, **query):
    status, body = request(port, PREFIX + f'result/{name}?' + urlencode(dict(run_id=run_id, **query)), raw=True)
    assert status == 200 and len(body) <= budget, (name, status, len(body), body[:200])
    return json.loads(body), len(body)


def collect(port, summary):
    """The comparison and both complete paired views, with the replies as served."""
    run_id = summary['run_id']
    bound = {k: summary[k] for k in ('schema_version', 'run_id', 'run_sha256', 'comparison_sha256')}
    document, widest = resource(port, 'comparison', run_id, BUDGET)
    replies = [dict(kind='comparison', after=0, document=document)]
    data = dict(comparison=document['comparison'])
    for name, path in VIEWS.items():
        after, data[name] = 0, []
        while after is not None:
            page, _ = resource(port, path, run_id, PAIR_BUDGET, after=after)
            rows, extent = page['rows'], page['extent']
            assert {k: page[k] for k in bound} == bound and set(page) == {*bound, 'after', 'extent', 'rows', 'next_after'}
            assert page['after'] == after and [r['index'] for r in rows] == list(range(after + 1, after + len(rows) + 1))
            assert len(rows) == min(ROWS, extent - after)
            replies.append(dict(kind=name.removeprefix('paired_'), after=after, document=page))
            data[name] += rows
            after = page['next_after']
            assert after == (None if len(data[name]) == extent else len(data[name]))
    assert {k: document[k] for k in bound} == bound and data['comparison']['identity']['comparison_sha256'] == bound['comparison_sha256']
    return data, replies


def qualify(port, cfg, document, rows, settings, controls=True):
    run_id, data = minute.run(port, settings)
    chosen = minute.narrowed(cfg, settings)
    active = oracle.expected(chosen, document, rows)
    oracle.verify(data, active, chosen)
    found, replies = collect(port, data['summary'])
    want = paired.expected(chosen, document, rows, active)
    paired.verify(found, want, active, chosen)
    if controls:
        minute.accepted(get(port, 'configuration'), data['summary'], port, replies)
    minute.clear(port, run_id)
    return data | found, want, active, chosen


def number(text):
    return Fraction(Decimal(text))


def near(text, wanted):
    assert abs(number(text) - wanted) <= abs(wanted) * Fraction(2, 10**12), (text, wanted)


def literal():
    """The documented examples, as literal values before the oracle's."""
    with minute.fixture('a') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        data, want, active, chosen = qualify(port, cfg, document, rows, base | dict(benchmark=CASH))
        c = data['comparison']
        assert c['policy'] == CASH and c['account']['final_equity'] == '100.00000000' and c['relative']['excess_profit'] == '-1.00000000'
        assert c['execution'] == dict(outcome='cash', passive_runs=1, desired=None, decision_close=None, unresolved=None, acquisition=None,
                                      shares='0.00000000', buy_fills=0, cash_deferrals=0)
        assert c['account']['commissions'] == c['account']['modeled_slippage'] == '0.00000000'
        near(c['relative']['excess_return'], Fraction(-1, 100))
        near(c['relative']['terminal_wealth'], Fraction(99, 100))
        near(c['relative']['cumulative_return'], Fraction(-1, 100))
        reject(data, want, active, chosen)
    with minute.fixture('b') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        data, want, active, chosen = qualify(port, cfg, document, rows, base | dict(benchmark=shares(1, '0.50000000')))
        c, r = data['comparison'], data['comparison']['relative']
        assert [(p['strategy']['equity'], p['benchmark']['equity']) for p in data['paired_releases']] == [
            (f'{a}.00000000', f'{b}0000000') for a, b in zip((100, 100, 120, 110, 88, 99, 121), ('100.0', '100.0', '110.0', '105.0', '94.0', '99.5', '110.5'))]
        assert [(p['day'], p['strategy']['equity'], p['benchmark']['equity']) for p in data['paired_sessions']] == [
            ('2024-01-02', '110.00000000', '105.00000000'), ('2024-01-03', '99.00000000', '99.50000000'), ('2025-01-01', '121.00000000', '110.50000000')]
        fill = c['execution']['acquisition']
        assert (fill['opens_at'], fill['open'], fill['quantity'], fill['sequence']) == ('2024-01-02T23:59:00Z', '100.00000000', '0.50000000', 3)
        assert data['events'][0]['opens_at'] == '2024-01-02T23:59:00Z' and r['excess_profit'] == '10.50000000'
        near(r['excess_return'], Fraction(105, 1000))
        near(r['terminal_wealth'], Fraction(242, 221))
        near(r['cumulative_return'], Fraction(21, 221))
        for clock, size, where in (('releases', Fraction(20, 141), (3, 5, 7)), ('sessions', Fraction(10, 199), (4, 6, 7))):
            loss = r[clock]['maximum_drawdown']
            near(loss['fraction'], size)
            assert tuple(loss[k] for k in ('peak', 'trough', 'recovery')) == where
        for row, wanted in zip(data['paired_sessions'], (Fraction(1, 20), Fraction(-1, 21), Fraction(200, 1791)), strict=True):
            near(row['active_return'], wanted)
        reject(data, want, active, chosen)
    with minute.fixture('deferral') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        data, want, active, chosen = qualify(port, cfg, document, rows, base | dict(benchmark=capital(1, 10_000)))
        e, account = data['comparison']['execution'], data['comparison']['account']
        assert e['desired']['target'] == e['shares'] == '9.90000000' and e['decision_close'] == '10.00000000' and e['cash_deferrals'] == 1
        assert (e['acquisition']['sequence'], e['acquisition']['notional'], e['acquisition']['commission']) == (5, '99.00000000', '1.00000000')
        assert e['unresolved'] is None and account['final_cash'] == '0.00000000' and account['final_equity'] == '108.90000000'
        assert [p['benchmark']['stale_held'] for p in data['paired_releases']] == [0, 0, 0, 1, 0]
        reject(data, want, active, chosen)


def missing_data():
    """Startup order, sparse and absent instruments, every outcome, costs and lag."""
    outcomes = set()
    with minute.fixture('c') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        symbols = [s['symbol'] for s in cfg['series']]
        for series in (1, 2, 3):
            for policy in (shares(series, '2.00000000'), shares(series, '0.00000000'), shares(series, '10.00000000'), capital(series, 9_999), capital(series, 0)):
                data, want, active, chosen = qualify(port, cfg, document, rows, base | dict(benchmark=policy))
                applied = data['comparison']['policy']
                assert applied['series'] == cfg['series'][series - 1] and applied['slot'] == sorted(symbols).index(symbols[series - 1]) + 1
                outcomes.add(data['comparison']['execution']['outcome'])
        reject(*qualify(port, cfg, document, rows, base | dict(benchmark=shares(3, '2.00000000'))))
        #  Only two of three series, so that every canonical slot moves.
        data, *_ = qualify(port, cfg, document, rows, base | dict(series=[1, 3], benchmark=shares(3, '1.00000000')))
        assert data['comparison']['policy']['slot'] == 1
    with minute.fixture('long') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        for policy in (shares(1, '1.50000000'), capital(2, 10_000), shares(3, '1.00000000')):
            data, *_ = qualify(port, cfg, document, rows, base | dict(benchmark=policy))
            assert len(data['paired_releases']) > 3 * ROWS and len(data['paired_sessions']) > ROWS
            outcomes.add(data['comparison']['execution']['outcome'])
    with minute.fixture('prefix') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        for policy, outcome in ((shares(1, '1.00000000'), 'no_decision'), (shares(2, '4.00000000'), 'pending')):
            data, *_ = qualify(port, cfg, document, rows, base | dict(benchmark=policy))
            assert data['comparison']['execution']['outcome'] == outcome
    assert outcomes == {'acquired', 'zero_target', 'pending', 'no_decision'}, outcomes


def numerical():
    """Undefined values, ties, ratios beyond binary64 and single observations."""
    with minute.fixture('zero') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        data, *_ = qualify(port, cfg, document, rows, base | dict(benchmark=capital(1, 10_000)))
        r = data['comparison']['relative']
        assert [p['relative_wealth'] is None for p in data['paired_releases']] == [False] * 3 + [True] + [False] * 2
        assert [p['active_return'] is None for p in data['paired_releases']] == [False] * 4 + [True, False]
        assert r['releases']['undefined'] == 1 and r['releases']['mean'] is None and r['releases']['maximum_drawdown']['fraction'] is None
    with minute.fixture('near') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        data, *_ = qualify(port, cfg, document, rows, base | dict(benchmark=CASH))
        last = data['paired_releases'][-1]
        assert float(last['relative_wealth']) == 1.0 and last['strategy']['equity'] != last['benchmark']['equity']
        assert data['comparison']['relative']['releases']['maximum_drawdown']['trough'] == 5
    with minute.fixture('equal') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        data, *_ = qualify(port, cfg, document, rows, base | dict(benchmark=CASH))
        for clock in ('releases', 'sessions'):
            loss = data['comparison']['relative'][clock]['maximum_drawdown']
            assert [loss[k] for k in ('peak', 'trough', 'recovery')] == [0, 2, 3]
        data, *_ = qualify(port, cfg, document, rows, base | dict(benchmark=shares(1, '1.00000000')))
        r = data['comparison']['relative']
        assert r['releases']['ties'] == 7 and float(r['releases']['tracking_error']) == 0 and r['releases']['information_ratio'] is None
        day = base['replay_start']
        data, *_ = qualify(port, cfg, document, rows, base | dict(replay_end=day, benchmark=CASH))
        r = data['comparison']['relative']
        assert r['releases']['count'] == 1 and r['releases']['mean'] is not None and r['releases']['tracking_error'] is None
    with minute.fixture('half') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        data, *_ = qualify(port, cfg, document, rows, base | dict(benchmark=shares(1, '0.50000000')))
        fill = data['comparison']['execution']['acquisition']
        assert (fill['price'], fill['notional'], fill['slippage']) == ('1.00010004', '0.50005002', '0.00005000')


def identities():
    """What the identities bind, and that a run without a benchmark is unchanged."""
    with minute.fixture('c') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        found, reports = [], []
        for policy in (CASH, shares(1, '1.00000000'), shares(1, '1.00000001'), shares(2, '1.00000000'), capital(1, 5_000), capital(1, 5_001), None, CASH):
            run_id = submit(port, base | ({} if policy is None else dict(benchmark=policy)))
            status = minute.settle(port, run_id)
            summary = get(port, f'result/summary?run_id={run_id}')
            timed = {k for k in status['elapsed_ms'] if k.startswith('benchmark_')}
            if policy is None:
                assert 'comparison_sha256' not in summary and not timed
                for name in ('comparison', *VIEWS.values()):
                    assert get(port, f'result/{name}?run_id={run_id}', code=404)['error']['code'] == 'no_comparison'
            else:
                assert len(timed) == 4
                identity = get(port, f'result/comparison?run_id={run_id}')['comparison']['identity']
                assert identity['strategy_trace_sha256'] == summary['report']['run']['financial_trace_sha256']
                found.append(identity)
            assert summary['run_sha256'] == status['run_sha256']
            reports.append((summary['run_sha256'], summary['report']))
            minute.clear(port, run_id)
        assert all(r == reports[0] for r in reports), 'the benchmark changed the strategy result'
        assert found[0] == found[-1] and len({i['comparison_sha256'] for i in found}) == len(found) - 1
        assert len({i['benchmark_sha256'] for i in found}) == len(found) - 1 and len({i['strategy_trace_sha256'] for i in found}) == 1
        #  The order of the selected IDs is not part of an identity.
        run_id = submit(port, base | dict(series=[3, 1, 2], benchmark=CASH))
        minute.settle(port, run_id)
        assert get(port, f'result/comparison?run_id={run_id}')['comparison']['identity'] == found[0]
        minute.clear(port, run_id)


def selection():
    """The strict grammar, its refusals before capture and the bounds of the resources."""
    with minute.fixture('c') as (port, cfg, document, rows):
        initial = get(port, 'configuration')
        base = initial['settings']
        assert 'benchmark' not in base and 'benchmark' not in json.dumps(initial)
        for policy in (CASH, shares(2, '0.00000000'), shares(2, base['maximum_target_quantity']), capital(3, 0), capital(3, 10_000)):
            assert get(port, 'apply', base | dict(benchmark=policy))['settings'] == base | dict(benchmark=policy)
        bad = [None, {}, [], 'cash', dict(mode='none'), dict(mode='CASH'), CASH | dict(series=1), dict(series=1), shares(4, '1.00000000'), shares(0, '1.00000000'),
               shares(-1, '1.00000000'), shares('1', '1.00000000'), shares(1.5, '1.00000000'), shares(1, '10.00000001'), shares(1, '1'), shares(1, 1), shares(1, '-1.00000000'),
               shares(1, '01.00000000'), shares(1, '1.00000000') | dict(allocation_bps=1), capital(1, 10_001), capital(1, -1), capital(1, '1'), capital(1, 1.5),
               capital(1, 10**30), capital(1, 1) | dict(symbol='AAA'), dict(mode='fixed_shares', series=1), dict(mode='fixed_shares', shares='1.00000000'),
               dict(mode='allocated_capital', series=cfg['series'][0], allocation_bps=1)]
        start = minute.idle(get(port, 'status'))
        for policy in bad:
            for path in ('apply', 'runs?idle=' + start):
                get(port, path, base | dict(benchmark=policy), 400)
        for change in (dict(series=[1, 2], benchmark=shares(3, '1.00000000')), dict(benchmarks=CASH), dict(benchmark=CASH, extra=1)):
            get(port, 'apply', base | change, 400)
        text = json.dumps(base | dict(benchmark=shares(1, '1.00000000')))
        for old, new in (('"benchmark"', '"benchmar\\u006b": {"mode": "cash"}, "benchmark"'), ('"mode"', '"mode": "cash", "mode"'),
                         ('"shares"', '"share\\u0073": "2.00000000", "shares"')):
            assert text.count(old) == 1
            get(port, 'apply', text.replace(old, new).encode(), 400)
        assert get(port, 'status')['revision'] == '0'
        run_id = submit(port, base | dict(benchmark=CASH))
        minute.settle(port, run_id)
        for name in ('comparison', *VIEWS.values()):
            for token in (None, 'a' * 64):
                assert request(port, PREFIX + f'result/{name}?run_id={run_id}', token=token)[0] == 401
            for query in ('', 'run_id=x', f'run_id={run_id}&slot=1', f'run_id={run_id}&limit=1', f'run_id={run_id}&detail=1',
                          f'run_id={run_id}&after=' + ('0' if name == 'comparison' else '99')):
                assert request(port, PREFIX + f'result/{name}?{query}')[0] in (400, 409), (name, query)
            assert request(port, PREFIX + f'result/{name}?run_id={run_id}', {})[0] == 400
        minute.clear(port, run_id)
        for name in ('comparison', *VIEWS.values()):
            get(port, f'result/{name}?run_id={run_id}', code=409)
    with TemporaryDirectory(prefix='research-comparison-start-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.fixture_c(directory)
        assert minute.refused(directory, fx.provision(directory, cfg | dict(benchmark=CASH), document, rows)) == 1


def ownership():
    """One capture, one passive start, no repetition by reads, atomic failure."""
    with TemporaryDirectory(prefix='research-comparison-own-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.fixture_c(directory)
        config = fx.provision(directory, cfg, document, rows)
        with minute.serve(directory, config, pause=True) as (port, proc, events, send):
            read_event(events, b'S')
            settings = get(port, 'configuration')['settings'] | dict(benchmark=shares(2, '2.00000000'))
            run_id = submit(port, settings)
            read_event(events, b'H')
            get(port, f'result/comparison?run_id={run_id}', code=409)
            added = fx.bar(fx.key('BBB'), '2024-01-02T14:34:00Z', 24, 23)
            with closing(sqlite3.connect(cfg['database'], isolation_level=None, timeout=5)) as writer:
                writer.execute('BEGIN IMMEDIATE')
                writer.execute(minute.INSERT, added)
                minute.os.write(send, b'G')
                writer.execute('COMMIT')
            read_event(events, b'C')
            minute.settle(port, run_id)
            summary = get(port, f'result/summary?run_id={run_id}')
            chosen = minute.narrowed(cfg, settings)
            active = oracle.expected(chosen, document, rows)
            first, _ = collect(port, summary)
            #  Both portfolios saw the state before the concurrent insertion.
            paired.verify(first, paired.expected(chosen, document, rows, active), active, chosen)
            assert collect(port, summary)[0] == first
            assert not minute.select.select([events], [], [], 0)[0], 'a read opened the database'
        selections = [json.dumps({k: v for k, v in settings.items() if k != 'benchmark'} | change) for change in ({}, dict(benchmark=CASH),
                      dict(benchmark=shares(2, '2.00000000')), dict(benchmark=capital(1, 5_000)), {})]
        lines = subprocess.run([PROBE, config, *selections], capture_output=True, text=True, timeout=60, check=True).stdout.splitlines()
        phases = [line.split()[:-2] for line in lines]
        assert [int(line.split()[-2]) for line in lines] == [0, 1, 1, 1, 0], lines
        assert phases[0] == ['CAPTURING', 'SIMULATING', 'HASHING', 'PROJECTING'] == phases[4]
        assert phases[1] == ['CAPTURING', 'SIMULATING', 'COMPARING', 'HASHING', 'PROJECTING'] == phases[2] == phases[3]
        assert int(lines[0].split()[-1]) == 0 < int(lines[1].split()[-1])
    #  The strategy succeeds, but slippage leaves the price grid for the benchmark.
    with TemporaryDirectory(prefix='research-comparison-fail-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.fixture_a(directory)
        top = Decimal('9999999999.99999999')
        rows = [fx.bar(fx.key('INVENTA'), r[7], top if i > 1 else 10, top if i > 1 else 10) for i, r in enumerate(rows)]
        cfg |= dict(strategy=dict(type='cash', parameters={}), slippage_bps=1)
        config = fx.provision(directory, cfg, document, rows)
        with minute.serve(directory, config, audit=False) as (port, *_):
            base = get(port, 'configuration')['settings']
            for _ in range(3):
                run_id = submit(port, base | dict(benchmark=shares(1, '1.00000000')))
                status = minute.settle(port, run_id, 'failed')
                assert status['diagnostic'] == 'benchmark_failed' and status['run_sha256'] is None and status['elapsed_ms'] is None
                for name in ('summary', 'equity', 'sessions', 'comparison', *VIEWS.values()):
                    get(port, f'result/{name}?run_id={run_id}', code=409)
                minute.clear(port, run_id)
                minute.qualify(port, cfg, document, rows, base)
                qualify(port, cfg, document, rows, base | dict(benchmark=CASH), controls=False)


def geometry():
    """Page boundaries with one row on either side, and the release limits."""
    with TemporaryDirectory(prefix='research-comparison-pages-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.large(directory, series=2, releases=4097)
        labels = [x[2] for x in fx.schedule(document)]
        config = fx.provision(directory, cfg, document, rows)
        with minute.serve(directory, config, pause=True) as (port, _, events, send):
            read_event(events, b'S')
            base = get(port, 'configuration')['settings'] | dict(benchmark=shares(2, '1.00000000'))
            for path in ('apply', 'runs?idle=' + minute.idle(get(port, 'status'))):
                assert get(port, path, base, 422)['error']['code'] == 'run_too_large'
            assert get(port, 'status')['revision'] == '0' and not minute.select.select([events], [], [], 0)[0]
            minute.os.write(send, b'G')
            for count in (1, ROWS - 1, ROWS, ROWS + 1, 2 * ROWS, 2 * ROWS + 1):
                #  64 warm-up releases precede the evaluation.
                data, *_ = qualify(port, cfg, document, rows, base | dict(replay_end=labels[63 + count]), controls=False)
                assert len(data['paired_releases']) == count
            for count in (4095, 4096):
                data, *_ = qualify(port, cfg, document, rows, base | dict(replay_end=labels[count - 1]), controls=False)
                assert data['summary']['releases'] == count and len(data['paired_sessions']) == 4
    #  32 instruments with the greatest valid prices, shares, capital and fees.
    with TemporaryDirectory(prefix='research-comparison-wide-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.large(directory, releases=2 * ROWS + 1, wide=True)
        config = fx.provision(directory, cfg, document, rows)
        with minute.serve(directory, config, audit=False) as (port, *_):
            base = get(port, 'configuration')['settings']
            for policy in (shares(32, '9999999999.99999999'), capital(1, 10_000)):
                data, *_ = qualify(port, cfg, document, rows, base | dict(benchmark=policy))
                assert data['comparison']['execution']['outcome'] == 'acquired'
    #  Every field of a paired row at its widest.
    money, ratio, time = '-' + '9' * 29 + '.' + '9' * 8, '-1.' + '1' * 24 + 'E+4932', '2399-12-31T23:59:59Z'
    side = dict(equity=money, change=money, period_return=ratio, drawdown=ratio, peak_evaluation=4096, stale_held=32, stale_flat=32, any_stale=False)
    row = dict(index=4096, first_evaluation=4096, last_evaluation=4096, count=4096, sequence=4096, day='2399-12-31', interval=16_384, label=time,
               available_at=time, strategy=side, benchmark=side, strategy_wealth=ratio, benchmark_wealth=ratio, relative_wealth=ratio,
               cumulative_return=ratio, active_return=ratio, relative_drawdown=ratio)
    total = 1024 + ROWS * (len(json.dumps(row, separators=(',', ':'))) + 1)
    assert total <= PAIR_BUDGET, total
    print(f'widest paired page: {total} of {PAIR_BUDGET} bytes')

    def widest(item):
        if isinstance(item, dict):
            return {k: widest(v) for k, v in item.items()}
        #  No scalar member is wider than an amount, except names and digests.
        return max(str(item), money, key=len)
    with minute.fixture('c') as (port, *_):
        run_id = submit(port, get(port, 'configuration')['settings'] | dict(benchmark=shares(1, '2.00000000')))
        minute.settle(port, run_id)
        found = get(port, f'result/comparison?run_id={run_id}')
        place = found['comparison']['performance']['releases']['maximum_drawdown']['peak']
        assert place and found['comparison']['execution']['acquisition']
        #  Four more locations and two targets may be absent from this run.
        total = len(json.dumps(widest(found))) + 6 * len(json.dumps(widest(place))) + 1024
        assert total <= BUDGET, total
        print(f'widest comparison document: {total} of {BUDGET} bytes')
        minute.clear(port, run_id)


def reject(data, want, active, chosen):
    """Every deliberate defect of a served comparison must fail its own assertion."""
    c = data['comparison']

    def refuse(name, part, change):
        faulty = deepcopy({k: data[k] for k in ('comparison', *VIEWS)})
        change(faulty)
        assert faulty != {k: data[k] for k in faulty}, name
        try:
            paired.verify(faulty, want, active, chosen)
        except AssertionError as error:
            assert part in str(error), (name, str(error)[:300])
        else:
            raise AssertionError('undetected: ' + name)

    def tick(where, field, by=1):
        def change(d):
            item = where(d)
            item[field] = fx.money(fx.ticks(item[field]) + by)
        return change

    paired.verify({k: data[k] for k in ('comparison', *VIEWS)}, want, active, chosen)
    refuse('policy', 'policy', lambda d: d['comparison']['policy'].update(mode='allocated_capital' if c['policy']['mode'] != 'allocated_capital' else 'cash'))
    for name in c['identity']:
        refuse(name, 'identity', lambda d, name=name: d['comparison']['identity'].update({name: '0' * 64}))
    refuse('excess profit', 'excess profit', tick(lambda d: d['comparison']['relative'], 'excess_profit'))
    refuse('costs', 'costs', tick(lambda d: d['comparison']['costs'], 'difference'))
    refuse('terminal cash', 'account', tick(lambda d: d['comparison']['account'], 'final_cash'))
    refuse('missing pair', 'paired count', lambda d: d['paired_releases'].pop(1))
    refuse('repeated pair', 'paired count', lambda d: d['paired_releases'].insert(1, d['paired_releases'][1]))
    refuse('stale count', 'benchmark', lambda d: d['paired_releases'][-1]['benchmark'].update(stale_flat=7))
    refuse('recovery', 'relative episode', lambda d: d['comparison']['relative']['releases']['maximum_drawdown'].update(
        recovery=None if c['relative']['releases']['maximum_drawdown']['recovery'] else 1))
    refuse('swapped clocks', 'relative counts', lambda d: d['comparison']['relative'].update(
        releases=c['relative']['sessions'], sessions=c['relative']['releases']))
    for field in ('active_return', 'relative_wealth', 'benchmark_wealth'):
        refuse(field, 'E', lambda d, field=field: d['paired_releases'][-1].update({field: '1.23456789012E-01'}))
    if c['execution']['acquisition']:
        fill = c['execution']['acquisition']
        refuse('tied opening', 'execution', lambda d: d['comparison']['execution']['acquisition'].update(
            opens_at=c['execution']['desired']['available_at'], delay_seconds=0, sequence=fill['sequence'] - 1))
        refuse('decision origin', 'execution', lambda d: d['comparison']['execution']['desired'].update(sequence=c['execution']['desired']['sequence'] + 1))
        refuse('commission', 'execution', tick(lambda d: d['comparison']['execution']['acquisition'], 'commission'))


def measure():
    """The largest dense run with and without a benchmark. Observations only."""
    with TemporaryDirectory(prefix='research-comparison-large-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.large(directory, dense=True)
        config = fx.provision(directory, cfg, document, rows)
        for name, policy in (('disabled', None), ('fixed shares', shares(32, '1.00000000')), ('allocated', capital(1, 10_000))):
            with minute.serve(directory, config, audit=False) as (port, proc, *_):
                settings = get(port, 'configuration')['settings'] | (dict(benchmark=policy) if policy else {})
                peaks = []
                for cycle in range(12):
                    begun = monotonic()
                    run_id = submit(port, settings)
                    status = minute.settle(port, run_id)
                    total = monotonic() - begun
                    sizes = {}
                    if policy:
                        sizes = dict(comparison=resource(port, 'comparison', run_id, BUDGET)[1])
                        for path in VIEWS.values():
                            after, widest = 0, 0
                            while after is not None:
                                page, size = resource(port, path, run_id, PAIR_BUDGET, after=after)
                                after, widest = page['next_after'], max(widest, size)
                            sizes[path] = widest
                    minute.clear(port, run_id)
                    memory = dict(s.split(':') for s in Path(f'/proc/{proc.pid}/status').read_text().splitlines() if s.startswith(('VmHWM', 'VmRSS')))
                    peaks.append({k: int(v.split()[0]) for k, v in memory.items()})
                    if cycle in (0, 11):
                        print(f"{name}, cycle {cycle + 1}: {total * 1000:.0f} ms, phases {status['elapsed_ms']}, KiB {peaks[-1]}, widest bytes {sizes}", flush=True)
                #  The allocator settles in a few runs, with or without a
                #  benchmark. Afterwards retired results must not add up.
                assert peaks[-1]['VmRSS'] <= peaks[7]['VmRSS'] * 1.02, peaks
        settings = json.dumps(settings)
        probe = subprocess.run([PROBE, config, settings], capture_output=True, text=True, timeout=60, check=True).stdout.split()
        print(f'native retained bytes of the comparison: {probe[-1]}')


def main():
    checks = (literal, missing_data, numerical, identities, selection, ownership, geometry)
    if sys.argv[1:] == ['--benchmark']:
        measure()
        return
    chosen = [f for f in checks if not sys.argv[1:] or f.__name__ in sys.argv[1:]]
    for check in chosen:
        check()
        print('passed:', check.__name__, flush=True)
    if len(chosen) == len(checks):
        assert minute.COMPARED['refused'] == minute.COMPARED['controls'], sorted(minute.COMPARED['controls'] - minute.COMPARED['refused'])
        print(f"browser refused all {len(minute.COMPARED['controls'])} comparison controls at the intended check")
        minute.finalization(shares(1, '1.00000000'), lambda port, summary: collect(port, summary)[0])
        print('passed: finalization with a benchmark', flush=True)
        measure()


if __name__ == '__main__':
    main()
