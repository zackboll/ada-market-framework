# SPDX-License-Identifier: Apache-2.0
"""Minute research mode of the embedded executable against independent results."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing, contextmanager
from copy import deepcopy
import json
import os
from pathlib import Path
import select
import signal
import socket
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import monotonic, sleep
from urllib.parse import urlencode

import minute_comparison_oracle as comparison
import minute_fixtures as fx
import minute_research_oracle as oracle
import test_research_web as web
from test_research_web import INSERT, PREFIX, get, idle, read_event, request, submit

PAGE = dict(bars=256, equity=192, sessions=192, events=48, decisions=64)
BUDGET = dict(summary=65_536, bars=131_072, equity=131_072, sessions=131_072, events=65_536, decisions=65_536)
LEDGERS = ('fill', 'missing', 'insufficient_cash', 'deferred')
FRONTEND = fx.ROOT / 'web/frontend'
FAULTS = fx.ROOT / 'build/research-terminal/research_fault.so'
REPLIES = []
REFUSED = set()
COMPARED = dict(controls=set(), refused=set())


def serve(directory, config, **options):
    return web.server(directory, config, option='--minute-config', **options)


def settle(port, run_id, wanted='completed'):
    limit = monotonic() + 120
    while monotonic() < limit:
        status = get(port, 'status')
        assert status['run_id'] == run_id and status['schema_version'] == 2, status
        if status['state'] in ('completed', 'failed'):
            assert status['state'] == wanted, status
            return status
        sleep(.005)
    raise AssertionError('Run did not settle')


def clear(port, run_id):
    return get(port, 'acknowledge', {'schema_version': 2, 'run_id': run_id})


def read(port, name, run_id, **query):
    status, body = request(port, PREFIX + 'result/' + name + '?' + urlencode({'run_id': run_id, **query}), raw=True)
    assert status == 200 and len(body) <= BUDGET[name], (name, status, len(body), body[:200])
    return json.loads(body)


def pages(port, name, summary, **query):
    after, result = 0, []
    while after is not None:
        data = read(port, name, summary['run_id'], after=after, **query)
        assert (data['schema_version'], data['after'], data['run_id'], data['run_sha256'], data['slot'], data['disposition']) == (
            2, after, summary['run_id'], summary['run_sha256'], query.get('slot', 0), query.get('disposition'))
        assert data['series'] == (summary['report']['positions'][query['slot'] - 1]['series'] if 'slot' in query else None)
        indices = [r['index'] for r in data['rows']]
        assert indices == sorted(set(indices)) and len(indices) <= PAGE[name]
        assert not indices or after < indices[0] <= indices[-1] <= data['extent']
        REPLIES.append(dict(kind=name, query=dict(after=after, slot=query.get('slot', 0)) | query, document=data))
        after = data['next_after']
        assert after is None or len(indices) == PAGE[name] and after == indices[-1]
        result += data['rows']
    return result


def collect(port, run_id):
    summary = read(port, 'summary', run_id)
    slots = range(1, len(summary['report']['positions']) + 1)
    data = dict(summary=summary, bars={s: pages(port, 'bars', summary, slot=s) for s in slots},
                **{name: pages(port, name, summary) for name in ('equity', 'sessions', 'events', 'decisions')})
    for kind in LEDGERS:
        chosen = [e for e in data['events'] if e['disposition'] == kind or kind == 'deferred' and e['disposition'] != 'fill']
        assert pages(port, 'events', summary, disposition=kind) == chosen, kind
        for s in slots:
            assert pages(port, 'events', summary, disposition=kind, slot=s) == [e for e in chosen if e['slot'] == s]
    for s in slots:
        assert pages(port, 'decisions', summary, slot=s) == [d for d in data['decisions'] if d['slot'] == s]
    return data


def accepted(configuration, summary, port, comparison=None):
    """The browser's own decoders accept a verified run and refuse its defects."""
    for index in range(min(summary['events'], 60)):
        REPLIES.append(dict(kind='events', query=dict(after=index, slot=0, detail=True),
                            document=read(port, 'events', summary['run_id'], after=index, detail=1)))
    with TemporaryDirectory(prefix='research-minute-pages-invented-') as directory:
        path = Path(directory) / 'documents.json'
        path.write_text(json.dumps(dict(configuration=configuration, summary=summary, pages=REPLIES, **(dict(comparison=comparison) if comparison else {}))))
        done = subprocess.run(['node', '--disable-warning=ExperimentalWarning', '--experimental-strip-types',
                               'tests/research-minute-documents.ts', path], cwd=FRONTEND, capture_output=True, text=True, timeout=60)
    assert done.returncode == 0, done.stderr[-3000:]
    found = json.loads(done.stdout)
    assert found['pages'] == len(REPLIES) and not found['accepted'], found['accepted']
    REFUSED.update(found['refused'])
    if comparison:
        assert not found['compared']['wrong'], found['compared']['wrong']
        for key, names in COMPARED.items():
            names.update(found['compared'][key])
    return set(found['controls'])


def browser(settings):
    """A startup strategy as browser settings: thresholds become exact strings."""
    return dict(settings, parameters={k: fx.money(fx.ticks(v)) if k.endswith('threshold') else v
                                      for k, v in settings['parameters'].items()})


def narrowed(cfg, settings):
    chosen = {k: v for k, v in settings.items() if k not in ('schema_version', 'series')}
    if 'series' in chosen.get('benchmark', {}):
        chosen['benchmark'] = chosen['benchmark'] | dict(series=cfg['series'][chosen['benchmark']['series'] - 1])
    return cfg | chosen | dict(series=[cfg['series'][i - 1] for i in settings['series']])


