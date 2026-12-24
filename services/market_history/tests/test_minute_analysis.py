# SPDX-License-Identifier: Apache-2.0
"""WEB-008: one-minute indicators on the real Ada server, invented data only.

Every served sample is compared with the independent Decimal reference and the
tolerances of INDICATOR-001."""
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal as D
import json
import os
from pathlib import Path
import sqlite3
import sys
from time import perf_counter
import unittest

import test_history as h
import test_minute_history as m
from test_indicator_web import MAX_CONFIG

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / 'indicators/tests'))
from test_reference import FIELDS, SCALE, SPAN_FIELDS, SPANS, observations, reference, tolerance

PATH = '/api/v1/history/minute-analysis'
CAPABILITY = 'Market-History-Analysis-Capabilities'
DEFAULTS = 's20-e50-b20_2-r14-m12_26_9-a14'
OUTPUTS = {'s': ('values',), 'e': ('values',), 'r': ('values',), 'a': ('values',),
           'm': ('line', 'signal', 'histogram'), 'b': ('middle', 'upper', 'lower', 'standard_deviation')}
# The same outputs under the names of the reference.
NAMES = {'s': ('sma',), 'e': ('ema',), 'r': ('rsi',), 'a': ('atr',),
         'm': ('macd', 'signal', 'histogram'), 'b': ('middle', 'upper', 'lower', 'stddev')}
UNIT = D(2) ** -64  # Unit roundoff of the pinned x86-64 toolchain.
errors, fractions, compared = defaultdict(D), defaultdict(D), defaultdict(int)


def target(config, key, start, end, **extra):
    return h.uri(PATH, **key, start=start, end=end, indicators=config, **extra)


def stored(path, key, start, end):
    """Rows for the reference: label, high, low and close in units of 10^-8."""
    return [(row['timestamp'], *(int(D(row[k]) * SCALE) for k in ('high', 'low', 'close')))
            for row in h.oracle(path, key, start, end)]


def expected_columns(rows, config):
    """Reference columns in response order, as (field, period, multiplier, values, deviations)."""
    groups = []  # One reference pass covers one configuration of each kind.
    for code in config.split('-'):
        group = next((g for g in groups if code[0] not in g), None)
        if group is None:
            groups.append(group := {})
        group[code[0]] = code
    passes = {}
    for group in groups:
        def numbers(kind, default):
            return group.get(kind, kind + default)[1:].split('_')
        band, k = numbers('b', '1_1')
        periods = (*map(int, numbers('s', '1') + numbers('e', '1') + numbers('r', '1') + numbers('m', '1_2_1')),
                   int(band), int(numbers('a', '1')[0]))
        columns = list(zip(*reference(rows, periods, D(k)))) or [()] * len(FIELDS)
        for kind, code in group.items():
            passes[code] = [(name, int(band), D(k), columns[FIELDS.index(name)], columns[FIELDS.index('stddev')])
                            for name in NAMES[kind]]
    return [column for code in config.split('-') for column in passes[code]]


def compare(rows, start, config, columns, span):
    """Checks served columns, whose rows start at `start`, against a full replay of `rows`.

    `span` is that of the reference's fixture pattern (SPANS), or None."""
    magnitude = D(max((row[1] for row in rows), default=1)) / SCALE
    skipped = sum(row[0] < start for row in rows)
    wanted = expected_columns(rows, config)
    assert len(columns) == len(wanted), config
    for served, (field, window, k, values, deviations) in zip(columns, wanted):
        assert len(served) == len(values) - skipped, (config, field)
        for i, (text, want) in enumerate(zip(served, values[skipped:]), skipped):
            assert (text is None) == (want is None), (config, field, rows[i][0], text, want)
            if want is None:
                continue
            error = abs(D(text) - want)
            budget = tolerance(field, want, deviations[i], UNIT, magnitude, window, k, span)
            assert error <= budget, (config, field, rows[i][0], text, want, error, budget)
            compared[field] += 1
            errors[field] = max(errors[field], error)
            if budget:
                fractions[field] = max(fractions[field], error / budget)


