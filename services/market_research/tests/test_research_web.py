# SPDX-License-Identifier: Apache-2.0
"""Run the actual embedded executable and the independent STRATEGY-002 oracle."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing, contextmanager
from copy import deepcopy
from decimal import Decimal, localcontext
from fractions import Fraction
from hashlib import sha256
import http.client
import json
import math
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

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'app/backtest/tests'))
from test_research import STRATEGIES, fixture, make_db, schema, set_kind, write_private
from research_oracle import KEY_FIELDS, Q, exact, simulate

EXE = ROOT / 'build/bin/market-backtest-terminal'
ASSETS = ROOT / 'build/research-terminal/generated/manifest.json'
AUDIT = ROOT / 'build/research-terminal/research_audit.so'
TOKEN = 'b0123456789ABCDF' * 4
PREFIX = '/api/v1/research/'
LIMIT = 131_072
INSERT = ('INSERT INTO bars(provider,symbol,feed,adjustment,timeframe,currency,asof,timestamp,'
          'open,high,low,close,volume) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)')


def request(port, path, body=None, token=TOKEN, headers=None, raw=False, limit=LIMIT):
    authority = f'127.0.0.1:{port}'
    hdr = {} if token is None else {'Authorization': 'Bearer ' + token}
    if body is not None:
        hdr |= {'Origin': 'http://' + authority, 'Content-Type': 'application/json'}
        if not isinstance(body, bytes):
            body = json.dumps(body, separators=(',', ':')).encode('ascii')
    with closing(http.client.HTTPConnection('127.0.0.1', port, timeout=4)) as connection:
        connection.request('GET' if body is None else 'POST', path, body, hdr | (headers or {}))
        reply = connection.getresponse()
        content = reply.read(limit + 1)
        assert len(content) <= limit
        if reply.getheader('Cache-Control') is not None:
            assert reply.getheader('Cache-Control') == 'no-store'
            assert reply.getheader('X-Frame-Options') == 'DENY'
            assert reply.getheader('X-Content-Type-Options') == 'nosniff'
            assert reply.getheader('Access-Control-Allow-Origin') is None
        if not raw and reply.getheader('Content-Type', '').startswith('application/json'):
            content = json.loads(content)
        return reply.status, content


def get(port, path, body=None, code=200):
    status, result = request(port, PREFIX + path, body)
    assert status == code, (path, status, result)
    return result


def provision(directory, count=4, sessions=90, incomplete=True):
    cfg, calendar, rows = fixture(directory, count, sessions, incomplete=incomplete)
    set_kind(cfg, 'dual_sma')
    path = write_private(directory / 'research.json', cfg)
    write_private(directory / 'research-token', TOKEN + '\n')
    db = make_db(Path(cfg['database']), rows)
    return cfg, calendar, rows, path, db


@contextmanager
def server(directory, config, audit=True, pause=False, option='--config', extra=None, inherit=()):
    with socket.socket() as reservation:
        reservation.bind(('127.0.0.1', 0))
        port = reservation.getsockname()[1]
    events, emit = os.pipe()
    release, send = os.pipe()
    env = {'HOME': str(directory), 'LANG': 'C', 'PATH': '/nonexistent', 'TZ': 'UTC'}
    if audit:
        env |= {'LD_PRELOAD': str(AUDIT), 'RESEARCH_EVENTS': str(emit)}
    if pause:
        env['RESEARCH_RELEASE'] = str(release)
    env |= extra or {}
    proc = subprocess.Popen([EXE, option, config, '--token-file', directory / 'research-token', '--port', str(port)],
                            env=env, cwd=directory, stdout=subprocess.PIPE, stderr=subprocess.PIPE, pass_fds=(emit, release, *inherit))
    os.close(emit)
    os.close(release)
    try:
        for _ in range(200):
            try:
                if request(port, '/api/v1/health', token=None)[0] == 200:
                    break
            except ConnectionRefusedError:
                pass
            assert proc.poll() is None, proc.communicate()
            sleep(.01)
        else:
            raise AssertionError('No health response')
        yield port, proc, events, send
        proc.send_signal(signal.SIGTERM)
        stdout, stderr = proc.communicate(timeout=20)
        assert (proc.returncode, stdout, stderr) == (0, b'market-backtest-terminal: ready\nmarket-backtest-terminal: stopped\n', b'')
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.communicate(timeout=5)
        os.close(events)
        os.close(send)


def read_event(fd, expected):
    assert select.select([fd], [], [], 5)[0] and os.read(fd, 1) == expected


def idle(status):
    return f"{status['instance']}-{status['revision']}"


def submit(port, settings, expected=None):
    expected = expected or idle(get(port, 'status'))
    status = get(port, 'runs?' + urlencode({'idle': expected}), settings, 202)
    assert status['run_id'] != expected
    return status['run_id']


def settle(port, run_id, wanted='completed'):
    for _ in range(2000):
        status = get(port, 'status')
        assert status['run_id'] == run_id, status
        if status['state'] in ('completed', 'failed'):
            assert status['state'] == wanted, status
            return status
        sleep(.005)
    raise AssertionError('Run did not settle')


def clear(port, run_id):
    return get(port, 'acknowledge', {'schema_version': 1, 'run_id': run_id})


def page(port, name, run_id, **query):
    return get(port, 'result/' + name + '?' + urlencode({'run_id': run_id, **query}))


def pages(port, name, summary, **query):
    after = 0
    while after is not None:
        data = page(port, name, summary['run_id'], after=after, **query)
        assert data['after'] == after and data['run_sha256'] == summary['run_sha256']
        indices = [r['index'] for r in data['rows']]
        assert indices == sorted(set(indices)) and (not indices or after < indices[0] <= indices[-1] <= data['extent'])
        assert len(indices) <= (256 if name in ('bars', 'equity') else 64)
        after = data['next_after']
        if after is not None:
            assert after == indices[-1]
        yield from data['rows']


def convert(cfg, settings):
    private = deepcopy(cfg)
    private.update(settings)
    private['series'] = [cfg['series'][i - 1] for i in settings['series']]
    private['openings'] = [x for x in cfg['openings'] if settings['replay_start'] <= x['date'] <= settings['replay_end']]
    return private


def web_strategy(kind):
    return {'type': kind, 'parameters': {k: exact(Decimal(v)) if k.endswith('_threshold') else v
                                        for k, v in STRATEGIES[kind].items()}}


def compare(port, summary, cfg, calendar, rows):
    trace, expected, _ = simulate(cfg, calendar, Path(cfg['calendar']).read_bytes(), rows)
    observed = deepcopy(summary['report'])
    data = list(pages(port, 'equity', summary))
    expected_events = []
    decisions = []
    # Decode the oracle's independently generated trace (never a CLI process).
    wire, offset = [], 0
    while offset < len(trace):
        sep = trace.index(b':', offset)
        length = int(trace[offset:sep]); offset = sep + 1
        wire.append(trace[offset:offset + length].decode('ascii')); offset += length
    slots = len(cfg['series'])
    peak = Decimal(cfg['starting_capital'])
    latest = [None] * slots
    prior = []
    observed_bars = {tuple(r[:8]): r[8:] for r in rows}
    for i, field in enumerate(wire):
        if field != 'opening':
            continue
        sequence, day, opening, label = int(wire[i + 1]), *wire[i + 2:i + 5]
        at = i + 5
        while wire[at] != 'release':
            kind, slot, origin = wire[at], int(wire[at + 1]), int(wire[at + 2]); at += 3
            event = dict(index=len(expected_events) + 1, sequence=sequence, slot=slot, date=day, opens_at=opening,
                         disposition=kind.replace('-', '_'), intent=prior[origin - 1][slot - 1] if origin else None,
                         attempt=None)
            if kind != 'missing':
                side, qty, before, after, opened, price, notional, fee, cash, _, _, realized, _ = wire[at:at + 13]
                at += 13
                event['attempt'] = dict(side=side, quantity=qty, before=before, after=after, open=opened, price=price,
                                        notional=notional, commission=fee, cash_after=cash, realized_pnl=realized)
            expected_events.append(event)
        stamp, phase = wire[at + 1:at + 3]; at += 3
        if phase == 'evaluation':
            cash, _, _, _, invested, equity = wire[at:at + 6]
            stale = int(wire[at + 10]); at += 11
            item = data[sequence - summary['warmup_sessions'] - 1]
            loss = (Decimal(equity) - max(peak, Decimal(equity))) / max(peak, Decimal(equity))
            peak = max(peak, Decimal(equity))
            assert cash == item['cash'] and invested == item['invested'] and equity == item['equity']
            assert item['sequence'] == sequence and item['date'] == day and item['available_at'] == stamp
            assert item['stale_holdings'] == stale and math.isclose(float(item['drawdown']), float(loss), abs_tol=2e-15)
            for _ in range(slots):
                at += 2 if int(wire[at]) else 1
        row = []
        for slot, position in enumerate(expected['positions'], 1):
            key = tuple(position['series'][f] for f in KEY_FIELDS)
            obs = observed_bars.get((*key, label))
            if obs is not None:
                latest[slot - 1] = (sequence, stamp, exact(Decimal(obs[3]) * Q))
            target = wire[at + slot - 1]
            intent = dict(sequence=sequence, available_at=stamp, target=target) if target else None
            if intent:
                decisions.append(dict(index=(sequence - 1) * slots + slot, slot=slot, intent=intent))
            row.append(intent)
        prior.append(row)

    assert list(pages(port, 'events', summary)) == expected_events
    assert list(pages(port, 'decisions', summary)) == decisions
    for slot, position in enumerate(observed['positions'], 1):
        key = tuple(position['series'][f] for f in KEY_FIELDS)
        reference = latest[slot - 1]
        assert position.pop('mark') == (None if reference is None else dict(price=reference[2], available_at=reference[1],
                                                                          stale=reference[0] != summary['sessions']))
        bars = list(pages(port, 'bars', summary, slot=slot))
        by_label = {r['bar']['timestamp']: r for r in bars}
        selected = {r[7]: r[8:] for r in rows if r[:7] == key and cfg['replay_start'] <= r[7][:10] <= cfg['replay_end']}
        assert sorted(by_label) == sorted(selected)
        for label, bar in by_label.items():
            assert [bar['bar'][f] for f in ('open', 'high', 'low', 'close', 'volume')] == [exact(Decimal(v) * Q) for v in selected[label]]
        kind = cfg['strategy']['type']
        params = cfg['strategy']['parameters']
        closes, gains, losses = [], Decimal(0), Decimal(0)
        for row in bars:
            closes.append(Decimal(row['bar']['close']))
            fast = slow = None
            if kind == 'dual_sma':
                def sma(period):
                    return sum(closes[-period:]) / period if len(closes) >= period else None
                fast, slow = sma(params['fast_period']), sma(params['slow_period'])
            elif kind == 'rsi' and len(closes) > 1:
                period = params['period']
                delta = closes[-1] - closes[-2]
                gain, loss = max(delta, Decimal(0)), max(-delta, Decimal(0))
                if len(closes) <= period + 1:
                    gains, losses = gains + gain / period, losses + loss / period
                else:
                    gains, losses = (gains * (period - 1) + gain) / period, (losses * (period - 1) + loss) / period
                if len(closes) > period:
                    fast = 100 * gains / (gains + losses) if gains + losses else 50
            for name, value in [('fast', fast), ('slow', slow)]:
                assert (row[name] is None if value is None else
                        math.isclose(float(row[name]), float(value), abs_tol=2e-12, rel_tol=2e-12)), (name, row, value)
        assert [(r['index'], r['fill']) for r in bars if r['fill'] is not None] == [
            (r['sequence'], [r['index'], r['attempt']['side']]) for r in expected_events if r['slot'] == slot and r['disposition'] == 'fill']
    for key, value in expected['performance'].items():
        if isinstance(value, float):
            assert isinstance(observed['performance'][key], str) and math.isclose(float(observed['performance'][key]), value,
                                                                                  abs_tol=2e-12, rel_tol=2e-12)
            observed['performance'][key] = value
    assert observed == expected, (observed, expected)


def functional(directory):
    cfg, calendar, rows, config, db = provision(directory)
    before, structure = db.read_bytes(), schema(db)
    with server(directory, config, pause=True) as (port, proc, events, send):
        read_event(events, b'S')
        assert any(f'0100007F:{port:04X}' in line and ' 0A ' in line
                   for line in Path(f'/proc/{proc.pid}/net/tcp').read_text().splitlines())
        inventory = json.loads(ASSETS.read_bytes())
        assert set(inventory) == {'/research', '/charts-assets/terminal.js', '/charts-assets/terminal.css', '/charts-assets/notices.txt'}
        for path, asset in inventory.items():
            code, data = request(port, path, token=None, raw=True, limit=393_216)
            assert code == 200 and sha256(data).hexdigest() == asset['sha256']
            for private in (str(directory), TOKEN, 'INVENT00'):
                assert private.encode() not in data
        for path in ('/', '/charts', '/history', '/api/v1/history/symbols', '/api/v1/demo/bars', '/api/v1/collection/status', '/api/v1/sync/status'):
            assert request(port, path)[0] == 404, path
        for path in ('configuration', 'status', 'result/summary', 'result/equity', 'result/bars', 'result/events', 'result/decisions'):
            for key in (None, 'a' * 64, 'c' * 64):
                assert request(port, PREFIX + path, token=key)[0] == 401
        for path in ('apply', 'runs', 'acknowledge'):
            assert request(port, PREFIX + path, {}, token=None)[0] == 401
        for field in ({'Host': f'localhost:{port}'}, {'Origin': f'http://localhost:{port}'}):
            assert request(port, PREFIX + 'apply', {}, headers=field)[0] == 400
        assert request(port, PREFIX + 'status?' + 'x' * 512)[0] == 414
        assert request(port, PREFIX + 'apply', b' ' * 2049)[0] in (400, 413)
        assert request(port, PREFIX + 'apply', {}, headers={'Content-Type': 'text/plain'})[0] == 415
        initial = get(port, 'configuration')
        assert str(directory) not in str(initial) and TOKEN not in str(initial) and initial['approved_series'] == cfg['series']
        base = initial['settings']
        for changes in ({'database': cfg['database']}, {'calendar': cfg['calendar']}, {'series': [1, 1]}, {'series': [5]},
                        {'replay_start': '1999-12-31'}, {'maximum_target_quantity': '0.00000000'}, {'starting_capital': 32},
                        {'fixed_commission': '00.33000000'}, {'strategy': dict(type='cash', parameters={'bogus': 1})}):
            get(port, 'apply', base | changes, 400)
        duplicate = json.dumps(base).replace('"schema_version": 1', '"schema_version": 1,"schema_versio\\u006e":1')
        get(port, 'apply', duplicate.encode(), 400)
        state = get(port, 'status')
        assert state['state'] == 'idle'
        future = base | {'replay_start': calendar['sessions'][1]['date'], 'series': [4, 2, 1]}
        assert get(port, 'apply', future) == future | {'series': [1, 2, 4]}
        assert get(port, 'status') == state
        # Lose the admission response by closing the client socket before reading it.
        body = json.dumps(future).encode('ascii')
        path = PREFIX + 'runs?' + urlencode({'idle': idle(state)})
        with socket.create_connection(('127.0.0.1', port), timeout=2) as lost:
            lost.sendall(f'POST {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\n'
                         f'Authorization: Bearer {TOKEN}\r\nContent-Type: application/json\r\nContent-Length: {len(body)}\r\n\r\n'.encode() + body)
            lost.shutdown(socket.SHUT_WR)
            read_event(events, b'H')
        running = get(port, 'status')
        run_id = running['run_id']
        assert running['state'] == 'capturing'
        get(port, path.removeprefix(PREFIX), future, 409)
        get(port, f'result/summary?run_id={run_id}', code=409)
        get(port, 'acknowledge', {'schema_version': 1, 'run_id': run_id}, 409)
        assert request(port, '/api/v1/health', token=None)[0] == 200
        missing = calendar['sessions'][9]['label_utc']
        added = (*tuple(cfg['series'][1][f] for f in KEY_FIELDS), missing, *((1_700_000_000,) * 4), 1)
        with closing(sqlite3.connect(db, isolation_level=None, timeout=2)) as writer:
            writer.execute('BEGIN IMMEDIATE')
            writer.execute(INSERT, added)
            os.write(send, b'G')
            writer.execute('COMMIT')
        read_event(events, b'C')
        settle(port, run_id)
        frozen = page(port, 'summary', run_id)
        compare(port, frozen, convert(cfg, future), calendar, rows)
        assert page(port, 'summary', run_id) == frozen
        assert clear(port, run_id)['state'] == 'idle'
        get(port, path.removeprefix(PREFIX), future, 409)
        get(port, f'result/summary?run_id={run_id}', code=409)
        current = submit(port, future)
        settle(port, current)
        fresh = page(port, 'summary', current)
        assert frozen['report']['run']['replay_sha256'] != fresh['report']['run']['replay_sha256']
        compare(port, fresh, convert(cfg, future), calendar, [*rows, added])
        clear(port, current)
        after_import = db.read_bytes()
        for kind in STRATEGIES:
            settings = base | {'strategy': web_strategy(kind)}
            old_idle = idle(get(port, 'status'))
            with ThreadPoolExecutor(2) as pool:
                attempts = list(pool.map(lambda _: request(port, PREFIX + 'runs?idle=' + old_idle, settings), range(2)))
            assert sorted(c for c, _ in attempts) == [202, 409]
            run_id = next(value['run_id'] for code, value in attempts if code == 202)
            settle(port, run_id)
            compare(port, page(port, 'summary', run_id), convert(cfg, settings), calendar, [*rows, added])
            clear(port, run_id)
        failure = submit(port, base | {'missing_policy': 'complete'})
        assert settle(port, failure, 'failed')['diagnostic'] == 'incomplete_replay'
        get(port, f'result/equity?run_id={failure}', code=409)
        clear(port, failure)
        assert before != after_import and db.read_bytes() == after_import and schema(db) == structure
    with server(directory, config) as (port, _, _, _):
        get(port, f'result/summary?run_id={run_id}', code=409)
        assert old_idle.split('-')[0] != get(port, 'status')['instance']


def benchmark(directory, slots, sessions, wide=False, dense=False):
    cfg, calendar, rows = fixture(directory, slots, sessions, incomplete=False)
    if wide:
        cfg['series'] = [k | {'symbol': f"Z{int(k['symbol'][-2:]):031d}"} for k in cfg['series']]
        rows = [(*r[:1], f'Z{int(r[1][-2:]):031d}', *r[2:8], *((999_999_999_999_999_999,) * 5)) for r in rows]
        cfg.update(starting_capital='1000000000000000000000000000.00000000', maximum_target_quantity='9999999999.99999999',
                   fixed_commission='100000000000000000000.00000000', commission_bps=10_000, slippage_bps=0, periods_per_year=366)
        set_kind(cfg, 'buy_hold', {'target_shares': cfg['maximum_target_quantity']})
    elif dense:
        # Alternate both SMAs' regime on every release for all slots. Enough
        # cash to settle all candidates; force a near-capacity event log while
        # retaining the entire 32 × 4096 input grid.
        alternate = {item['label_utc']: (12 + 2 * (i % 2)) * 100_000_000 for i, item in enumerate(calendar['sessions'])}
        rows = [(*r[:8], *((alternate[r[7]],) * 4), 1) for r in rows]
        cfg.update(starting_capital='10000.00000000', evaluation_start=cfg['replay_start'])
        set_kind(cfg, 'dual_sma', {'fast_period': 1, 'slow_period': 2, 'target_shares': '1.25000000'})
    else:
        set_kind(cfg, 'dual_sma')
    config = write_private(directory / 'research.json', cfg)
    write_private(directory / 'research-token', TOKEN + '\n')
    db = make_db(Path(cfg['database']), rows)
    digest = sha256(db.read_bytes()).digest()
    with server(directory, config, audit=False) as (port, proc, _, _):
        settings = get(port, 'configuration')['settings']
        payload = json.dumps(settings, separators=(',', ':')).encode()
        print(f'{slots} × {sessions}, request {len(payload)} bytes' + (' (dense settlement)' if dense else ''))
        if wide:
            get(port, 'apply', payload + b' ' * (2048 - len(payload)))
            longest = settings | {'strategy': {'type': 'rsi', 'parameters': {'period': 4096, 'entry_threshold': '99.99999999',
                                                                             'exit_threshold': '100.00000000', 'target_shares': cfg['maximum_target_quantity']}}}
            assert get(port, 'apply', longest) == longest
        start = monotonic(); run_id = submit(port, settings); status = settle(port, run_id)
        print(f'  admission through completion: {(monotonic() - start) * 1000:.1f} ms')
        print(f"  worker phase milliseconds: {status['elapsed_ms']}")
        summary = page(port, 'summary', run_id)
        print(f"  retained events: {summary['events']}")
        if dense:
            assert summary['events'] == slots * (sessions - 2)
        for resource, params in [('summary', {}), ('equity', {}), ('bars', {'slot': 1}), ('events', {})]:
            url = PREFIX + 'result/' + resource + '?' + urlencode({'run_id': run_id, **params})
            t = monotonic(); status, data = request(port, url, raw=True)
            assert status == 200, (resource, status, data)
            print(f'  {resource}: {len(data)} bytes, {(monotonic() - t) * 1000:.2f} ms')
        print('  ' + next(s.strip() for s in Path(f'/proc/{proc.pid}/status').read_text().splitlines() if s.startswith('VmHWM:')))
        if wide:
            assert len(page(port, 'bars', run_id, slot=1)['rows']) == 256
            assert page(port, 'bars', run_id, slot=1, after=256)['rows'][0]['index'] == 257
    assert sha256(db.read_bytes()).digest() == digest


def edge_cases(directory):
    cfg, calendar, original = fixture(directory, 1, 5, incomplete=False, warm=2)
    cfg.update(starting_capital='0.00000001', fixed_commission='0.00000000', commission_bps=0, slippage_bps=0)
    set_kind(cfg, 'buy_hold', {'target_shares': '1.00000000'})
    rows = [(*r[:8], 1, 1_000_000_000, 1, 1_000_000_000, 0) for r in original]
    config = write_private(directory / 'research.json', cfg)
    write_private(directory / 'research-token', TOKEN)
    db = make_db(Path(cfg['database']), rows)
    before = db.read_bytes()
    with server(directory, config) as (port, _, _, _):
        base = get(port, 'configuration')['settings']
        # Two evaluation sessions one calendar day apart, huge return with a
        # representable extended-range CAGR that JSON Number cannot represent.
        second = calendar['sessions'][3]['date']
        run_id = submit(port, base | {'replay_end': second})
        settle(port, run_id)
        summary = page(port, 'summary', run_id)
        cagr = summary['report']['performance']['cagr']
        assert isinstance(cagr, str) and Decimal(cagr).is_finite() and math.isinf(float(cagr))
        assert summary['report']['portfolio']['final_equity'] == '10.00000000'
        clear(port, run_id)
    assert db.read_bytes() == before
    # Validate an approved range containing an unscheduled day, then select only that day.
    calendar['through_date'] = '2000-01-08'
    write_private(Path(cfg['calendar']), calendar)
    cfg['replay_end'] = '2000-01-08'
    write_private(config, cfg)
    with server(directory, config) as (port, _, _, _):
        base = get(port, 'configuration')['settings']
        day = '2000-01-08'
        run_id = submit(port, base | {'replay_start': day, 'evaluation_start': day, 'replay_end': day})
        settle(port, run_id)
        summary = page(port, 'summary', run_id)
        assert summary['baseline'] == {'capital': cfg['starting_capital'], 'opens_at': None}
        assert summary['report']['portfolio']['final_equity'] == cfg['starting_capital']
        assert not list(pages(port, 'equity', summary))
        assert not list(pages(port, 'bars', summary, slot=1))
    assert db.read_bytes() == before


def drawdown_rounding(directory):
    cfg, calendar, template = fixture(directory, 1, 6, warm=0)
    cfg.update(starting_capital='1000000000000000000000000000.00000000', maximum_target_quantity='1000000.00000000',
               fixed_commission='0.00000000', commission_bps=0, slippage_bps=0)
    set_kind(cfg, 'buy_hold', {'target_shares': '1000000.00000000'})
    # Initial target, the next opening fill at $100, then the four closing marks.
    opening = 100 * 10**8
    closes = [opening, opening, 730_386_227_847_392_629, 31_416_004_253_050_149,
              998_552_299_271_404_961, 299_582_075_675_188_080]
    rows = [(*r[:8], opening, max(opening, close), min(opening, close), close, 1)
            for r, close in zip(template, closes, strict=True)]
    config = write_private(directory / 'research.json', cfg)
    write_private(directory / 'research-token', TOKEN)
    db = make_db(Path(cfg['database']), rows)
    before = db.read_bytes()
    # Independent arbitrary-size integer fractions over the eight-decimal grid.
    equity = [10**35 + (close - opening) * 10**6 for close in closes]
    first = Fraction(equity[2] - equity[3], equity[2])
    second = Fraction(equity[4] - equity[5], equity[4])
    assert second > first
    with server(directory, config) as (port, _, _, _):
        run_id = submit(port, get(port, 'configuration')['settings'])
        status = settle(port, run_id)
        summary = page(port, 'summary', run_id)
        assert summary['run_sha256'] == status['run_sha256']
        points = list(pages(port, 'equity', summary))
        performance = summary['report']['performance']
        assert performance['peak_at'] == calendar['sessions'][4]['eligible_utc']
        assert performance['trough_at'] == calendar['sessions'][5]['eligible_utc']
        # Check the decimal wire values directly, without another binary64 rounding.
        curve = [Fraction(point['drawdown']) for point in points]
        assert [Fraction(point['equity']) * 10**8 for point in points] == equity
        assert curve[:3] == [0, 0, 0] and curve[4] == 0
        assert -curve[5] == Fraction(performance['maximum_drawdown'])
        # Relative, scaled to the loss: reject wrong magnitudes even at 1e-12.
        for projected, loss in [(curve[3], first), (curve[5], second)]:
            assert abs(projected + loss) <= loss * Fraction(1, 10**15)
        with localcontext() as context:
            context.prec = 80  # Include all monetary digits and resolve the two exact-loss candidates.
            compare(port, summary, cfg, calendar, rows)
    assert db.read_bytes() == before


def shutdown_drain(directory):
    _, _, _, config, db = provision(directory)
    before = db.read_bytes()
    with server(directory, config, pause=True) as (port, proc, events, send):
        read_event(events, b'S')
        submit(port, get(port, 'configuration')['settings'])
        read_event(events, b'H')
        proc.send_signal(signal.SIGTERM)
        sleep(.05)
        assert proc.poll() is None, 'Process did not drain the already admitted worker'
        os.write(send, b'G')
        read_event(events, b'C')
    assert db.read_bytes() == before


def late_failure(directory):
    cfg, calendar, template = fixture(directory, 1, 7, incomplete=False, warm=2)
    close = [4, 3, 2, 3, 4, 5, 1]
    # Enter at the RSI=0 release, target flat on the next rising release, then
    # attempt the sale at a one-tick open; adverse rounding gives zero.
    opens = [4, 3, 2, 3, Decimal('0.00000001'), 5, 1]
    rows = [(*r[:8], *(int(Decimal(x) / Q) for x in (op, max(op, cl), min(op, cl), cl)), 1)
            for r, op, cl in zip(template, opens, close, strict=True)]
    set_kind(cfg, 'rsi', {'period': 1, 'entry_threshold': 0, 'exit_threshold': 100, 'target_shares': '1.00000000'})
    config = write_private(directory / 'research.json', cfg)
    write_private(directory / 'research-token', TOKEN)
    db = make_db(Path(cfg['database']), rows)
    before = db.read_bytes()
    with server(directory, config) as (port, _, _, _):
        base = get(port, 'configuration')['settings']
        run_id = submit(port, base)
        assert settle(port, run_id, 'failed')['diagnostic'] == 'simulation_failed'
        get(port, f'result/summary?run_id={run_id}', code=409)
        assert clear(port, run_id)['state'] == 'idle'
        recovery = submit(port, base | {'slippage_bps': 0})
        settle(port, recovery)
        compare(port, page(port, 'summary', recovery), convert(cfg, base | {'slippage_bps': 0}), calendar, rows)
    assert db.read_bytes() == before


def main():
    if len(sys.argv) == 3 and sys.argv[1] == '--fixture-max':
        provision(Path(sys.argv[2]).resolve(), count=32, sessions=4096, incomplete=False)
        print('{}')
        return
    if len(sys.argv) > 1 and sys.argv[1] == '--fixture':
        directory = Path(sys.argv[2]).resolve()
        cfg, calendar, rows, _, _ = provision(directory)
        expected = {}
        for kind in STRATEGIES:
            set_kind(cfg, kind)
            _, report, _ = simulate(cfg, calendar, Path(cfg['calendar']).read_bytes(), rows)
            expected[kind] = {k: report[k] for k in ('portfolio', 'execution')}
        print(json.dumps(expected))
        return
    if '--benchmark' in sys.argv:
        for s, n in [(10, 2520), (32, 4096)]:
            with TemporaryDirectory(prefix='research-benchmark-invented-') as directory:
                benchmark(Path(directory), s, n)
        with TemporaryDirectory(prefix='research-dense-invented-') as directory:
            benchmark(Path(directory), 32, 4096, dense=True)
        return
    with TemporaryDirectory(prefix='research-web-invented-') as directory:
        functional(Path(directory))
    with TemporaryDirectory(prefix='research-edge-invented-') as directory:
        edge_cases(Path(directory))
    with TemporaryDirectory(prefix='research-drawdown-invented-') as directory:
        drawdown_rounding(Path(directory))
    with TemporaryDirectory(prefix='research-shutdown-invented-') as directory:
        shutdown_drain(Path(directory))
    with TemporaryDirectory(prefix='research-failure-invented-') as directory:
        late_failure(Path(directory))
    with TemporaryDirectory(prefix='research-wide-invented-') as directory:
        benchmark(Path(directory), 32, 300, wide=True)
    links = '\n'.join(subprocess.check_output(cmd, text=True).lower() for cmd in (["ldd", EXE], ["nm", EXE]))
    assert not any(name in links for name in ('curl', 'alpaca__', 'market__data_access', 'market__web__server__history__'))
    print('Embedded research HTTP, independent oracle, snapshot and read-only checks passed')


if __name__ == '__main__':
    main()