def run(port, settings):
    run_id = submit(port, settings)
    status = settle(port, run_id)
    REPLIES.clear()
    data = collect(port, run_id)
    assert status['run_sha256'] == data['summary']['run_sha256']
    return run_id, data


def qualify(port, cfg, document, rows, settings=None):
    """Run, compare with the oracle and retire. Returns pages and expectation."""
    settings = settings or get(port, 'configuration')['settings']
    run_id, data = run(port, settings)
    want = oracle.expected(narrowed(cfg, settings), document, rows)
    oracle.verify(data, want, narrowed(cfg, settings))
    data['controls'] = accepted(get(port, 'configuration'), data['summary'], port)
    clear(port, run_id)
    return data, want


@contextmanager
def fixture(name):
    with TemporaryDirectory(prefix=f'research-minute-{name}-invented-') as directory:
        directory = Path(directory)
        built = fx.FIXTURES[name](directory)
        config = fx.provision(directory, *built)
        before = Path(built[0]['database']).read_bytes()
        with serve(directory, config) as (port, *_):
            yield (port, *built)
        assert Path(built[0]['database']).read_bytes() == before


def values(rows, *names):
    return [tuple(r[n] for n in names) for r in rows]


def strict_timing():
    """Fixture A, checked with literal values before the oracle."""
    with fixture('a') as (port, cfg, document, rows):
        data, want = qualify(port, cfg, document, rows)
        day = '2024-01-02T14:3'
        assert values(data['decisions'], 'label', 'available_at', 'target') == [
            (day + '1:00Z', day + '2:00Z', '1.00000000'), (day + '2:00Z', day + '3:00Z', '0.00000000'),
            (day + '3:00Z', day + '4:00Z', '0.00000000'), (day + '4:00Z', day + '5:00Z', '0.00000000')]
        assert [(e['opens_at'], e['intent']['available_at'], e['intent']['delay_seconds'], e['attempt']['side'], e['attempt']['price'],
                 e['attempt']['realized_pnl']) for e in data['events']] == [
            (day + '3:00Z', day + '2:00Z', 60, 'buy', '10.00000000', '0.00000000'),
            (day + '4:00Z', day + '3:00Z', 60, 'sell', '9.00000000', '-1.00000000')]
        assert [(b['bar']['timestamp'], b['event']) for b in data['bars'][1] if b['event']] == [
            (day + '3:00Z', [1, 'buy', 'fill']), (day + '4:00Z', [2, 'sell', 'fill'])]
        portfolio = data['summary']['report']['portfolio']
        assert portfolio['final_cash'] == portfolio['final_equity'] == '99.00000000' and portfolio['realized_pnl'] == '-1.00000000'
        assert data['summary']['report']['positions'][0]['shares'] == '0.00000000'
        controls(data, want, cfg)


def dual_clocks():
    """Fixture B, the documented split-session example, with literal values."""
    with fixture('b') as (port, cfg, document, rows):
        data, want = qualify(port, cfg, document, rows)
        assert [e['equity'] for e in data['equity']] == [f'{v}.00000000' for v in (100, 100, 120, 110, 88, 99, 121)]
        assert values(data['sessions'], 'day', 'equity', 'label', 'available_at', 'interval', 'count') == [
            ('2024-01-02', '110.00000000', '2024-01-03T00:00:00Z', '2024-01-03T00:01:00Z', 2, 4),
            ('2024-01-03', '99.00000000', '2024-01-03T00:03:00Z', '2024-01-03T00:04:00Z', 3, 2),
            ('2025-01-01', '121.00000000', '2025-01-01T14:30:00Z', '2025-01-01T14:31:00Z', 4, 1)]
        assert [(e['opens_at'], e['attempt']['price'], e['intent']['available_at']) for e in data['events']] == [
            ('2024-01-02T23:59:00Z', '100.00000000', '2024-01-02T14:31:00Z')]
        views = data['summary']['report']['performance']
        assert views['releases']['maximum_drawdown']['loss'] == '32.00000000'
        assert views['sessions']['maximum_drawdown']['loss'] == '11.00000000'
        assert data['summary']['report']['portfolio']['net_profit'] == '21.00000000'
        controls(data, want, cfg)


def settlement():
    """Fixture C, with all four strategies and narrowed selections."""
    with fixture('c') as (port, cfg, document, rows):
        base = get(port, 'configuration')['settings']
        data, want = qualify(port, cfg, document, rows)
        by_open = {}
        for e in data['events']:
            by_open.setdefault(e['sequence'], []).append(e)
        funded = [(sale, buy) for group in by_open.values() for sale in group for buy in group
                  if sale['index'] < buy['index'] and sale['disposition'] == buy['disposition'] == 'fill'
                  and sale['attempt']['side'] == 'sell' and buy['attempt']['side'] == 'buy'
                  and fx.ticks(buy['attempt']['notional']) + fx.ticks(buy['attempt']['commission']) > fx.ticks(sale['attempt']['cash_before'])]
        counts = data['summary']['report']['execution']
        assert funded and counts['cash_deferrals'] == 3 and counts['missing_openings'] == 4 and counts['unresolved_final_targets'] == 1
        assert any(e['stale_held'] for e in data['equity'])
        assert any(e['disposition'] == 'missing' and e['intent'] for e in data['events'])
        controls(data, want, cfg)
        for strategy in (dict(type='cash', parameters={}), fx.buy_hold('1.12500000'), fx.rsi(1, 0, 100, '1.00000001'),
                         fx.rsi(2, 40, 60, '2.00000000'), fx.dual_sma(2, 5, '0.00000001')):
            for series, first in (([1, 2, 3], base['replay_start']), ([3, 1], base['evaluation_start'])):
                settings = base | dict(strategy=browser(strategy), series=sorted(series), replay_start=first)
                qualify(port, cfg, document, rows, settings)
        get(port, 'apply', base | dict(missing_policy='complete'))
        failed = submit(port, base | dict(missing_policy='complete'))
        assert settle(port, failed, 'failed')['diagnostic'] == 'incomplete_replay'
        get(port, f'result/summary?run_id={failed}', code=409)
        clear(port, failed)