def rejected(rows, config, columns, span):
    """The output that `compare` refuses first, or None. Its statistics are left alone."""
    totals = (errors, fractions, compared)
    before = [dict(total) for total in totals]
    try:
        compare(rows, rows[0][0], config, columns, span)
    except AssertionError as error:
        return error.args[0][1]
    finally:
        for total, saved in zip(totals, before):
            total.clear()
            total.update(saved)
    return None


def outputs(data):
    return [item[name] for item in data['indicators'] for name in OUTPUTS[item['config'][0]]]


# Browser fixtures. STUDY crosses midnight, the hour that New York skips on
# 2024-03-10 and several gaps; LONG exceeds the calculation limit.
STUDY = (m.stamps('2024-03-08T14:30:00Z', 40) + m.stamps('2024-03-08T23:50:00Z', 20)
         + m.stamps('2024-03-10T06:45:00Z', 13) + m.stamps('2024-03-10T06:59:00Z', 32) + m.stamps('2024-03-11T13:30:00Z', 25))
LONG = m.stamps('2024-06-03T00:00:00Z', 17_000)


def insert(db, key, labels, closes, width=0, volume=0):
    for label, close in zip(labels, closes):
        h.add(db, key, label, close, close + width, close - width, close, volume)


def populate_browser(path):
    with h.writable(path) as db:
        db.execute('BEGIN IMMEDIATE')
        for symbol, labels in (('STUDY', STUDY), ('LONG', LONG)):
            insert(db, m.named(symbol), labels, [10_000_000_000 + (i * 7_919 % 1_013) * 3_000_001 for i in range(len(labels))],
                   width=5_000_003, volume=123)
        db.execute('COMMIT')


