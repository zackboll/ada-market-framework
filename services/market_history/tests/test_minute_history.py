# SPDX-License-Identifier: Apache-2.0
"""WEB-007: the opt-in one-minute routes on the real Ada server, invented data only."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
import sqlite3
import subprocess
import unittest

import test_history as h

MINUTE_BARS, MINUTE_AVAILABILITY = ('/api/v1/history/minute-' + name for name in ('bars', 'availability'))
CAPABILITY = 'Market-History-Capabilities'
MINUTE = h.BASE | {'timeframe': '1Min'}
SHARED = '2024-01-02T05:00:00Z'


def stamps(first, count, step=1):
    start = datetime.fromisoformat(first)
    return [(start + timedelta(minutes=i * step)).strftime('%Y-%m-%dT%H:%M:%SZ') for i in range(count)]


def named(symbol, **changes):
    return MINUTE | {'symbol': symbol} | changes


SESSION_LABELS = stamps('2024-01-03T14:30:00Z', 390)
OMITTED = (100, 250)
SESSION = [label for i, label in enumerate(SESSION_LABELS) if i not in OMITTED]
MIDNIGHT = stamps('2024-02-28T23:58:00Z', 4)
EXTENDED = ['2024-01-04T09:00:00Z', '2024-01-04T09:01:00Z', '2024-01-04T14:30:00Z', '2024-01-05T00:59:00Z']
SPARSE = ['2021-03-01T15:00:00Z', '2022-07-05T13:31:00Z', '2024-12-30T20:59:00Z']
THOUSAND = stamps('2024-03-04T04:00:00Z', 1000)
CROWDED = stamps('2024-03-05T00:00:00Z', 1001)
PAGED = stamps('2024-03-11T00:00:00Z', 2001)
QUANTUM = stamps('2024-04-01T14:30:00Z', 2)
SERIES = {'SESSION': SESSION, 'MIDNIGHT': MIDNIGHT, 'EXTENDED': EXTENDED, 'SPARSE': SPARSE,
          'THOUSAND': THOUSAND, 'CROWDED': CROWDED, 'PAGED': PAGED}
# Defective series whose first and last labels are whole minutes. The first has
# more rows than minutes; the second does not, so counting cannot expose it. The
# third has a label of the right shape, on a whole minute, that is no time at all.
INTERIOR = {'INTERIORA': ['2024-01-02T00:00:00Z', '2024-01-02T00:00:01Z', '2024-01-02T00:01:00Z'],
            'INTERIORB': ['2024-01-02T00:00:00Z', '2024-01-02T00:00:01Z', '2024-01-02T00:02:00Z'],
            'INTERIORC': ['2024-01-02T00:00:00Z', '2024-01-02T25:00:00Z', '2024-01-03T00:00:00Z']}


def populate(path):
    """Shared with the browser fixture. Values are integers of 10^-8."""
    with h.writable(path) as db:
        db.execute('BEGIN IMMEDIATE')
        h.add(db, h.BASE, SHARED, 10_000_000_001, 12_000_000_000, 9_000_000_000, 11_000_000_003, 700_000_000)
        h.add(db, MINUTE, SHARED, 4_000_000_005, 4_200_000_000, 3_900_000_000, 4_100_000_007, 300_000_000)
        for symbol, labels in SERIES.items():
            for i, label in reversed(list(enumerate(labels))):  # Insertion order must not matter.
                price = 10_000_000_000 + 7_000_000 * i + 30_000_000 * (i % 7) + i
                move = 40_000_000 if i % 2 else -40_000_000
                h.add(db, named(symbol), label, price, price + 60_000_000, price - 60_000_000, price + move,
                      (1_000 + i) * 100_000_000 + i)
        for i, label in enumerate(QUANTUM):
            h.add(db, named('QUANTUM'), label, 100, 200, 50, 100 + i, h.MAX - i)
        for symbol, labels in {'BADSECOND': ['2024-01-02T14:30:01Z'], **INTERIOR}.items():
            for label in labels:
                h.add(db, named(symbol), label, 2, 4, 1, 3, 0)
        db.execute('COMMIT')


def minute_bars(key, start, end, **extra):
    return h.uri(MINUTE_BARS, **key, start=start, end=end, **extra)


def minute_availability(key, **extra):
    return h.uri(MINUTE_AVAILABILITY, **key, **extra)


def expected_window(key, labels, selected):
    return dict(schema_version=1, series=key, observation_count=str(len(labels)),
                first_timestamp=labels[0] if labels else None, last_timestamp=labels[-1] if labels else None,
                window=dict(start=selected[0], end=selected[-1], observation_count=len(selected)) if selected else None)


class MinuteTests(unittest.TestCase):
    setUp = h.HistoricalTests.setUp
    private = h.HistoricalTests.private
    server = h.HistoricalTests.server
    audit = h.HistoricalTests.audit
    app = h.HistoricalTests.app
    error = h.HistoricalTests.error
    get = h.HistoricalTests.get
    ok = h.HistoricalTests.ok
    enabled = True

    def command(self, port, db=None, token=None):
        return h.HistoricalTests.command(self, port, db, token) + (['--minute-history'] if self.enabled else [])

    def rows(self, port, key, start, end):
        reply = self.ok(port, minute_bars(key, start, end))
        rows = reply.pop('bars')
        self.assertEqual(reply, dict(schema_version=1, series=key, interval_seconds=60))
        self.assertEqual(rows, h.oracle(self.db, key, start, end))
        return rows

    def test_disabled_by_default(self):
        self.enabled = False
        populate(self.db)
        with self.server() as port:
            reply = self.get(port, h.SYMBOLS)
            self.app(reply, 200)
            self.assertIsNone(reply[1].get(CAPABILITY))
            for target in (minute_availability(MINUTE), minute_bars(MINUTE, SHARED, SHARED), MINUTE_BARS,
                           MINUTE_AVAILABILITY + '?nonsense=1'):
                self.error(self.get(port, target), 403, 'minute_history_disabled')
                self.error(self.get(port, target, {}), 401, 'unauthorized')
            self.error(self.get(port, h.bars(MINUTE)), 422, 'unsupported_series')

    def test_capability_and_daily_contract(self):
        populate(self.db)
        before = self.db.read_bytes()
        with self.server() as port:
            reply = self.get(port, h.SYMBOLS)
            body = self.app(reply, 200)
            self.assertEqual(reply[1].get_all(CAPABILITY), ['minute-bars-v1'])
            self.assertEqual(set(body), {'schema_version', 'symbols', 'next_after'})
            for target, headers in ((h.SYMBOLS, {}), (h.HEALTH, {}), (h.availability(), h.AUTH), (h.SYMBOLS + '?', h.AUTH)):
                self.assertIsNone(self.get(port, target, headers)[1].get(CAPABILITY))
            # The v1 daily routes still refuse minute series.
            for target in (h.bars(MINUTE), h.availability(MINUTE), h.bars(MINUTE).replace(h.BARS, '/api/v1/history/analysis')
                           + '&indicators=s2'):
                self.error(self.get(port, target), 422, 'unsupported_series')
            for key in (h.BASE, MINUTE | {'timeframe': '1min'}, MINUTE | {'timeframe': '5Min'}):
                self.error(self.get(port, minute_availability(key)), 422, 'unsupported_series')
                self.error(self.get(port, minute_bars(key, SHARED, SHARED)), 422, 'unsupported_series')
            # Same symbol and label, distinct series and values.
            daily = self.ok(port, h.bars(start=SHARED, end=SHARED))
            minute = self.rows(port, MINUTE, SHARED, SHARED)
            self.assertEqual((daily['series'], daily['bars'][0]['close']), (h.BASE, '110.00000003'))
            self.assertEqual(minute[0]['close'], '41.00000007')
            self.assertEqual(self.ok(port, minute_availability(MINUTE)), expected_window(MINUTE, [SHARED], [SHARED]))
            # Every identity field selects.
            for change in ({'provider': 'synthetic', 'feed': 'synthetic'}, {'symbol': 'OTHER'}, {'feed': 'iex'},
                           {'adjustment': 'split'}, {'currency': 'CAD'}, {'asof': '2024-12-30'}):
                other = MINUTE | change
                self.assertEqual(self.rows(port, other, SHARED, SHARED), [])
                self.assertEqual(self.ok(port, minute_availability(other)), expected_window(other, [], []))
                self.assertEqual(self.ok(port, minute_availability(other, before=SHARED)), expected_window(other, [], []))
        self.assertEqual(self.db.read_bytes(), before)
        self.assertEqual(set(self.directory.iterdir()), {self.db, self.token})

    def test_exact_rows_gaps_and_boundaries(self):
        populate(self.db)
        with self.server() as port:
            key = named('SESSION')
            self.assertEqual(self.ok(port, minute_availability(key)), expected_window(key, SESSION, SESSION))
            rows = self.rows(port, key, SESSION_LABELS[0], SESSION_LABELS[-1])
            self.assertEqual([row['timestamp'] for row in rows], SESSION)
            self.assertEqual(len(rows), 388)
            for gap in OMITTED:
                self.assertEqual(self.rows(port, key, SESSION_LABELS[gap], SESSION_LABELS[gap]), [])
                around = self.rows(port, key, SESSION_LABELS[gap - 1], SESSION_LABELS[gap + 1])
                self.assertEqual([row['timestamp'] for row in around], [SESSION_LABELS[gap - 1], SESSION_LABELS[gap + 1]])
            for symbol in ('MIDNIGHT', 'EXTENDED', 'SPARSE'):
                labels = SERIES[symbol]
                key = named(symbol)
                self.assertEqual(self.ok(port, minute_availability(key)), expected_window(key, labels, labels))
                self.assertEqual([row['timestamp'] for row in self.rows(port, key, labels[0], labels[-1])], labels)
            first, second = self.rows(port, named('QUANTUM'), *QUANTUM)
            self.assertEqual((first['close'], second['close']), ('0.00000100', '0.00000101'))
            self.assertEqual((first['volume'], second['volume']), ('9999999999.99999999', '9999999999.99999998'))

    def test_limits_and_windows(self):
        populate(self.db)
        with self.server() as port:
            self.assertEqual(len(self.rows(port, named('THOUSAND'), THOUSAND[0], THOUSAND[-1])), 1000)
            key = named('CROWDED')
            self.error(self.get(port, minute_bars(key, CROWDED[0], CROWDED[-1])), 400, 'result_limit')
            # One UTC date with 1,001 rows still has a usable recent window.
            latest = self.ok(port, minute_availability(key))
            self.assertEqual(latest, expected_window(key, CROWDED, CROWDED[1:]))
            self.assertEqual(len(self.rows(port, key, latest['window']['start'], latest['window']['end'])), 1000)
            for extra, selected in (({'before': CROWDED[1]}, CROWDED[:1]), ({'before': CROWDED[0]}, []),
                                    ({'before': '2024-03-06T00:00:00Z'}, CROWDED[1:]), ({'after': CROWDED[0]}, CROWDED[1:]),
                                    ({'after': '2024-03-04T00:00:00Z'}, CROWDED[:1000]), ({'after': CROWDED[-1]}, []),
                                    ({'after': CROWDED[-3]}, CROWDED[-2:])):
                with self.subTest(extra=extra):
                    self.assertEqual(self.ok(port, minute_availability(key, **extra)), expected_window(key, CROWDED, selected))

    def test_interior_labels(self):
        populate(self.db)
        # 1,500 rows with one defect at index 200, beyond the latest window.
        deep = stamps('2024-05-01T00:00:00Z', 1500)
        deep[200] = deep[200].replace(':00Z', ':30Z')
        # The defect is the excess row of a range over the limit.
        excess = stamps('2024-05-01T00:00:00Z', 1001)
        excess[-1] = excess[-1].replace(':00Z', ':30Z')
        with h.writable(self.db) as db:
            db.execute('BEGIN IMMEDIATE')
            for symbol, labels in (('DEEP', deep), ('EXCESS', excess)):
                for label in labels:
                    h.add(db, named(symbol), label, 2, 4, 1, 3, 0)
            db.execute('COMMIT')
        with self.server() as port:
            for symbol, labels in INTERIOR.items():
                for extra in ({}, {'before': '2024-01-04T00:00:00Z'}, {'after': '2024-01-01T00:00:00Z'}):
                    with self.subTest(symbol=symbol, extra=extra):
                        self.error(self.get(port, minute_availability(named(symbol), **extra)), 500, 'database_failure')
                self.error(self.get(port, minute_bars(named(symbol), labels[0], labels[-1])), 500, 'database_failure')
            key = named('DEEP')
            for extra in ({'before': deep[500]}, {'after': deep[100]}):
                with self.subTest(deep=extra):
                    self.error(self.get(port, minute_availability(key, **extra)), 500, 'database_failure')
            # Only the offered rows are checked: windows without the defect stay usable.
            for extra, selected in (({}, deep[500:]), ({'before': deep[150]}, deep[:150]), ({'after': deep[300]}, deep[301:1301])):
                with self.subTest(deep=extra):
                    self.assertEqual(self.ok(port, minute_availability(key, **extra)), expected_window(key, deep, selected))
            self.error(self.get(port, minute_bars(named('EXCESS'), excess[0], '2024-05-01T16:41:00Z')), 500, 'database_failure')

    def test_response_and_target_bounds(self):
        wide = h.WIDE_KEY | {'timeframe': '1Min'}
        with h.writable(self.db) as db:
            db.execute('BEGIN IMMEDIATE')
            for label in THOUSAND:
                h.add(db, wide, label, *[h.MAX] * 5)
            db.execute('COMMIT')
        with self.server() as port:
            target = h.escaped_uri(MINUTE_BARS, **wide, start=THOUSAND[0], end=THOUSAND[-1])
            self.assertEqual(len(target), 447)
            reply = self.get(port, target)
            self.assertEqual(len(self.app(reply, 200)['bars']), 1000)
            self.assertLess(len(reply[2]), 185_000)
            print(f'\nmaximum minute response: {len(reply[2])} bytes', flush=True)
            target = h.escaped_uri(MINUTE_AVAILABILITY, **wide, before=THOUSAND[-1])
            self.assertEqual(len(target), 391)
            reply = self.get(port, target)
            self.assertEqual(self.app(reply, 200), expected_window(wide, THOUSAND, THOUSAND[:-1]))
            self.assertLess(len(reply[2]), 512)
            # The widest window. Only the total can grow, up to the 19 digits
            # that docs/historical-api.md budgets for: 416 bytes.
            reply = self.get(port, minute_availability(wide))
            self.assertEqual(self.app(reply, 200), expected_window(wide, THOUSAND, THOUSAND))
            self.assertEqual(len(reply[2]), 401)
            self.assertEqual(len(reply[2]) - len('1000') + len(str(2 ** 63 - 1)), 416)

    def test_grammar_and_authorization(self):
        populate(self.db)
        good_bars, good_availability = minute_bars(MINUTE, SHARED, SHARED), minute_availability(MINUTE)
        with self.server() as port:
            for target in (good_bars, good_availability):
                for headers in ({}, {'Authorization': 'Bearer ' + h.TOKEN.lower()}, {'Authorization': 'Bearer ' + 'f' * 64}):
                    self.error(self.get(port, target, headers), 401, 'unauthorized')
                for headers in ({'Host': 'localhost'}, {'Origin': 'https://wrong.invalid'}):
                    self.error(self.get(port, target, h.AUTH | headers), 400, 'invalid_authority')
                self.error(h.request(port, target, method='POST', headers=h.AUTH), 405, 'method_not_allowed')
                for suffix in ('&', '&symbol=SYNTHA', '&limit=1000', '&db=%2Ftmp%2Fx', '&path=x', '&from=2024-01-01',
                               '&indicators=s2', '&unknown=1'):
                    self.error(self.get(port, target + suffix), 400, 'invalid_query')
                self.error(self.get(port, target.split('?')[0]), 400, 'invalid_query')
            for field in MINUTE:
                partial = {k: v for k, v in MINUTE.items() if k != field}
                self.error(self.get(port, minute_availability(partial)), 400, 'invalid_query')
                self.error(self.get(port, minute_bars(partial, SHARED, SHARED)), 400, 'invalid_query')
            for bad in ('2024-01-02T05:00:01Z', '2024-01-02T05:00:60Z', '2024-01-02T05:00Z', '2024-01-02T05:00:00+00:00',
                        '2024-01-02T05:00:00.000Z', '2024-02-30T05:00:00Z', '2024-01-02T24:00:00Z', '2024-01-02 05:00:00Z',
                        '9999-12-31T23:59:00Z', '2024-01-02'):
                with self.subTest(label=bad):
                    for target in (minute_bars(MINUTE, bad, '9999-12-31T23:58:00Z'),
                                   minute_bars(MINUTE, '0001-01-01T00:00:00Z', bad),
                                   minute_availability(MINUTE, before=bad), minute_availability(MINUTE, after=bad)):
                        self.error(self.get(port, target), 400, 'invalid_query')
            self.error(self.get(port, minute_bars(MINUTE, '2024-01-02T05:01:00Z', SHARED)), 400, 'invalid_query')
            self.error(self.get(port, minute_availability(MINUTE, before=SHARED, after=SHARED)), 400, 'invalid_query')
            self.rows(port, MINUTE, '0001-01-01T00:00:00Z', '9999-12-31T23:58:00Z')
            # A stored row off the minute grid is a database defect, not rounded or hidden.
            key = named('BADSECOND')
            self.error(self.get(port, minute_availability(key)), 500, 'database_failure')
            self.error(self.get(port, minute_bars(key, '2024-01-02T14:30:00Z', '2024-01-02T14:31:00Z')), 500, 'database_failure')
            with h.writable(self.db) as db:
                db.execute('BEGIN EXCLUSIVE')
                self.error(self.get(port, good_bars), 503, 'database_busy')
                db.execute('ROLLBACK')

    def test_command_line(self):
        base = ['--db', str(self.db), '--token-file', str(self.token)]
        for args in (base + ['--minute-history'] * 2, base + ['--minute-history', 'true'], ['--minute-history'],
                     base[:2] + ['--minute-history'], base[:3] + ['--minute-history']):
            result = subprocess.run([h.SERVER, *args], cwd=self.directory, env=self.env, capture_output=True, timeout=h.TIMEOUT)
            self.assertEqual((result.returncode, result.stdout, result.stderr),
                             (2, b'', b'market-history-server: invalid arguments (see --help)\n'))
        shown = subprocess.run([h.SERVER, '--help'], capture_output=True, timeout=h.TIMEOUT)
        self.assertIn(b'[--minute-history]', shown.stdout)

    def test_window_snapshot(self):
        populate(self.db)
        key, later = named('MIDNIGHT'), '2024-02-29T00:05:00Z'
        with self.audit(HISTORY_AUDIT_SNAPSHOT='1', HISTORY_AUDIT_WINDOW='1') as (port, event, release, _), \
                h.writable(self.db) as db, ThreadPoolExecutor(1) as pool:
            db.execute('BEGIN IMMEDIATE')
            h.add(db, key, later, 1, 1, 1, 1, 0)
            pending = pool.submit(self.ok, port, minute_availability(key))
            try:
                event(b'H')
                db.execute('PRAGMA busy_timeout=0')
                with self.assertRaisesRegex(sqlite3.OperationalError, 'locked'):
                    db.execute('COMMIT')
            finally:
                release()
            self.assertEqual(pending.result(timeout=h.TIMEOUT), expected_window(key, MIDNIGHT, MIDNIGHT))
            db.execute('COMMIT')
            labels = MIDNIGHT + [later]
            self.assertEqual(self.ok(port, minute_availability(key)), expected_window(key, labels, labels))

    def test_window_query_plan(self):
        populate(self.db)
        log = self.directory / 'statements'
        with self.audit(HISTORY_AUDIT_SQL=str(log)) as (port, *_):
            for extra in ({}, {'before': SHARED}, {'after': SHARED}):
                self.ok(port, minute_availability(MINUTE, **extra))
        # The plans below are those of the statements the server really prepared.
        statements = [line for line in log.read_text().splitlines() if line.startswith('SELECT whole.')]
        self.assertEqual(len(statements), 3)
        self.assertFalse(any(column in sql for sql in statements for column in ('open', 'high', 'low', 'close', 'volume')))
        where = 'bars WHERE ' + ' AND '.join(f'{key}=?{i}' for i, key in enumerate(h.KEYS, 1))
        for tail, args in ((' ORDER BY timestamp DESC', ()), (' AND timestamp<?9 ORDER BY timestamp DESC', (SHARED,)),
                           (' AND timestamp>?9 ORDER BY timestamp', (SHARED,))):
            sql = ('SELECT whole.n,whole.lo,whole.hi,part.timestamp FROM '
                   f'(SELECT count(*) AS n,min(timestamp) AS lo,max(timestamp) AS hi FROM {where}) AS whole '
                   f'LEFT JOIN (SELECT timestamp FROM {where}{tail} LIMIT ?8) AS part ON 1')
            self.assertIn(sql, statements)
            with h.writable(self.db) as db:
                plan = [row[3] for row in db.execute('EXPLAIN QUERY PLAN ' + sql, (*h.keys(MINUTE), 1000, *args))]
            print('\nSQLite minute window plan: ' + ' / '.join(plan), flush=True)
            searches = [line for line in plan if 'bars' in line]
            self.assertEqual(len(searches), 2)
            self.assertTrue(all('SEARCH bars USING COVERING INDEX sqlite_autoindex_bars_1' in line for line in searches))
            self.assertNotIn('TEMP B-TREE', ' '.join(plan))


if __name__ == '__main__':
    unittest.main(verbosity=2)
