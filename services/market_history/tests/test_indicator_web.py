# SPDX-License-Identifier: Apache-2.0
"""WEB-006: real, unoptimized worker and transport, invented data only."""
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta
from decimal import Decimal
import json
import sqlite3
from time import perf_counter
import unittest

import test_history as h

PATH = '/api/v1/history/analysis'
MAX_CONFIG = 's4096-s4095-e4096-e4095-b4096_99.999-r4096-m4095_4096_4096-a4096'


def target(config='s2', key=h.BASE, start=h.T1, end=h.T3, **extra):
    return h.uri(PATH, **key, start=start, end=end, indicators=config, **extra)


class AnalysisTests(unittest.TestCase):
    setUp = h.HistoricalTests.setUp
    command = h.HistoricalTests.command
    private = h.HistoricalTests.private
    server = h.HistoricalTests.server
    audit = h.HistoricalTests.audit
    app = h.HistoricalTests.app
    error = h.HistoricalTests.error
    get = h.HistoricalTests.get
    ok = h.HistoricalTests.ok

    def test_query(self):
        h.populate(self.db)
        before = self.db.read_bytes()
        with self.server() as port:
            self.error(self.get(port, target(), {}), 401, 'unauthorized')
            for bad in ({'Host': 'localhost'}, {'Origin': 'http://localhost'}):
                self.error(self.get(port, target(), h.AUTH | bad), 400, 'invalid_authority')
            for config in ('', 's', 's0', 's-1', 's01', 's4097', 'x1', 's1-', '-s1', 's1--e1', 's1-s1',
                           'r1-r2', 's1-s2-e1-e2-s3', 's1-e2-r3-m1_2_3-a1-b2_2-s3-e4-r2', 'm1_1_2',
                           'm2_1_1', 'm1_2_0', 'm1_2', 'm1_2_3_4', 'b2_0', 'b2_0.0001', 'b2_100.1',
                           'b2_1.', 'b2_2.0', 'b2_01', 'b2_nan', 'b2_1e1', 'b2_1.2.3', 'b1_', 's' * 65):
                with self.subTest(config=config):
                    self.error(self.get(port, target(config)), 400, 'invalid_query')
            for suffix in ('&indicators=s2', '&limit=1', '&after=1', '&foo=x', '&from=2024-01-03',
                           '&from=2023-02-29', '&from=2020-01-01&from=2020-01-01'):
                self.error(self.get(port, target() + suffix), 400, 'invalid_query')
            self.error(self.get(port, target().split('&indicators')[0]), 400, 'invalid_query')
            self.error(self.get(port, target(key=h.BASE | {'timeframe': '1Min'})), 422, 'unsupported_series')
            longest = target(MAX_CONFIG, h.WIDE_KEY, **{'from': '2020-01-01'})
            self.assertEqual(len(longest), 314)
            self.ok(port, longest)
            # Expand a further 99 unreserved value bytes (not names or separators).
            for value in (h.WIDE, MAX_CONFIG, 'ZZZ'):
                longest = longest.replace('=' + value, '=' + ''.join(f'%{ord(c):02X}' for c in value))
            self.assertEqual(len(longest), 512)
            self.ok(port, longest)
            self.error(self.get(port, longest + 'z'), 414, 'target_too_long')
            config = 's2-e1-b2_0.001-r1-m1_2_2-a1'
            data = self.ok(port, target(config, start=h.T3))
            self.assertEqual(data['bars'], h.oracle(self.db, h.BASE, h.T3, h.T3))
            self.assertEqual(data['calculation'], dict(first_timestamp=h.T1, preceding_observations=1,
                                                      observations_processed=2, full_stored_prefix=True))
            self.assertEqual(Decimal(data['indicators'][0]['values'][0]).quantize(Decimal('1e-9')), Decimal('1234.567891235'))
            self.assertLess(Decimal(data['indicators'][4]['line'][0]), 0)
            self.assertEqual(data['indicators'][4]['signal'], [None])
            short = self.ok(port, target(config, start=h.T3, **{'from': h.T3[:10]}))
            self.assertEqual(short['indicators'][0]['values'], [None])
            self.assertFalse(short['calculation']['full_stored_prefix'])
            empty = self.ok(port, target(key=h.BASE | {'symbol': 'NONE'}))
            self.assertIsNone(empty['calculation']['first_timestamp'])
            self.assertEqual(empty['indicators'], [{'config': 's2', 'values': []}])
            with h.writable(self.db) as db:
                db.execute('BEGIN EXCLUSIVE')
                self.error(self.get(port, target()), 503, 'database_busy')
                db.execute('ROLLBACK')
        self.assertEqual(before, self.db.read_bytes())

    def test_snapshot(self):
        h.populate(self.db)
        with self.audit(HISTORY_AUDIT_SNAPSHOT='1', HISTORY_AUDIT_ANALYSIS='1') as (port, event, release, _), \
                h.writable(self.db) as db, ThreadPoolExecutor(1) as pool:
            db.execute('BEGIN IMMEDIATE')
            h.add(db, h.BASE, h.T2, 1, 1, 1, 1, 0)
            pending = pool.submit(self.ok, port, target())
            try:
                event(b'H')
                db.execute('PRAGMA busy_timeout=0')
                with self.assertRaisesRegex(sqlite3.OperationalError, 'locked'):
                    db.execute('COMMIT')
            finally:
                release()
            db.execute('PRAGMA busy_timeout=1000')
            db.execute('COMMIT')
            old = pending.result(timeout=5)
            new = self.ok(port, target())
            for data, count in ((old, 2), (new, 3)):
                closes = [Decimal(row['close']) for row in data['bars']]
                self.assertEqual(len(closes), count)
                values = data['indicators'][0]['values']
                self.assertEqual(len(values), count)
                self.assertIsNone(values[0])
                for i in range(1, count):
                    self.assertLess(abs(Decimal(values[i]) - sum(closes[i-1:i+1])/2), Decimal('1e-15'))

    def test_capacity(self):
        stamps = [(date(1970, 1, 1) + timedelta(days=i)).isoformat() + 'T05:00:00Z' for i in range(16385)]
        with h.writable(self.db) as db:
            db.execute('BEGIN IMMEDIATE')
            for i, stamp in enumerate(stamps):
                price = h.MAX if i % 2 else h.MAX // 4
                h.add(db, h.WIDE_KEY, stamp, price, price, price, price, h.MAX)
            db.execute('COMMIT')
        before = self.db.read_bytes()
        with self.server() as port:
            self.error(self.get(port, target('s1', h.WIDE_KEY, stamps[0], stamps[1000])), 400, 'result_limit')
            self.error(self.get(port, target('s1', h.WIDE_KEY, stamps[-1], stamps[-1])), 400, 'history_limit')
            self.ok(port, target('s1', h.WIDE_KEY, stamps[-1], stamps[-1], **{'from': stamps[-2][:10]}))
            for config, count, shown in [('s20-e50-b20_2-r14-m12_26_9-a14', 1000, 252), (MAX_CONFIG, 16384, 1000)]:
                url = target(config, h.WIDE_KEY, stamps[count-shown], stamps[count-1])
                start = perf_counter()
                status, headers, body = h.request(port, url, headers=h.AUTH, read_limit=1048577)
                print(f'{count}/{shown}: {perf_counter()-start:.4f}s; {len(body)} bytes')
                self.assertEqual(status, 200, body[:160])
                self.assertEqual(int(headers['Content-Length']), len(body))
                data = json.loads(body)
                self.assertEqual(data['calculation']['observations_processed'], count)
                self.assertEqual(len(data['bars']), shown)
                columns = [v for item in data['indicators'] for k, v in item.items() if k != 'config']
                self.assertEqual(len(columns), 13 if shown == 1000 else 11)
                for column in columns:
                    self.assertEqual(len(column), shown)
                    self.assertTrue(all(Decimal(v).is_finite() and len(v) <= 29 for v in column))
                self.assertLess(len(body), 604096)
            self.assertLess(Decimal(data['indicators'][4]['lower'][0]), 0)
            for column in columns:
                column[:] = ['-9.' + '9'*20 + 'E-1234'] * 1000
            bound = len(json.dumps(data, separators=(',', ':')))
            self.assertLess(bound, 604096)
            self.assertLess(604096, 1048576)
            print('All 13 columns at maximum width:', bound)
        self.assertEqual(before, self.db.read_bytes())


if __name__ == '__main__':
    unittest.main()