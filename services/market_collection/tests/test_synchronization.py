# SPDX-License-Identifier: Apache-2.0
"""Invented calendar, real embedded terminal, independently encoded Unix peer."""
from contextlib import closing
from datetime import date, timedelta
from pathlib import Path
import json
import os
import select
import sqlite3
import tempfile
import threading
import time
import unittest

from test_collection import (COMPLETE, EXPECTED, HISTORY, PAGE, ROOT, SUBMISSION, Fixture, Terminal, certificates,
                             mock_peer, private_file, response, sample, server, signed, wait_for)
from test_export_import import HEADER, digest
from test_history import BASE, add, availability, writable

PREFIX = '/api/v1/sync/'
DAYS = ['2020-02-28', '2020-02-29', '2021-02-27', '2022-03-02']
SCOPE = SUBMISSION | {'start': '2015-01-01', 'end': '2024-12-31'}


def calendar(days=DAYS):
    return {'schema_version': 1, 'calendar_id': 'invented/1', 'timezone': 'America/New_York',
            'from_date': '2015-01-01', 'through_date': '2399-12-31',
            'sessions': [dict(date=d, label_utc=d+'T05:00:00Z', eligible_utc=d+'T22:00:00Z') for d in days]}


class SyncTerminal(Terminal):
    extra = ()

    def args(self):
        return super().args() + ['--calendar', self.root / 'calendar.json', *self.extra]

    def sync(self, route='status', body=None, status=200, **kwargs):
        code, headers, data = self.http(PREFIX + route, body, **kwargs)
        assert code == status, (route, code, data)
        assert len(data) <= 4096
        assert headers.get('Cache-Control') == 'no-store'
        assert headers.get('Access-Control-Allow-Origin') is None
        return json.loads(data)

    def plan(self, scope=SCOPE):
        self.sync('plan', scope, 202)
        return self.settled()

    def settled(self):
        def state():
            p = self.sync()['plan']
            return p if p and not p['active'] else None
        wait_for(state, seconds=8)
        return state()

    def action(self, route, p, status=202, **changes):
        ref = {'schema_version': 1, 'submission_id': p['submission_id'],
               'operation': p['operation'] + (route in ('execute', 'retry-import'))}
        if route == 'execute':
            ref |= {k: p[k] for k in ('batch_first', 'batch_last')}
        return self.sync(route, ref | changes, status)


class Peer:
    def __init__(self):
        self.runs = {}
        self.export = True
        self.collection_gate = None
        self.export_gate = None
        self.reject_on = None
        self.reject = 'rate_limited'
        self.export_mode = None

    def __call__(self, request):
        if request['op'] == 'collect':
            if self.collection_gate:
                self.collection_gate.wait(6)
            if len(self.runs) + 1 == self.reject_on:
                if self.reject == 'lost':
                    return None
                return {'v': 1, 'request_id': 1, 'disposition': 'failed', 'ok': False, 'category': self.reject}
            run = f'R{len(self.runs)+1:05d}'
            self.runs[run] = request
            return COMPLETE | dict(requested_symbols=1, missing_symbols=0, run_id=run,
                                   observations=2 if self.export_mode in ('two_rows', 'conflict') else 1)
        assert request['op'] == 'export_dataset', request
        if self.export_gate:
            self.export_gate.wait(6)
        if not self.export:
            return {'v': 1, 'request_id': 1, 'disposition': 'failed', 'ok': False, 'category': 'export_disabled'}
        run = request['run_id']
        req = self.runs[run]
        payload = sample()
        name, day, mapping, hour, feed = req['symbols'][0], req['start'], req['asof'], '05', 'sip'
        if self.export_mode == 'off_calendar': hour = '06'
        if self.export_mode == 'wrong_symbol': name = 'OTHER'
        if self.export_mode == 'wrong_mapping': mapping = '2023-12-31'
        if self.export_mode == 'wrong_feed': feed = 'iex'
        if self.export_mode == 'out_of_range': day = '2020-01-01'
        payload['dataset'].update(source_run_id=run, asof=mapping, feed=feed)
        def row(d, price):
            return f'{name},{d}T{hour}:00:00Z,{price},102.12345678,100.00000001,101.23456789,12000.00000000,alpaca,{feed},raw\n'
        payload['csv'] = HEADER + row(day, '101.12345678')
        if self.export_mode in ('two_rows', 'conflict'):
            payload['dataset']['observation_count'] = 2
            payload['csv'] += row('2020-02-29', '101.12345678')
        signed(payload)
        if self.export_mode == 'corrupt': payload['dataset_sha256'] = '0' * 64
        return payload


class SynchronizationTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(prefix='sync-c-', dir='/tmp')
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.path = private_file(self.root / 'calendar.json', json.dumps(calendar()) + '\n')
        self.term = SyncTerminal(self.root, self.root / 'peer.sock', seed_db=False)

    def put(self, day, key=BASE, values=EXPECTED):
        with writable(self.term.db) as db:
            add(db, key, day + 'T05:00:00Z', *values)

    def test_offline_ten_year_full_identity_leap_day_and_sparse_partition(self):
        self.path.write_text(json.dumps(calendar(DAYS + ['2399-01-01'])))
        self.put('2020-02-29')
        for key in ({'provider': 'synthetic', 'feed': 'synthetic'}, {'feed': 'iex'}, {'adjustment': 'split'},
                    {'timeframe': '1Min'}, {'currency': 'CAD'}, {'asof': '2024-01-01'}):
            self.put('2020-02-28', BASE | key)
        before = self.term.db.read_bytes()
        with mock_peer(self.term.sock, lambda _: None) as calls, self.term.running() as t:
            meta = t.sync()['calendar']
            self.assertEqual((meta['id'], meta['sha256']), ('invented/1', digest(self.path.read_bytes())))
            self.path.write_text('{}')  # read only at startup
            t.sync(token=HISTORY, status=401)
            t.sync('plan', SCOPE | {'start': '2014-12-31'}, 400)
            t.sync('plan', SCOPE, 400, headers={'Origin': 'http://localhost:1'})
            p = t.plan(SCOPE | {'symbols': ['SYNTHB', 'SYNTHA']})
            self.assertEqual(p['state'], 'review')
            self.assertEqual(p['totals'], dict(expected=8, existing=1, missing=7, deferred=0, windows=5, coverage_percent=12))
            self.assertEqual([(s['symbol'], s['existing'], s['windows']) for s in p['by_symbol']],
                             [('SYNTHA', 1, 3), ('SYNTHB', 0, 2)])
            w = t.sync('windows?id=invented-1&offset=0')['windows']
            self.assertEqual([v['symbol'] for v in w], sorted(v['symbol'] for v in w))
            self.assertTrue(all((date.fromisoformat(v['end']) - date.fromisoformat(v['start'])).days < 366 for v in w))
            self.assertTrue(any((date.fromisoformat(v['end']) - date.fromisoformat(v['start'])).days == 365 for v in w))
            self.assertEqual(t.http(availability(), token=HISTORY)[0], 200)
            t.op('jobs', SUBMISSION, status=409)
            t.action('execute', p, 409, batch_last=p['batch_last']-1)
            t.sync('plan', SCOPE | {'end': '2399-12-31'}, 409)
            t.action('acknowledge', p, 200)
            deferred = t.plan(SCOPE | {'submission_id': 'future', 'start': '2399-01-01', 'end': '2399-12-31'})
            self.assertEqual((deferred['state'], deferred['totals']['deferred']), ('completed', 2))
            self.assertEqual(t.db.read_bytes(), before)
            self.assertEqual(calls, [])

    def test_partial_commits_short_response_skips_and_exact_scope(self):
        peer = Peer()
        with mock_peer(self.term.sock, peer) as calls, self.term.running() as t:
            p = t.plan()
            self.put('2022-03-02', BASE | {'symbol': 'SYNTHB'})  # skip last approved window
            t.action('execute', p)
            t.action('execute', p, 200)
            end = t.settled()
            self.assertEqual(end['state'], 'unresolved_gaps')
            self.assertEqual((end['completed'], end['skipped'], end['attempts'], end['new_bars'], end['remaining_gaps']), (3, 1, 3, 3, 4))
            collects = [c for c in calls if c['op'] == 'collect']
            self.assertEqual([(c['symbols'], c['start'], c['end'], c['asof']) for c in collects],
                             [(['SYNTHA'], DAYS[0], DAYS[2], SCOPE['asof']), (['SYNTHA'], DAYS[3], DAYS[3], SCOPE['asof']),
                              (['SYNTHB'], DAYS[0], DAYS[2], SCOPE['asof'])])
            with closing(sqlite3.connect(t.db)) as db:
                self.assertEqual(db.execute('SELECT open,high,low,close,volume FROM bars ORDER BY id').fetchall(), [EXPECTED]*4)
                self.assertEqual(db.execute('SELECT count(*) FROM dataset_bars').fetchone(), (3,))
                self.assertEqual(db.execute('SELECT DISTINCT retrieved_at FROM datasets').fetchall(), [('2025-01-01T01:00:00Z',)])
            t.action('acknowledge', end, 200)
            p2 = t.plan(SCOPE | {'submission_id': 'replan'})
            self.assertEqual(p2['totals']['missing'], 4)
            t.action('acknowledge', p2, 200)
            for name in SCOPE['symbols']:
                for day in DAYS[1:3]: self.put(day, BASE | {'symbol': name})
            complete = t.plan(SCOPE | {'submission_id': 'complete'})
            self.assertEqual((complete['state'], complete['totals']['missing'], len(calls)), ('completed', 0, 6))

    def test_stop_during_collection_and_export_then_import_only(self):
        for phase in ('collection', 'export'):
            with self.subTest(phase=phase):
                peer = Peer()
                gate = threading.Event()
                setattr(peer, phase + '_gate', gate)
                with mock_peer(self.term.sock, peer) as calls, self.term.running() as t:
                    p = t.plan(SCOPE | {'asof': '2024-12-30' if phase == 'export' else SCOPE['asof']})
                    t.action('execute', p)
                    try:
                        wait_for(lambda: len(calls) == (1 if phase == 'collection' else 2))
                        t.action('stop', t.sync()['plan'])
                    finally:
                        gate.set()
                    stopped = t.settled()
                    self.assertEqual((stopped['state'], stopped['can_import'], stopped['new_bars']), ('operator_stopped', True, 0))
                    t.action('retry-import', stopped)
                    retried = t.settled()
                    self.assertEqual((retried['state'], retried['completed'], retried['new_bars']), ('more_batches', 1, 1))
                    self.assertEqual([c['op'] for c in calls].count('collect'), 1)

    def test_export_denial_followed_by_explicit_retry_only(self):
        peer = Peer()
        peer.export = False
        with mock_peer(self.term.sock, peer) as calls, self.term.running() as t:
            p = t.plan()
            t.action('execute', p)
            denied = t.settled()
            self.assertEqual((denied['state'], denied['can_import']), ('export_required', True))
            peer.export = True
            t.action('retry-import', denied)
            self.assertEqual(t.settled()['state'], 'more_batches')
            self.assertEqual([c['op'] for c in calls], ['collect', 'export_dataset', 'export_dataset'])

    def test_tighter_attempt_budget_and_deadline(self):
        for setting in ('attempts', 'seconds'):
            peer = Peer()
            peer.collection_gate = threading.Event() if setting == 'seconds' else None
            self.term.extra = ('--batch-attempts', '10') if setting == 'attempts' else ('--batch-seconds', '1')
            with mock_peer(self.term.sock, peer) as calls, self.term.running() as t:
                p = t.plan(SCOPE | {'asof': '2024-12-30' if setting == 'seconds' else SCOPE['asof']})
                self.assertEqual(p['batch_attempt_limit'], 10 if setting == 'attempts' else 40)
                t.action('execute', p)
                if peer.collection_gate:
                    try:
                        wait_for(lambda: len(calls) == 1)
                        time.sleep(1.05)
                    finally:
                        peer.collection_gate.set()
                end = t.settled()
                self.assertEqual((end['state'], end['completed'], end['attempts'], end['can_import']),
                                 ('budget_exhausted', 1, 1, False) if setting == 'attempts' else
                                 ('budget_exhausted', 0, 1, True))
                self.assertEqual([c['op'] for c in calls],
                                 ['collect', 'export_dataset'] if setting == 'attempts' else ['collect'])

    def test_real_isolated_service_preserves_rate_ledger_and_prior_commit(self):
        certificates(self.root)
        service_dir = self.root / 'isolated'
        service_dir.mkdir(mode=0o700)
        with server(self.root) as tls:
            tls.certificate_dir = self.root
            fx = Fixture(service_dir, tls, export=True, attempts_per_minute=1)
            self.term.sock = fx.socket
            target = (b'/v2/stocks/bars?symbols=SYNTHA&timeframe=1Day&start=2020-02-28T00%3A00%3A00Z'
                      b'&end=2021-02-27T23%3A59%3A59Z&feed=sip&adjustment=raw&asof=2024-12-31'
                      b'&currency=USD&sort=asc&limit=3000')
            tls.routes[target] = response(PAGE.replace(b'2024-01-02', DAYS[0].encode()))
            with fx.running(), self.term.running() as t:
                p = t.plan()
                self.assertEqual(tls.requests, [])
                t.action('execute', p)
                end = t.settled()
                self.assertEqual((end['state'], end['category'], end['completed'], end['new_bars']),
                                 ('service_rejected', 'rate_limited', 1, 1))
                self.assertEqual(len(tls.requests), 1)
                with closing(sqlite3.connect(t.db)) as db:
                    self.assertEqual(db.execute('SELECT open,high,low,close,volume FROM bars').fetchall(), [EXPECTED])
                    self.assertEqual(db.execute('SELECT count(*) FROM dataset_bars').fetchone(), (1,))

    def test_64_window_batch_continuation_and_bounded_pages(self):
        first = date(2015, 1, 1)
        days = [(first + timedelta(days=i*180)).isoformat() for i in range(21)]
        self.path.write_text(json.dumps(calendar(days)))
        symbols = [f'INVENTED{i}' for i in range(10)]
        # Four windows/symbol would not exceed the proposed batch. Leave every
        # other invented session covered to create 100 isolated gaps instead.
        def cover(subset):
            with writable(self.term.db) as db:
                for name in symbols:
                    for d in subset: add(db, BASE | {'symbol': name}, d+'T05:00:00Z', *EXPECTED)
        cover(days[::2])
        with mock_peer(self.term.sock, lambda _: None) as calls, self.term.running() as t:
            p = t.plan(SCOPE | {'symbols': symbols, 'end': days[-1]})
            self.assertEqual((p['totals']['windows'], p['batch_first'], p['batch_last']), (100, 1, 64))
            for n in range(0, 100, 16):
                page = t.sync(f'windows?id=invented-1&offset={n}')['windows']
                self.assertEqual([w['index'] for w in page], list(range(n+1, min(n+16, 100)+1)))
            cover(days[1::2])
            t.action('execute', p)
            next_batch = t.settled()
            self.assertEqual((next_batch['state'], next_batch['skipped'], next_batch['batch_first'], next_batch['batch_last']),
                             ('more_batches', 64, 65, 100))
            t.action('execute', p, 200)  # retained duplicate cannot execute the next batch
            t.action('execute', next_batch, 409, batch_first=1, batch_last=64)
            t.action('execute', next_batch)
            self.assertEqual((t.settled()['skipped'], t.settled()['state'], calls), (100, 'completed', []))

    def test_independent_reader_during_planning_and_stop_during_commit(self):
        self.put(DAYS[1])
        events, notify = os.pipe()
        hold, release = os.pipe()
        for fd in (events, notify, hold, release): self.addCleanup(os.close, fd)
        env = {'LD_PRELOAD': str(ROOT / 'build/obj/market_collection_terminal/collection_audit.so'),
               'COLLECTION_AUDIT_EVENTS': str(notify), 'SYNC_AUDIT_PLAN': str(hold),
               'SYNC_AUDIT_COMMIT': str(hold), 'SYNC_AUDIT_NO_READER_HOLD': '1'}
        def event(expected):
            self.assertEqual(select.select([events], [], [], 5)[0], [events])
            self.assertEqual(os.read(events, 1), expected)
        with mock_peer(self.term.sock, Peer()) as calls, self.term.running(env, (notify, hold)) as t:
            before = t.db.read_bytes()
            t.sync('plan', SCOPE, 202)
            try:
                event(b'P')
                self.assertEqual(t.sync()['plan']['state'], 'building')
                self.assertEqual(t.http(availability(), token=HISTORY)[0], 200)
                self.assertEqual((calls, t.db.read_bytes()), ([], before))
            finally:
                os.write(release, b'G')
            t.action('execute', t.settled())
            try:
                event(b'W')
                event(b'M')
                self.assertEqual(t.sync()['plan']['state'], 'writing')
                t.action('stop', t.sync()['plan'])
            finally:
                os.write(release, b'G')
            event(b'C')
            end = t.settled()
            self.assertEqual((end['state'], end['completed'], end['new_bars'], end['remaining_gaps']),
                             ('operator_stopped', 1, 1, None))
            self.assertEqual(len(calls), 2)
            self.assertEqual(json.loads(t.http(availability(), token=HISTORY)[2])['observation_count'], '2')

    def test_busy_rate_limit_and_uncertain_reply_never_retry(self):
        for n, category in enumerate(('busy', 'rate_limited', 'lost')):
            peer = Peer()
            peer.reject_on, peer.reject = 2, category
            scope = SCOPE | {'asof': f'2024-12-{20+n}'}
            with self.subTest(category=category), mock_peer(self.term.sock, peer) as calls:
                with self.term.running() as t:
                    p = t.plan(scope)
                    t.action('execute', p)
                    end = t.settled()
                    self.assertEqual(end['state'], 'outcome_unknown' if category == 'lost' else 'service_rejected')
                    self.assertEqual(end['completed'], 1)
                    t.action('retry-import', end, 409)
                    t.action('execute', end, 409)
                with self.term.running() as t:
                    self.assertIsNone(t.sync()['plan'])
                    t.action('execute', p, 409)
                self.assertEqual([c['op'] for c in calls], ['collect', 'export_dataset', 'collect'])

    def test_inadmissible_exports_write_nothing(self):
        before = self.term.db.read_bytes()
        peer = Peer()
        with mock_peer(self.term.sock, peer), self.term.running() as t:
            for mode in ('off_calendar', 'wrong_symbol', 'wrong_mapping', 'wrong_feed', 'out_of_range', 'corrupt'):
                with self.subTest(mode=mode):
                    peer.export_mode = mode
                    p = t.plan(SCOPE | {'submission_id': mode})
                    t.action('execute', p)
                    end = t.settled()
                    self.assertEqual((end['state'], end['category']), ('import_error', 'invalid_export'))
                    t.action('acknowledge', end, 200)
                    self.assertEqual(self.term.db.read_bytes(), before)

    def test_overlap_and_conflict_rollback(self):
        for mode, values in [('conflict', (1, 1, 1, 1, 1)), ('two_rows', EXPECTED)]:
            mapping = '2024-12-29' if mode == 'conflict' else SCOPE['asof']
            peer = Peer()
            peer.export_mode = mode
            peer.reject_on = 2
            with mock_peer(self.term.sock, peer), self.term.running() as t:
                p = t.plan(SCOPE | {'asof': mapping})
                self.put(DAYS[1], BASE | {'asof': mapping}, values)
                before = self.term.db.read_bytes()
                t.action('execute', p)
                end = t.settled()
                if mode == 'conflict':
                    self.assertEqual(end['category'], 'observation_conflict')
                    self.assertEqual(self.term.db.read_bytes(), before)
                else:
                    self.assertEqual((end['completed'], end['new_bars']), (1, 1))

    def test_stop_on_shutdown_and_no_new_window(self):
        peer = Peer()
        peer.collection_gate = threading.Event()
        with mock_peer(self.term.sock, peer) as calls, self.term.running() as t:
            t.action('execute', t.plan())
            try:
                wait_for(lambda: len(calls) == 1)
                t.process.terminate()
                wait_for(lambda: t.process.poll() is None and _closed(t))
            finally:
                peer.collection_gate.set()
            self.assertEqual(t.process.wait(timeout=4), 0)
            self.assertEqual(len(calls), 1)

    def test_calendar_admission_and_window_limit(self):
        days = [(date(2015, 1, 1) + timedelta(days=i)).isoformat() for i in range(4097)]
        invalid = [json.dumps(calendar(days)), ' ' * (512 * 1024 + 1),
                   json.dumps(calendar(DAYS[::-1])), json.dumps(calendar()).replace('"date":', '"label_utc":', 1)]
        for text in invalid:
            self.path.write_text(text)
            with self.term.running() as t:
                self.assertTrue(t.sync()['calendar_error'])
                t.sync('plan', SCOPE, 503)
                self.assertIsNone(t.op()['job'])
        self.path.write_text(json.dumps(calendar(days[:4096])))
        self.path.chmod(0o644)
        with self.term.running() as t:
            self.assertTrue(t.sync()['calendar_error'])
        self.path.chmod(0o600)
        with writable(self.term.db) as db:
            for d in days[:2200:2]: add(db, BASE, d+'T05:00:00Z', *EXPECTED)
        with self.term.running() as t:
            p = t.plan(SCOPE | {'symbols': ['SYNTHA']})
            self.assertEqual((p['state'], p['category']), ('planning_failed', 'planning_limit'))


def _closed(t):
    try:
        t.http('/api/v1/health', token=None)
        return False
    except (ConnectionError, TimeoutError):
        return True


if __name__ == '__main__':
    unittest.main()