def boundaries():
    """Every view across its page boundary, and a gap at the Unix epoch."""
    with fixture('long') as (port, cfg, document, rows):
        data, want = qualify(port, cfg, document, rows)
        assert len(data['equity']) > 2 * PAGE['equity'] and len(data['sessions']) > PAGE['sessions'] and len(data['bars'][1]) > PAGE['bars']
        counts = data['summary']['report']['execution']
        assert counts['buy_fills'] + counts['sell_fills'] > PAGE['events'] and counts['cash_deferrals'] and not data['bars'][3]
        assert all(s['label'][:10] > s['day'] for s in data['sessions'])
        controls(data, want, cfg)
        base = get(port, 'configuration')['settings']
        qualify(port, cfg, document, rows, base | dict(strategy=browser(fx.rsi(14, 40, 60, '1.00000000'))))
        qualify(port, cfg, document, rows, base | dict(series=[1], missing_policy='complete', strategy=fx.buy_hold('2.00000000')))
        qualify(port, cfg, document, rows, base | dict(series=[3]))
    with fixture('epoch') as (port, cfg, document, rows):
        data, _ = qualify(port, cfg, document, rows)
        assert [b['bar']['timestamp'] for b in data['bars'][1]][:2] == ['1969-12-31T23:59:00Z', '1970-01-01T00:01:00Z']
        assert data['equity'][0]['available_at'] == '1970-01-01T00:00:01Z'


def consistency():
    """Literal discriminators for the accounting and drawdown controls, after oracle verification."""
    with fixture('funded') as args:
        data, _ = qualify(*args)
        fills = [e for e in data['events'] if e['disposition'] == 'fill']
        assert len(fills) == 208 and [e['index'] for e in fills[47:49]] == [173, 177]
        assert fills[47]['attempt']['basis_after'] == fills[48]['attempt']['released_basis'] == '30.05201350'
        assert fills[48]['attempt']['realized_pnl'] == '2.89180135'
    with fixture('half') as args:
        data, _ = qualify(*args)
        assert values([data['events'][0]['attempt']], 'price', 'notional', 'slippage') == [
            ('1.00010004', '0.50005002', '0.00005000')]
    with fixture('equal') as args:
        data, _ = qualify(*args)
        for clock in ('releases', 'sessions'):
            draw = data['summary']['report']['performance'][clock]['maximum_drawdown']
            assert [draw[k]['evaluation'] for k in ('peak', 'trough', 'recovery')] == [0, 2, 3]


def browser_controls():
    """Each browser control must have applied to at least one of the runs above."""
    with fixture('a') as (port, cfg, document, rows):
        data, _ = qualify(port, cfg, document, rows)
        # A $10 purchase plus its $10 fee leaves no cash to pay the excess
        # of the next fee over the sale proceeds ($9). This is a real refusal.
        base = get(port, 'configuration')['settings']
        deferred, _ = qualify(port, cfg, document, rows, base | dict(starting_capital='20.00000000', fixed_commission='10.00000000'))
        sale = deferred['events'][-1]
        assert sale['disposition'] == 'insufficient_cash' and sale['attempt']['side'] == 'sell'
        assert sale['attempt']['basis_after'] == '20.00000000' and sale['attempt']['after'] == '1.00000000'
    assert data['controls'] == REFUSED, sorted(data['controls'] - REFUSED)
    print(f'browser decoders refused all {len(REFUSED)} controls')