class MinuteAnalysisTests(unittest.TestCase):
    setUp = h.HistoricalTests.setUp
    command = m.MinuteTests.command
    private = h.HistoricalTests.private
    server = h.HistoricalTests.server
    audit = h.HistoricalTests.audit
    app = h.HistoricalTests.app
    error = h.HistoricalTests.error
    enabled = True
    largest = 0

    def get(self, port, url, headers=h.AUTH):
        return h.request(port, url, headers=headers, read_limit=1_048_577)

    def fetch(self, port, url):
        status, headers, body = self.get(port, url)
        self.assertEqual(status, 200, body[:200])
        self.assertEqual(headers.get_all('Content-Type'), ['application/json'])
        self.assertEqual(headers.get('Cache-Control'), 'no-store')
        self.assertEqual(int(headers['Content-Length']), len(body))
        self.assertLess(len(body), 604_096)
        type(self).largest = max(self.largest, len(body))
        self.private(body)
        return json.loads(body)

    def analyze(self, port, config, key, start, end, since='', span=None):
        """One checked analysis: contract, exact bars, metadata and every sample."""
        data = self.fetch(port, target(config, key, start, end, **({'from': since} if since else {})))
        self.assertEqual(list(data), ['schema_version', 'series', 'interval_seconds', 'calculation', 'bars', 'indicators'])
        self.assertEqual((data['schema_version'], data['series'], data['interval_seconds']), (1, key, 60))
        self.assertEqual(data['bars'], h.oracle(self.db, key, start, end))
        rows = stored(self.db, key, since or '0001-01-01T00:00:00Z', end)
        self.assertEqual(data['calculation'], dict(
            first_timestamp=rows[0][0] if rows else None, preceding_observations=len(rows) - len(data['bars']),
            observations_processed=len(rows), full_stored_prefix=not since))
        self.assertEqual([item['config'] for item in data['indicators']], config.split('-'))
        for item in data['indicators']:
            self.assertEqual(set(item), {'config', *OUTPUTS[item['config'][0]]})
        compare(rows, start, config, outputs(data), span)
        return data

    def store(self, series):
        with h.writable(self.db) as db:
            db.execute('BEGIN IMMEDIATE')
            for symbol, labels, closes, *rest in series:
                insert(db, m.named(symbol), labels, closes, *rest)
            db.execute('COMMIT')

    def test_admission(self):
        m.populate(self.db)
        good = target('s2', m.MINUTE, m.SHARED, m.SHARED)
        self.enabled = False
        with self.server() as port:
            reply = self.get(port, h.SYMBOLS)
            self.app(reply, 200)
            self.assertIsNone(reply[1].get(CAPABILITY))
            for url in (good, PATH, PATH + '?', PATH + '?nonsense=1', good.replace('1Min', '1Day')):
                self.error(self.get(port, url), 403, 'minute_history_disabled')
                self.error(self.get(port, url, {}), 401, 'unauthorized')
            # Refused before the database is reached.
            with h.writable(self.db) as db:
                db.execute('BEGIN EXCLUSIVE')
                self.error(self.get(port, good), 403, 'minute_history_disabled')
                db.execute('ROLLBACK')
        self.enabled = True
        with self.server() as port:
            reply = self.get(port, h.SYMBOLS)
            self.assertEqual(set(self.app(reply, 200)), {'schema_version', 'symbols', 'next_after'})
            self.assertEqual(reply[1].get_all(m.CAPABILITY), ['minute-bars-v1'])
            self.assertEqual(reply[1].get_all(CAPABILITY), ['minute-analysis-v1'])
            for url, headers in ((h.SYMBOLS, {}), (h.HEALTH, {}), (h.availability(), h.AUTH), (good, h.AUTH)):
                self.assertIsNone(self.get(port, url, headers)[1].get(CAPABILITY))
            for headers in ({}, {'Authorization': 'Bearer ' + 'f' * 64}):
                self.error(self.get(port, good, headers), 401, 'unauthorized')
            self.error(self.get(port, good, h.AUTH | {'Host': 'localhost'}), 400, 'invalid_authority')
            self.error(h.request(port, good, method='POST', headers=h.AUTH), 405, 'method_not_allowed')
            with h.writable(self.db) as db:
                db.execute('BEGIN EXCLUSIVE')
                self.error(self.get(port, good), 503, 'database_busy')
                db.execute('ROLLBACK')
            # The daily analysis still refuses minutes, and this route days.
            self.error(self.get(port, good.replace('minute-analysis', 'analysis')), 422, 'unsupported_series')
            for key in (h.BASE, m.MINUTE | {'timeframe': '1min'}, m.MINUTE | {'timeframe': '5Min'}):
                self.error(self.get(port, target('s2', key, m.SHARED, m.SHARED)), 422, 'unsupported_series')

    def test_grammar(self):
        m.populate(self.db)
        early, late = '0001-01-01T00:00:00Z', '9999-12-31T23:58:00Z'
        with self.server() as port:
            good = target('s2', m.MINUTE, m.SHARED, m.SHARED)
            self.fetch(port, good)
            self.fetch(port, target('s2', m.MINUTE, early, late, **{'from': early}))
            for suffix in ('&limit=1', '&before=' + m.SHARED, '&after=' + m.SHARED, '&indicators=s2', '&unknown=1', '&',
                           '&from=', '&from=2024-01-02', '&from=2024-01-02T05:01:00Z', '&from=2024-01-02T04:59:01Z',
                           '&from=2024-01-02T04:59Z', '&from=2024-02-30T00:00:00Z', '&from=' + early + '&from=' + early):
                with self.subTest(suffix=suffix):
                    self.error(self.get(port, good + suffix), 400, 'invalid_query')
            for field in (*m.MINUTE, 'start', 'end', 'indicators'):
                query = {**m.MINUTE, 'start': m.SHARED, 'end': m.SHARED, 'indicators': 's2'}
                del query[field]
                self.error(self.get(port, h.uri(PATH, **query)), 400, 'invalid_query')
            for bad in ('2024-01-02T05:00:01Z', '2024-01-02', '2024-01-02T24:00:00Z', '2024-02-30T05:00:00Z',
                        '9999-12-31T23:59:00Z', '2024-01-02T05:00:00+00:00'):
                for start, end in ((bad, late), (early, bad)):
                    self.error(self.get(port, target('s2', m.MINUTE, start, end)), 400, 'invalid_query')
            self.error(self.get(port, target('s2', m.MINUTE, late, early)), 400, 'invalid_query')
            for config in ('s0', 's4097', 'x1', 's1-s1', 'r1-r2', 's1-s2-e1-e2-s3', 'm2_1_1', 'b2_2.0', 'b2_100.1', 's' * 65,
                           's1-e2-r3-m1_2_3-a1-b2_2-s3-e4-r2'):
                self.error(self.get(port, target(config, m.MINUTE, m.SHARED, m.SHARED)), 400, 'invalid_query')

    def corruptions(self, rows, columns, span, fields):
        """Default columns are accepted as they are, and refused when one output is
        zeroed or is one tick off in its first, a middle or its last ready row.
        Every null stays."""
        names = [name for code in DEFAULTS.split('-') for name in NAMES[code[0]]]
        self.assertIsNone(rejected(rows, DEFAULTS, columns, span))
        for field in fields:
            at = names.index(field)
            ready = [i for i, text in enumerate(columns[at]) if text is not None]
            changes = {'zero': [text and '0.00000000000000000000E+0000' for text in columns[at]]}
            for i in (ready[0], ready[len(ready) // 2], ready[-1]):
                changes[i] = list(columns[at])
                changes[i][i] = str(D(columns[at][i]) + D(1) / SCALE)
            for change, column in changes.items():
                with self.subTest(field=field, change=change):
                    self.assertEqual(rejected(rows, DEFAULTS, [*columns[:at], column, *columns[at + 1:]], span), field)

    def test_comparison_controls(self):
        """The comparison itself, on wire text made from the reference."""
        names = [name for code in DEFAULTS.split('-') for name in NAMES[code[0]]]
        for pattern, fields in (('near_limit', SPAN_FIELDS), ('mixed', FIELDS)):
            rows, span = list(observations(pattern, 390)), SPANS.get(pattern)
            columns = [[None if v is None else f'{v:.20E}' for v in column[3]] for column in expected_columns(rows, DEFAULTS)]
            self.corruptions(rows, columns, span, fields)
            macd = [[text and '0' for text in column] if name in NAMES['m'] else column for name, column in zip(names, columns)]
            self.assertEqual(rejected(rows, DEFAULTS, macd, span), 'macd')
            for at, column in enumerate(columns):
                first = next(i for i, text in enumerate(column) if text is not None)
                for i, text in ((first, None), (first - 1, column[first])):
                    changed = [*column[:i], text, *column[i + 1:]]
                    self.assertEqual(rejected(rows, DEFAULTS, [*columns[:at], changed, *columns[at + 1:]], span), names[at])

    def test_every_output_against_the_reference(self):
        labels = m.stamps('2024-01-30T21:00:00Z', 390)
        quantum = [100 + i % 2 for i in range(390)]
        patterns = {name.upper().replace('_', ''): name
                    for name in ('flat', 'constant_limit', 'up', 'down', 'alternating', 'near_limit', 'mixed')}
        shapes = {symbol: [row[3] for row in observations(name, 390)] for symbol, name in patterns.items()}
        self.store([(symbol, labels, closes) for symbol, closes in (shapes | {'ONETICK': quantum}).items()])
        m.populate(self.db)
        before = self.db.read_bytes()
        with self.server() as port:
            for symbol in (*shapes, 'ONETICK'):
                with self.subTest(symbol=symbol):
                    span = SPANS.get(patterns.get(symbol))
                    data = self.analyze(port, DEFAULTS, m.named(symbol), labels[0], labels[-1], span=span)
                    self.assertEqual(len(data['bars']), 390)
                    if span is not None:
                        rows = stored(self.db, m.named(symbol), labels[0], labels[-1])
                        self.corruptions(rows, outputs(data), span, SPAN_FIELDS)
                        print(f'\n{symbol} maximum errors:', ', '.join(
                            f'{name}={max(abs(D(text) - want) for text, want in zip(served, values) if want is not None):.8E}'
                            for served, (name, _, _, values, _) in zip(outputs(data), expected_columns(rows, DEFAULTS))
                            if name in SPAN_FIELDS), flush=True)
                    self.assertEqual({row['volume'] for row in data['bars']}, {'0.00000000'})
                    self.analyze(port, 's1-e1-b1_0.001-r1-m1_2_1-a1-s390-e391', m.named(symbol), labels[0], labels[-1], span=span)
            # Each kind alone gives what it gives among the others.
            key = m.named('MIXED')
            together = {item['config']: item for item in self.analyze(port, DEFAULTS, key, labels[0], labels[-1])['indicators']}
            for code in DEFAULTS.split('-'):
                self.assertEqual(self.analyze(port, code, key, labels[0], labels[-1])['indicators'], [together[code]])
            # Zero is a value, not "not ready"; the first ready row is exact.
            for name, first in {'s20': 20, 'e50': 50, 'b20_2': 20, 'r14': 15, 'a14': 14}.items():
                values = together[name][OUTPUTS[name[0]][0]]
                self.assertEqual([v is None for v in values], [i < first for i in range(1, 391)], name)
            for name, first in {'line': 26, 'signal': 34, 'histogram': 34}.items():
                self.assertEqual(together['m12_26_9'][name].index(next(v for v in together['m12_26_9'][name] if v)), first - 1)
            flat = self.analyze(port, 'm1_2_1-r1', m.named('FLAT'), labels[0], labels[-1])
            self.assertEqual({D(v) for v in flat['indicators'][0]['line'][1:]}, {D(0)})
            for symbol, stamps in m.SERIES.items():
                if len(stamps) <= 1000:
                    self.analyze(port, DEFAULTS, m.named(symbol), stamps[0], stamps[-1])
        self.assertEqual(self.db.read_bytes(), before)
        self.assertEqual(set(self.directory.iterdir()), {self.db, self.token})

    def test_prefix_gaps_and_causality(self):
        m.populate(self.db)
        key = m.named('SESSION')
        labels, all_labels = m.SESSION, m.SESSION_LABELS
        with self.server() as port:
            whole = self.analyze(port, DEFAULTS, key, labels[0], labels[-1])
            self.assertEqual(len(whole['bars']), 388)
            columns = outputs(whole)
            # Overlapping windows with one initialization agree at every shared label.
            for first, last in ((0, 0), (13, 13), (90, 110), (240, 387)):
                part = self.analyze(port, DEFAULTS, key, labels[first], labels[last])
                self.assertEqual(outputs(part), [column[first:last + 1] for column in columns])
                self.assertEqual(part['calculation']['preceding_observations'], first)
                same = self.analyze(port, DEFAULTS, key, labels[first], labels[last], labels[0])
                self.assertEqual((outputs(same), same['calculation']['full_stored_prefix']), (outputs(part), False))
            # A missing label is no observation: nothing is displayed for it, and
            # the calculation is the one over the same rows without the gap.
            for gap in m.OMITTED:
                none = self.analyze(port, DEFAULTS, key, all_labels[gap], all_labels[gap])
                self.assertEqual((none['bars'], outputs(none)[0]), ([], []))
                self.assertGreater(none['calculation']['observations_processed'], 0)
            closes = [row[3] for row in stored(self.db, key, labels[0], labels[-1])]
            with h.writable(self.db) as db:
                db.execute('BEGIN IMMEDIATE')
                insert(db, m.named('GAPPY'), labels, closes, 100)
                insert(db, m.named('DENSE'), m.stamps('2024-01-03T14:30:00Z', 388), closes, 100)
                db.execute('COMMIT')
            dense = self.analyze(port, DEFAULTS, m.named('DENSE'), labels[0], labels[-1])
            gappy = self.analyze(port, DEFAULTS, m.named('GAPPY'), labels[0], labels[-1])
            self.assertEqual(outputs(dense), outputs(gappy))
            # Another seed is another calculation: recursive values and readiness differ.
            seeded = self.analyze(port, DEFAULTS, key, labels[200], labels[-1], labels[180])
            self.assertEqual(seeded['calculation']['preceding_observations'], 20)
            shared = [column[200:] for column in columns]
            self.assertEqual(outputs(seeded)[0], shared[0])
            self.assertIsNone(outputs(seeded)[1][0])
            self.assertNotEqual(outputs(seeded)[1][40], shared[1][40])
            # Before the first row, between rows and beyond the last one.
            self.assertEqual(self.analyze(port, 's2', key, labels[0], labels[5], '2020-01-01T00:00:00Z')
                             ['calculation']['first_timestamp'], labels[0])
            self.assertEqual(self.analyze(port, 's2', key, all_labels[101], labels[-1], all_labels[100])
                             ['calculation']['first_timestamp'], all_labels[101])
            empty = self.analyze(port, 's2', key, '2030-01-01T00:00:00Z', '2030-01-02T00:00:00Z', '2030-01-01T00:00:00Z')
            self.assertEqual(empty['calculation'], dict(first_timestamp=None, preceding_observations=0,
                                                        observations_processed=0, full_stored_prefix=False))
            # Appended observations change nothing that was there.
            with h.writable(self.db) as db:
                h.add(db, key, '2024-01-05T09:00:00Z', h.MAX, h.MAX, h.MAX, h.MAX, 0)
            after = self.analyze(port, DEFAULTS, key, labels[0], '2024-01-05T09:00:00Z')
            self.assertEqual([column[:-1] for column in outputs(after)], columns)
            # The same symbol and label in both timeframes.
            minute = self.analyze(port, 's1', m.MINUTE, m.SHARED, m.SHARED)
            daily = self.fetch(port, target('s1', h.BASE, m.SHARED, m.SHARED).replace('minute-analysis', 'analysis'))
            self.assertNotIn('interval_seconds', daily)
            self.assertEqual((D(outputs(minute)[0][0]).quantize(D('1e-8')), D(outputs(daily)[0][0]).quantize(D('1e-8'))),
                             (D('41.00000007'), D('110.00000003')))
            for change in ({'feed': 'iex'}, {'adjustment': 'split'}, {'currency': 'CAD'}, {'asof': '2024-12-30'}, {'symbol': 'OTHER'}):
                self.assertEqual(self.analyze(port, 's1', m.MINUTE | change, m.SHARED, m.SHARED)['bars'], [])

    def test_invalid_labels(self):
        m.populate(self.db)
        deep = m.stamps('2024-05-01T00:00:00Z', 1500)
        deep[200] = deep[200].replace(':00Z', ':30Z')
        wide, long = m.stamps('2024-05-01T00:00:00Z', 1001), m.stamps('2024-05-01T00:00:00Z', 16_385)
        for labels in (wide, long):
            labels[-1] = labels[-1].replace(':00Z', ':30Z')
        self.store([(name, labels, [3] * len(labels)) for name, labels in (('DEEP', deep), ('WIDE', wide), ('LONGBAD', long))])
        with self.server() as port:
            for symbol, labels in m.INTERIOR.items():
                for start in (labels[0], '2024-01-02T00:03:00Z'):  # Displayed, then warm-up only.
                    self.error(self.get(port, target('s2', m.named(symbol), start, '2024-01-04T00:00:00Z')), 500, 'database_failure')
            key = m.named('DEEP')
            self.error(self.get(port, target('s2', key, deep[900], deep[950])), 500, 'database_failure')
            self.analyze(port, 's2', key, deep[900], deep[950], deep[201])
            self.analyze(port, 's2', key, deep[100], deep[199])
            # The excess row is a defect, not merely one too many.
            self.error(self.get(port, target('s2', m.named('WIDE'), wide[0], '2024-05-01T17:00:00Z')), 500, 'database_failure')
            self.error(self.get(port, target('s2', m.named('LONGBAD'), long[-2], '2024-06-01T00:00:00Z')), 500, 'database_failure')

    def test_snapshot_and_single_statement(self):
        m.populate(self.db)
        key, later = m.named('MIDNIGHT'), '2024-02-29T00:05:00Z'
        url = target('s2', key, m.MIDNIGHT[0], later)
        log = self.directory / 'statements'
        with self.audit(HISTORY_AUDIT_SNAPSHOT='1', HISTORY_AUDIT_ANALYSIS='1', HISTORY_AUDIT_SQL=str(log)) as (port, event, release, _), \
                h.writable(self.db) as db, ThreadPoolExecutor(1) as pool:
            db.execute('BEGIN IMMEDIATE')
            h.add(db, key, later, 1, 1, 1, 1, 0)
            pending = pool.submit(self.fetch, port, url)
            try:
                event(b'H')
                db.execute('PRAGMA busy_timeout=0')
                with self.assertRaisesRegex(sqlite3.OperationalError, 'locked'):
                    db.execute('COMMIT')
            finally:
                release()
            old = pending.result(timeout=h.TIMEOUT)
            db.execute('PRAGMA busy_timeout=1000')
            db.execute('COMMIT')
            self.assertEqual([row['timestamp'] for row in old['bars']], m.MIDNIGHT)
            self.assertEqual((old['calculation']['observations_processed'], len(outputs(old)[0])), (4, 4))
            new = self.analyze(port, 's2', key, m.MIDNIGHT[0], later)
            self.assertEqual([row['timestamp'] for row in new['bars']], m.MIDNIGHT + [later])
            self.assertEqual(outputs(new)[0][:4], outputs(old)[0])
        # Bars and samples of the two requests came from one bounded read each.
        reads = [line for line in log.read_text().splitlines() if ' FROM bars ' in line]
        self.assertEqual(len(reads), 2)
        self.assertEqual(len(set(reads)), 1)
        self.assertTrue(reads[0].endswith('ORDER BY timestamp LIMIT ?10'), reads[0])

    def test_limits(self):
        labels = m.stamps('2024-01-01T00:00:00Z', 16_385)
        self.store([('LIMITS', labels, [row[3] for row in observations('limits', len(labels))])])
        key = m.named('LIMITS')
        with self.server() as port:
            for count in (999, 1000):
                self.assertEqual(len(self.analyze(port, DEFAULTS, key, labels[0], labels[count - 1])['bars']), count)
            self.error(self.get(port, target('s1', key, labels[0], labels[1000])), 400, 'result_limit')
            for count in (16_383, 16_384):
                data = self.analyze(port, 's20-e20-a14', key, labels[count - 1], labels[count - 1])
                self.assertEqual(data['calculation']['observations_processed'], count)
            reply = self.get(port, target('s1', key, labels[-1], labels[-1]))
            self.error(reply, 400, 'history_limit')
            self.assertIn('Select a calculation start', reply[2].decode())
            self.analyze(port, 's20-e20-a14', key, labels[-1], labels[-1], labels[1])
            # Both limits exceeded: the one that the rows reach first is reported.
            self.error(self.get(port, target('s1', key, labels[1], labels[-1])), 400, 'result_limit')
            self.error(self.get(port, target('s1', key, labels[-1000], labels[-1])), 400, 'history_limit')

    def test_widest_request_and_response(self):
        wide = h.WIDE_KEY | {'timeframe': '1Min'}
        labels = m.stamps('2024-01-01T00:00:00Z', 16_384)
        with h.writable(self.db) as db:
            db.execute('BEGIN IMMEDIATE')
            for i, label in enumerate(labels):
                price = h.MAX if i % 2 else h.MAX // 4
                h.add(db, wide, label, price, price, price, price, h.MAX)
            db.execute('COMMIT')
        before = self.db.read_bytes()
        with self.server() as port:
            query = {**wide, 'start': labels[-1000], 'end': labels[-1], 'indicators': MAX_CONFIG, 'from': labels[0]}
            raw, url = PATH + '?' + '&'.join(f'{k}={v}' for k, v in query.items()), h.uri(PATH, **query)
            self.assertEqual((len(raw), len(url)), (323, 335))
            began = perf_counter()
            data = self.fetch(port, url)
            print(f'\n16384/1000, maximum configuration: {perf_counter() - began:.4f} s')
            compare(stored(self.db, wide, labels[0], labels[-1]), labels[-1000], MAX_CONFIG, outputs(data), None)
            self.assertEqual((len(data['bars']), [len(c) for c in outputs(data)]), (1000, [1000] * 13))
            self.assertEqual(len(self.fetch(port, raw)['bars']), 1000)
            size = len(json.dumps(data, separators=(',', ':')))
            for column in outputs(data):
                column[:] = ['-9.' + '9' * 20 + 'E-1234'] * 1000
            bound = len(json.dumps(data, separators=(',', ':')))
            print(f'measured {size} bytes; every sample at 29 characters {bound}', flush=True)
            self.assertLess(bound, 604_096)
            # Escape further value bytes up to the limit of the raw target.
            room, padded = (512 - len(url)) // 2, url
            symbol = '=' + h.WIDE
            padded = padded.replace(symbol, '=' + '%5A' * 32)
            config = ''.join(f'%{ord(c):02X}' for c in MAX_CONFIG[:room - 32])
            padded = padded.replace('=' + MAX_CONFIG, '=' + config + MAX_CONFIG[room - 32:])
            self.assertEqual(len(padded), 511)
            self.fetch(port, padded)
            self.error(self.get(port, padded + 'zz'), 414, 'target_too_long')
        self.assertEqual(self.db.read_bytes(), before)

    def test_large_history(self):
        labels = m.stamps('2024-01-01T00:00:00Z', 120_000)
        self.store([('YEARS', labels, [row[3] for row in observations('mixed', len(labels))], 100)])
        before, key = self.db.read_bytes(), m.named('YEARS')
        with self.server() as port:
            pid = next(int(p) for p in os.listdir('/proc') if p.isdigit() and self.is_server(p))
            timings = {}
            for name, status, since in (('full prefix refused', 400, ''), ('from display start', 200, labels[-1000]),
                                        ('longest explicit prefix', 200, labels[-16_384])):
                url = target(DEFAULTS, key, labels[-1000], labels[-1], **({'from': since} if since else {}))
                began = perf_counter()
                reply = self.get(port, url)
                timings[name] = f'{perf_counter() - began:.4f} s, {len(reply[2])} bytes'
                self.assertEqual(reply[0], status)
                if status == 400:
                    self.error(reply, 400, 'history_limit')
                else:
                    data = self.analyze(port, DEFAULTS, key, labels[-1000], labels[-1], since)
                    self.assertEqual(data['calculation']['first_timestamp'], since)
            peak = next(line.split()[1] for line in Path(f'/proc/{pid}/status').read_text().splitlines() if line.startswith('VmHWM'))
            print(f'\n120,000 stored rows: {timings}; peak resident {peak} kB', flush=True)
        self.assertEqual(self.db.read_bytes(), before)

    def is_server(self, pid):
        try:
            return str(self.db).encode() in Path(f'/proc/{pid}/cmdline').read_bytes()
        except OSError:
            return False

    @classmethod
    def tearDownClass(cls):
        print(f'\nlargest minute analysis: {cls.largest} bytes\noutput      samples  max absolute error  max fraction of tolerance')
        for field in FIELDS:
            print(f'{field:10s} {compared[field]:8,d}  {errors[field]:18.8E}  {fractions[field]:.3%}')


if __name__ == '__main__':
    unittest.main(verbosity=2)