def finalization(benchmark=None, compare=None):
    """After one clean run, run N + 1 loses its Nth large allocation after capture.
    Every failure is classified, publishes nothing, frees its memory and can be
    retired; the sweep ends with the first run that no fault reaches."""
    with TemporaryDirectory(prefix='research-minute-fault-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.fixture_a(directory)
        config = fx.provision(directory, cfg, document, rows)
        want, seen, retired = oracle.expected(cfg, document, rows), [], []
        #  The exact moments of a comparison need numbers of up to 200 bytes,
        #  which the faults must leave alone (see research_fault.c).
        smallest = {'RESEARCH_FAULT_SMALL': '256'} if benchmark else {}
        wanted = ['simulation_failed', *(['benchmark_failed'] if benchmark else []), 'finalization_failed']

        def check(port, data):
            oracle.verify(data, want, cfg)
            if benchmark:
                chosen = narrowed(cfg, dict(series=[1], benchmark=benchmark))
                comparison.verify(compare(port, data['summary']), comparison.expected(chosen, document, rows, want), want, chosen)
        with (directory / 'faults').open('w+') as log:
            with serve(directory, config, pause=True, extra={'LD_PRELOAD': str(FAULTS), 'RESEARCH_FAULTS': str(log.fileno()), **smallest},
                       inherit=(log.fileno(),)) as (port, _, events, send):
                settings = get(port, 'configuration')['settings'] | (dict(benchmark=benchmark) if benchmark else {})
                first, data = run(port, settings)
                check(port, data)
                clear(port, first)
                retired.append(first)
                observed = []
                deadline = monotonic() + 120
                while True:
                    assert monotonic() < deadline, 'allocation sweep did not finish'
                    start = idle(get(port, 'status'))
                    run_id = submit(port, settings, start)
                    while (status := get(port, 'status'))['state'] not in ('completed', 'failed'):
                        assert monotonic() < deadline, status
                        if select.select([events], [], [], .005)[0]:
                            read_event(events, b'F')
                            pending = get(port, 'status')
                            assert pending['state'] == 'finalizing' and pending['run_id'] == run_id, pending
                            assert pending['run_sha256'] is None and pending['elapsed_ms'] is None
                            get(port, f'result/summary?run_id={run_id}', code=409)
                            observed.append(len(seen) + 1)
                            os.write(send, b'G')
                    if status['state'] == 'completed':
                        break
                    seen.append(status['diagnostic'])
                    assert status['run_id'] == run_id and status['run_sha256'] is None and status['elapsed_ms'] is None, status
                    if status['diagnostic'] != 'simulation_failed':
                        for old in (run_id, retired[-1]):
                            for name in BUDGET:
                                get(port, f'result/{name}?run_id={old}' + ('&slot=1' if name == 'bars' else ''), code=409)
                        for revision in (start, idle(status)):
                            get(port, 'runs?' + urlencode({'idle': revision}), settings, 409)
                        assert get(port, 'status') == status
                    assert clear(port, run_id)['state'] == 'idle'
                    get(port, 'runs?' + urlencode({'idle': start}), settings, 409)
                    get(port, 'acknowledge', {'schema_version': 2, 'run_id': run_id}, 409)
                    retired.append(run_id)
                data = collect(port, run_id)
                check(port, data)
                for old in retired:
                    get(port, f'result/summary?run_id={old}', code=409)
                clear(port, run_id)
                last, again = run(port, settings)
                check(port, again)
                clear(port, last)
            log.seek(0)
            lines = [line.split() for line in log.read().splitlines() if line.startswith(('run ', 'fault '))]
        faults = [(int(n), int(size)) for kind, n, size in lines if kind == 'fault']
        blocks = [int(live) for kind, _, live in lines if kind == 'run']
        print('allocation faults:', {k: seen.count(k) for k in sorted(set(seen))}, 'live blocks at run start:', sorted(set(blocks[1:])))
        assert [n for n, _ in faults] == list(range(1, len(seen) + 1)), (len(faults), len(seen))
        assert seen == sorted(seen, key=wanted.index) and set(seen) == set(wanted), seen
        assert observed and observed == [n for n, size in faults if size > 64_512]
        assert all(seen[n - 1] == 'finalization_failed' for n in observed)
        print('observed finalizing at fault(s):', observed)
        assert len(blocks) == len(seen) + 3 and len(set(blocks[1:])) == 1, blocks


def controls(data, want, cfg):
    """Every deliberate defect of a served result must be rejected."""
    fills = [i for i, e in enumerate(data['events']) if e['disposition'] == 'fill']
    deferred = [i for i, e in enumerate(data['events']) if e['disposition'] == 'insufficient_cash']
    split = [i for i, e in enumerate(data['sessions']) if e['label'][:10] != e['day']]
    changed = 0

    def reject(name, change):
        nonlocal changed
        faulty = deepcopy(data)
        change(faulty)
        assert faulty != data, name
        try:
            oracle.verify(faulty, want, cfg)
        except AssertionError:
            changed += 1
        else:
            raise AssertionError('undetected: ' + name)

    def opening(offset):
        def change(d):
            e = d['events'][fills[0]]
            e['opens_at'] = e['intent']['available_at'] if offset is None else fx.later(e['opens_at'], offset)
        return change

    def swap(d):
        e = d['events'][fills[0]]
        e['attempt']['side'] = 'sell' if e['attempt']['side'] == 'buy' else 'buy'

    def marker(d):
        row = next(b for rows in d['bars'].values() for b in rows if b['event'])
        row['event'][1] = 'sell' if row['event'][1] == 'buy' else 'buy'

    def moved(d):
        rows = next(rows for rows in d['bars'].values() if any(b['event'] for b in rows))
        n = next(i for i, b in enumerate(rows) if b['event'])
        rows[n - 1]['event'], rows[n]['event'] = rows[n]['event'], None

    reject('execution at availability', opening(None))
    reject('execution one minute early', opening(-60))
    reject('execution one minute late', opening(60))
    reject('swapped side', swap)
    reject('swapped marker', marker)
    reject('marker on another minute', moved)
    for field in ('commission', 'quantity', 'cash_after', 'realized_pnl'):
        def tick(d, field=field):
            a = d['events'][fills[-1]]['attempt']
            a[field] = fx.money(fx.ticks(a[field]) + 1)
        reject('one tick of ' + field, tick)
    reject('missing valuation', lambda d: d['equity'].pop(1))
    reject('changed identity', lambda d: d['summary'].update(run_sha256='0' * 64))
    reject('session drawdown as release drawdown', lambda d: d['summary']['report']['performance']['releases'].update(
        maximum_drawdown=d['summary']['report']['performance']['sessions']['maximum_drawdown']))
    if deferred:
        reject('deferral shown as fill', lambda d: d['events'][deferred[0]].update(disposition='fill'))
    if split:
        reject('UTC date as session', lambda d: d['sessions'][split[0]].update(day=d['sessions'][split[0]]['label'][:10]))
        reject('session points per UTC date', lambda d: d['sessions'][split[0]].update(count=d['sessions'][split[0]]['count'] - 1))
    return changed


def selection():
    """Discovery, narrowing, refusals and access control."""
    with fixture('c') as (port, cfg, document, rows):
        initial = get(port, 'configuration')
        base = initial['settings']
        text = json.dumps(initial)
        assert cfg['database'] not in text and cfg['calendar'] not in text and fx.TOKEN not in text
        assert (initial['schema_version'], initial['mode']) == (2, 'minute') and initial['approved_series'] == cfg['series']
        assert initial['limits'] == dict(series=32, releases=4096, slots=131_072)
        assert initial['availability_lag_seconds'] == 0 and initial['availability_cutoff'] == cfg['availability_cutoff']
        assert initial['size'] == dict(releases=12, warmup_releases=2, slots=36, runnable=True)
        assert initial['calendar']['intervals'] == 2 and initial['calendar']['calendar_id'] == document['calendar_id']
        narrow = base | dict(series=[3, 1], replay_start='2024-01-02T14:31:00Z', replay_end='2024-01-02T15:00:00Z')
        applied = get(port, 'apply', narrow)
        assert applied == dict(schema_version=2, settings=narrow | dict(series=[1, 3]),
                               size=dict(releases=7, warmup_releases=1, slots=14, runnable=True))
        for changes in (dict(database='/x'), dict(calendar='/x'), dict(availability_lag_seconds=1), dict(availability_cutoff='x'),
                        dict(schema_version=1), dict(series=[]), dict(series=[1, 1]), dict(series=[4]), dict(series=[0]), dict(series=['1']),
                        dict(replay_start='2024-01-02T14:29:00Z'), dict(replay_end='2024-01-02T15:05:00Z'),
                        dict(evaluation_start='2024-01-02T14:40:00Z'), dict(evaluation_start='2024-01-02T14:31:30Z'),
                        dict(evaluation_start='2024-01-02T14:30:00Z', replay_start='2024-01-02T14:31:00Z'),
                        dict(replay_end='2024-01-02'), dict(missing_policy='default'), dict(sessions_per_year=0), dict(sessions_per_year=367),
                        dict(starting_capital=75), dict(starting_capital='0.00000000'), dict(slippage_bps=10_000), dict(commission_bps=10_001),
                        dict(strategy=fx.dual_sma(2, 2, '1.00000000')), dict(strategy=fx.rsi(2, 30, 70, '1.00000000')),
                        dict(strategy=fx.buy_hold('10.00000001')), dict(strategy=dict(type='cash', parameters=dict(x=1)))):
            get(port, 'apply', base | changes, 400)
        get(port, 'apply', json.dumps(base).replace('"series"', '"serie\\u0073":[1],"series"').encode(), 400)
        assert get(port, 'status')['state'] == 'idle'
        run_id = submit(port, base)
        settle(port, run_id)
        for query in ('', 'run_id=x', f'run_id={run_id}&after=-1', f'run_id={run_id}&after=01', f'run_id={run_id}&slot=4',
                      f'run_id={run_id}&slot=1&slot=1', f'run_id={run_id}&limit=5', f'run_id={run_id}&detail=1',
                      f'run_id={run_id}&after=0&detail=1&slot=1', f'run_id={run_id}&disposition=all', f'run_id={run_id}&after=99999'):
            assert request(port, PREFIX + 'result/events?' + query)[0] in (400, 409), query
        for name, extra in (('bars', ''), ('sessions', '&slot=1'), ('equity', '&slot=1'), ('summary', '&after=0'), ('decisions', '&detail=1')):
            assert request(port, PREFIX + f'result/{name}?run_id={run_id}{extra}')[0] == 400, name
        detail = read(port, 'events', run_id, after=1, detail=1)
        assert [e['index'] for e in detail['rows']] == [2] and detail['next_after'] is None
        for path in ('configuration', 'status', *(f'result/{n}?run_id={run_id}' for n in BUDGET)):
            for token in (None, 'a' * 64):
                assert request(port, PREFIX + path, token=token)[0] == 401
        for path in ('/', '/charts', '/history', '/api/v1/history/minute-bars', '/api/v1/collection/status', PREFIX + 'result/other'):
            assert request(port, path)[0] == 404
        get(port, 'acknowledge', {'schema_version': 1, 'run_id': run_id}, 400)
        clear(port, run_id)


def lifecycle():
    """One snapshot per run, lost and repeated submissions, recovery and restart."""
    with TemporaryDirectory(prefix='research-minute-life-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.fixture_c(directory)
        config = fx.provision(directory, cfg, document, rows)
        with serve(directory, config, pause=True) as (port, _, events, send):
            read_event(events, b'S')
            settings = get(port, 'configuration')['settings']
            body, start = json.dumps(settings).encode(), idle(get(port, 'status'))
            path = 'runs?' + urlencode({'idle': start})
            with socket.create_connection(('127.0.0.1', port), timeout=2) as lost:
                lost.sendall(f'POST {PREFIX}{path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\n'
                             f'Authorization: Bearer {fx.TOKEN}\r\nContent-Type: application/json\r\nContent-Length: {len(body)}\r\n\r\n'.encode() + body)
                lost.shutdown(socket.SHUT_WR)
                read_event(events, b'H')
            status = get(port, 'status')
            run_id = status['run_id']
            assert status['state'] == 'capturing'
            get(port, path, settings, 409)
            get(port, f'result/summary?run_id={run_id}', code=409)
            get(port, 'acknowledge', {'schema_version': 2, 'run_id': run_id}, 409)
            #  A compatible change commits only after the capture has ended.
            added = fx.bar(fx.key('BBB'), '2024-01-02T14:34:00Z', 24, 23)
            with closing(sqlite3.connect(cfg['database'], isolation_level=None, timeout=5)) as writer:
                writer.execute('BEGIN IMMEDIATE')
                writer.execute(INSERT, added)
                os.write(send, b'G')
                writer.execute('COMMIT')
            read_event(events, b'C')
            settle(port, run_id)
            first = collect(port, run_id)
            want = oracle.expected(cfg, document, rows)
            oracle.verify(first, want, cfg)
            assert collect(port, run_id) == first
            clear(port, run_id)
            get(port, path, settings, 409)
            get(port, f'result/summary?run_id={run_id}', code=409)
            second, fresh = run(port, settings)
            after = oracle.expected(cfg, document, [*rows, added])
            oracle.verify(fresh, after, cfg)
            assert fresh['summary']['run_sha256'] != first['summary']['run_sha256']
            clear(port, second)
            start = idle(get(port, 'status'))
            with ThreadPoolExecutor(2) as pool:
                codes = sorted(c for c, _ in pool.map(lambda _: request(port, PREFIX + 'runs?idle=' + start, settings), range(2)))
            assert codes == [202, 409]
            third = get(port, 'status')['run_id']
            settle(port, third)
            oracle.verify(collect(port, third), after, cfg)
        with serve(directory, config) as (port, *_):
            assert get(port, 'status')['state'] == 'idle'
            get(port, f'result/summary?run_id={third}', code=409)
        #  Shutdown lets an admitted run finish.
        with serve(directory, config, pause=True) as (port, proc, events, send):
            read_event(events, b'S')
            submit(port, settings)
            read_event(events, b'H')
            proc.send_signal(signal.SIGTERM)
            sleep(.05)
            assert proc.poll() is None
            os.write(send, b'G')
            read_event(events, b'C')


def failures():
    """Capture and simulation failures publish nothing and allow a new run."""
    with TemporaryDirectory(prefix='research-minute-fail-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.fixture_a(directory)
        cfg['slippage_bps'] = 23
        rows[4] = (*rows[4][:8], 1, 9 * fx.UNIT, 1, 8 * fx.UNIT, 1)
        config = fx.provision(directory, cfg, document, rows)
        with serve(directory, config, audit=False) as (port, *_):
            settings = get(port, 'configuration')['settings']
            run_id = submit(port, settings)
            assert settle(port, run_id, 'failed')['diagnostic'] == 'simulation_failed'
            get(port, f'result/summary?run_id={run_id}', code=409)
            clear(port, run_id)
            qualify(port, cfg, document, rows, settings | dict(slippage_bps=0))
            database = Path(cfg['database'])
            database.rename(directory / 'away.db')
            run_id = submit(port, settings)
            assert settle(port, run_id, 'failed')['diagnostic'] == 'capture_failed'
            clear(port, run_id)
            (directory / 'away.db').rename(database)
            qualify(port, cfg, document, rows, settings | dict(slippage_bps=0))


def clocks():
    """Lags, cutoff equality, adjacent, overnight and entirely missing minutes."""
    a, b, c = '2024-01-02', '2024-01-03', '2024-01-04'
    document = fx.calendar([(a, [(a + 'T23:50:00Z', 5), (a + 'T23:55:00Z', 10)]), (b, [(b + 'T00:30:00Z', 6), (b + 'T00:40:00Z', 4)]),
                            (c, [(c + 'T12:00:00Z', 5)])], through='2024-01-05')
    labels = [x[2] for x in fx.schedule(document)]
    keys = [fx.key('AAA'), fx.key('BBB', '2024-01-01')]
    rows = [fx.bar(k, label, 10 + (n * 7 + i) % 5, 10 + (n * 3 + i) % 7) for i, k in enumerate(keys) for n, label in enumerate(labels)
            if n not in (7, 8, 21) and (n + i) % 6]
    for lag in (0, 1, 59, 60, 120, 604_800):
        with TemporaryDirectory(prefix='research-minute-lag-invented-') as directory:
            directory = Path(directory)
            cfg = fx.config(directory, document, keys, labels[0], labels[3], labels[-1], fx.dual_sma(1, 2, '1.50000000'),
                            lag=lag, policy='allow-missing', capital='40.00000000', fixed='0.01000000', rate=5, slippage=9)
            config = fx.provision(directory, cfg, document, rows)
            with serve(directory, config) as (port, *_):
                data, _ = qualify(port, cfg, document, rows)
                assert all(e['opens_at'] > e['intent']['available_at'] for e in data['events'] if e['intent'])
                if lag <= 120:
                    assert min(e['intent']['delay_seconds'] for e in data['events'] if e['attempt']) == (60 - lag % 60)
                #  The cutoff equals the last release; an all-missing end still values.
                assert data['equity'][-1]['available_at'] == cfg['availability_cutoff']
                settings = get(port, 'configuration')['settings']
                qualify(port, cfg, document, rows, settings | dict(replay_end=labels[21]))
                qualify(port, cfg, document, rows, settings | dict(replay_start=labels[8], evaluation_start=labels[8], replay_end=labels[8]))
            fx.write_private(config, cfg | dict(availability_cutoff=fx.later(cfg['availability_cutoff'], -1)))
            refused(directory, config)


def refused(directory, config, *arguments):
    arguments = arguments or ('--minute-config', config, '--token-file', directory / 'research-token', '--port', '18081')
    done = subprocess.run([web.EXE, *arguments], capture_output=True, timeout=20, cwd=directory, env={'HOME': str(directory)})
    assert done.returncode in (1, 2) and not done.stdout and str(directory).encode() not in done.stderr, done
    return done.returncode


def startup():
    """Strict private configuration, calendar and command line."""
    with TemporaryDirectory(prefix='research-minute-start-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.fixture_c(directory)
        config, token = fx.provision(directory, cfg, document, rows), directory / 'research-token'
        #  The published example must stay valid; only its placeholder paths differ.
        example, sessions = (json.loads((fx.ROOT / f'examples/minute-research-{n}.json').read_text()) for n in ('config', 'calendar'))
        fx.write_private(directory / 'example-calendar.json', sessions)
        fx.write_private(directory / 'example.json', example | dict(database=cfg['database'], calendar=str(directory / 'example-calendar.json')))
        with serve(directory, directory / 'example.json', audit=False) as (port, *_):
            assert get(port, 'configuration')['size'] == dict(releases=720, warmup_releases=50, slots=1440, runnable=True)
        series = cfg['series']
        for change in (dict(schema_version=1), dict(extra=1), dict(database='invented.db'), dict(availability_lag_seconds=604_801),
                       dict(availability_lag_seconds=-1), dict(series=[]), dict(series=[series[0], series[0]]),
                       dict(series=[series[0] | dict(timeframe='1Day')]), dict(series=[series[0] | dict(adjustment='split')]),
                       dict(series=[series[0] | dict(currency='CAD')]), dict(series=[series[0] | dict(asof='2024-02-30')]),
                       dict(series=[series[0], series[0] | dict(asof='2024-01-01')]), dict(replay_start='2024-01-02T14:20:00Z'),
                       dict(replay_end='2024-01-02T14:45:00Z'), dict(sessions_per_year=0)):
            assert refused(directory, fx.write_private(config, cfg | change)) == 1, change
        fx.write_private(config, cfg)
        for bad in (document | dict(schema_version=1), document | dict(sessions=[dict(date='2024-01-02', intervals=[])]),
                    dict(document, extra=1)):
            fx.write_private(directory / 'calendar.json', bad)
            assert refused(directory, config) == 1
        fx.write_private(directory / 'calendar.json', document).chmod(0o644)
        assert refused(directory, config) == 1
        fx.write_private(directory / 'calendar.json', document)
        for arguments in (('--config', config, '--minute-config', config, '--token-file', token), ('--minute-config', config),
                          ('--minute-config', config, '--minute-config', config, '--token-file', token),
                          ('--minute-config', 'minute.json', '--token-file', token)):
            assert refused(directory, config, *arguments) == 2
        assert refused(directory, config, '--config', config, '--token-file', token) == 1


def limits():
    """4,095, 4,096 and 4,097 releases, and slots, are counted before any capture."""
    with TemporaryDirectory(prefix='research-minute-limit-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.large(directory, series=2, releases=4097)
        labels = [x[2] for x in fx.schedule(document)]
        config = fx.provision(directory, cfg, document, rows)
        with serve(directory, config, pause=True) as (port, _, events, send):
            read_event(events, b'S')
            initial = get(port, 'configuration')
            assert initial['size'] == dict(releases=4097, warmup_releases=64, slots=8194, runnable=False)
            base, start = initial['settings'], idle(get(port, 'status'))
            for path in ('apply', 'runs?idle=' + start):
                assert get(port, path, base, 422)['error']['code'] == 'run_too_large'
            assert get(port, 'status')['revision'] == '0'
            os.write(send, b'G')
            for last, count in ((labels[4094], 4095), (labels[4095], 4096)):
                settings = base | dict(replay_end=last)
                assert get(port, 'apply', settings)['size'] == dict(releases=count, warmup_releases=64, slots=2 * count, runnable=True)
                data, _ = qualify(port, cfg, document, rows, settings)
                assert data['summary']['releases'] == count


def measure(name, **shape):
    """One maximum run without the test interposer. Prints observations only."""
    with TemporaryDirectory(prefix='research-minute-large-invented-') as directory:
        directory = Path(directory)
        cfg, document, rows = fx.large(directory, **shape)
        config = fx.provision(directory, cfg, document, rows)
        with serve(directory, config, audit=False) as (port, proc, *_):
            begun = monotonic()
            run_id = submit(port, get(port, 'configuration')['settings'])
            status = settle(port, run_id)
            total = monotonic() - begun
            summary = read(port, 'summary', run_id)
            sizes = {}
            for resource, query in (('summary', {}), ('equity', {}), ('sessions', {}), ('bars', dict(slot=1)), ('events', {}), ('decisions', {})):
                after, widest = 0, 0
                for _ in range(20):
                    q = {} if resource == 'summary' else dict(after=after)
                    code, body = request(port, PREFIX + f'result/{resource}?' + urlencode(dict(run_id=run_id, **q, **query)), raw=True)
                    assert code == 200 and len(body) <= BUDGET[resource], (resource, code, len(body))
                    widest, after = max(widest, len(body)), json.loads(body).get('next_after')
                    if after is None:
                        break
                sizes[resource] = widest
            peak = next(s.split()[1] for s in Path(f'/proc/{proc.pid}/status').read_text().splitlines() if s.startswith('VmHWM'))
            print(f"{name}: {summary['releases']} releases x {len(summary['report']['positions'])} series, {summary['events']} events, "
                  f"{total * 1000:.0f} ms, phases ms {status['elapsed_ms']}, peak {peak} KiB, widest page bytes {sizes}", flush=True)
            return summary


def widest_rows():
    """Every field at its widest must fit the page, so no result can overflow."""
    money, price, time, ratio = '-' + '9' * 29 + '.' + '9' * 8, '9' * 10 + '.' + '9' * 8, '2399-12-31T23:59:59Z', '-1.' + '1' * 24 + 'E+4932'
    count, label = 999_999, dict(sequence=4096, day='2399-12-31', interval=16_384)
    target = dict(sequence=4096, label=time, available_at=time, target=price)
    point = dict(index=4096, **label, label=time, available_at=time, equity=money, cash=money, invested=money, stale_held=32, stale_flat=32,
                 change=money, period_return=ratio, peak_evaluation=4096, loss=money, drawdown=ratio, first_evaluation=4096,
                 last_evaluation=4096, count=4096, any_stale=False)
    attempt = {k: money for k in ('notional', 'commission', 'slippage', 'cash_before', 'cash_after', 'basis_before', 'basis_after',
                                  'released_basis', 'realized_pnl')} | {k: price for k in ('quantity', 'before', 'after', 'open', 'price')}
    rows = dict(equity=point, sessions=point,
                bars=dict(index=4096, day='2399-12-31', interval=16_384, available_at=time, warmup=False,
                          bar=dict(timestamp=time, open=price, high=price, low=price, close=price, volume=price), fast=ratio, slow=ratio,
                          decision=price, event=[count, 'sell', 'insufficient_cash']),
                events=dict(index=count, **label, slot=32, opens_at=time, disposition='insufficient_cash',
                            intent=target | dict(delay_seconds=10**11), attempt=attempt | dict(side='sell')),
                decisions=dict(index=count, **label, evaluation=4096, slot=32, label=time, available_at=time, target=price))
    for name, row in rows.items():
        total = 1024 + PAGE[name] * (len(json.dumps(row, separators=(',', ':'))) + 1)
        assert total <= BUDGET[name], (name, total)
        print(f'widest {name} page: {total} of {BUDGET[name]} bytes')
    place = dict(evaluation=4096, **label, label=time, at=time, equity=money)
    series = dict(provider='synthetic', symbol='Z' * 32, feed='synthetic', adjustment='raw', timeframe='1Min', currency='USD', asof='2399-12-31')
    position = dict(series=series, shares=price, remaining_basis=money, invested_value=money, realized_pnl=money, unrealized_pnl=money,
                    mark=target | dict(day='2399-12-31', stale=False), desired=target, unresolved=target)
    total = 32 * (len(json.dumps(position, separators=(',', ':'))) + 1) + 6 * len(json.dumps(place)) + 12 * 70 + 20 * 60 + 4096
    assert total <= 64_512 - 1024, total
    print(f'widest summary: {total} of {BUDGET["summary"]} bytes')


def published(name, directory, benchmark=None):
    """Provision a fixture and print the oracle's documents for the browser."""
    if name == 'max' or name == 'over':
        built = fx.large(directory) if name == 'max' else fx.large(directory, series=2, releases=4097)
        fx.provision(directory, *built)
        print('{}')
        return
    cfg, document, rows = built = fx.FIXTURES[name](directory)
    fx.provision(directory, *built)
    want = oracle.expected(cfg, document, rows)
    texts = {k: [r | {f: fx.money(r[f]) for f in ('equity', 'change', 'loss')} | dict(period=None, fraction=float(r['fraction']))
                 for r in want[k]] for k in ('equity', 'sessions')}
    bars = {s: [b | {k: None if b[k] is None else float(b[k]) for k in ('fast', 'slow')} for b in r] for s, r in want['bars'].items()}
    compared = {}
    if benchmark:
        #  Exact fractions travel as text; the browser test compares approximately.
        c = comparison.expected(narrowed(cfg, dict(series=range(1, len(cfg['series']) + 1), benchmark=benchmark)), document, rows, want)
        names = ('strategy_wealth', 'benchmark_wealth', 'relative_wealth', 'cumulative_return', 'active_return', 'loss')
        compared = dict(comparison=dict(
            execution=c['execution'], costs=c['costs'], identity=c['identity'], account=c['passive']['account'], excess=c['totals'][0],
            **{clock: dict(stats=[None if x is None else float(x) for x in view[0][1:]],
                           rows=[dict(benchmark=fx.money(p['equity']), **{k: None if x is None else float(x) for k, x in zip(names, w[-6:])})
                                 for w, p in zip(view[1:], c['passive'][key], strict=True)])
               for clock, key, view in (('releases', 'equity', c['views']['releases']), ('sessions', 'sessions', c['views']['sessions']))}))
    print(json.dumps(dict(texts, bars=bars, events=want['events'], decisions=want['decisions'], positions=want['positions'],
                          account=want['account'], counts=want['counts'], run_sha256=want['run_sha256'], **compared)))


def main():
    if len(sys.argv) in (4, 5) and sys.argv[1] == '--fixture':
        published(sys.argv[2], Path(sys.argv[3]).resolve(), *map(json.loads, sys.argv[4:]))
        return
    widest_rows()
    if '--benchmark' in sys.argv:
        measure('typical')
        measure('dense', dense=True)
        measure('wide', wide=True)
        return
    for check in (strict_timing, dual_clocks, settlement, boundaries, consistency, browser_controls, selection, startup, lifecycle, failures, finalization, clocks, limits):
        check()
        print('passed:', check.__name__, flush=True)
    summary = measure('maximum', dense=True)
    assert summary['releases'] * len(summary['report']['positions']) == 131_072
    measure('widest', releases=600, wide=True)
    print('Embedded minute research: independent oracle, chronology, lifecycle, limits and negative controls passed')


if __name__ == '__main__':
    main()
