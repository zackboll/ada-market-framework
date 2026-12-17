# SPDX-License-Identifier: Apache-2.0
"""Independent UTC and identity oracle; all fixtures are invented here."""
import datetime as dt
import hashlib
import json
import os
import random
import sqlite3
import subprocess
import sys
import tempfile
from contextlib import closing
from pathlib import Path

import test_replay_sqlite as sql

sql.PROBE = sql.PROBE.with_name('minute_replay_probe')
sql.AUDIT = sql.AUDIT.with_name('minute_audit.so')
MINUTE = dt.timedelta(minutes=1)
SECOND = dt.timedelta(seconds=1)
DAY = '2024-01-02'
START = dt.datetime(2024, 1, 2, 14, 30, tzinfo=dt.timezone.utc)
LIMITS = [32, 16384, 100000, 1000000, 1000000, 16384]


def stamp(t):
    return t.strftime('%Y-%m-%dT%H:%M:%SZ')


def key(symbol, mapping=DAY):
    return ('synthetic', symbol, 'synthetic', 'raw', '1Min', 'USD', mapping)


def calendar(spans):
    days = {}
    for start, n in spans:
        days.setdefault(str(start.date()), []).append(dict(open_utc=stamp(start), close_utc=stamp(start + n * MINUTE)))
    return dict(schema_version=2, calendar_id='demo', timezone='America/New_York',
                from_date=min(days), through_date=max(days),
                sessions=[dict(date=d, intervals=v) for d, v in days.items()])


def schedule(doc):
    i = 0
    for session in doc['sessions']:
        for span in session['intervals']:
            i += 1
            t = dt.datetime.fromisoformat(span['open_utc'])
            while t < dt.datetime.fromisoformat(span['close_utc']):
                yield i, session['date'], t
                t += MINUTE


def scope(first, evaluation, last, lag, policy='allow-missing'):
    return [stamp(first), stamp(evaluation), stamp(last), lag,
            stamp(last + MINUTE + dt.timedelta(seconds=lag)), policy]


def encode(doc):
    return json.dumps(doc, separators=(',', ':'))


def oracle(doc, request, keys, rows, suffix=''):
    first, evaluation, last, lag, cutoff, policy = request
    selected = [(i, day, t) for i, day, t in schedule(doc) if first <= stamp(t) <= last]
    intervals = [(s['date'], p['open_utc'], p['close_utc']) for s in doc['sessions'] for p in s['intervals']]
    raw = (encode(doc) + suffix).encode('ascii')
    fields = ['market-replay-minute-v1', *request, doc['calendar_id'], doc['timezone'], doc['from_date'],
              doc['through_date'], hashlib.sha256(raw).hexdigest(), len(intervals)]
    fields.extend(part for interval in intervals for part in interval)
    keys = sorted(keys)
    fields.extend([len(keys), *(part for k in keys for part in k), len(selected)])
    lookup = {r[:8]: sql.bar_csv(r) for r in rows}
    present = dict.fromkeys(keys, 0)
    batches = []
    for seq, (i, day, t) in enumerate(selected, 1):
        release = stamp(t + dt.timedelta(seconds=60 + lag))
        label = stamp(t)
        assert release <= cutoff
        fields.extend([seq, i, label, release])
        stage = 'WARM_UP' if label < evaluation else 'EVALUATION'
        batch = [f'{seq} {day} {i} {label} {release} {stage}']
        for k in keys:
            value = lookup.get((*k, label), '')
            assert value or policy == 'allow-missing'
            present[k] += bool(value)
            fields.append(value)
            batch.append(value or '-')
        batches.append('|'.join(batch))
    framed = ''.join(f'{len(str(v))}:{v}' for v in fields).encode('ascii')
    digest = hashlib.sha256(framed).hexdigest()
    n = len(selected)
    expected = n * len(keys)
    count = sum(present.values())
    header = [digest, f'{n} {expected} {count} {expected-count}']
    header.extend(f'{" ".join(k)} {n} {n} {v} {n-v}' for k, v in present.items())
    return [*header, *batches]


class Fixture:
    def __init__(self, root):
        self.path = root / 'case.txt'
        self.db = sql.make_db(root / 'replay.db', [])

    def load(self, doc, request, keys, rows, limits=LIMITS, suffix='', memory=True):
        lines = [encode(doc) + suffix, len(keys), *request, *limits]
        if memory:
            rows = list(rows)
        for k in keys:
            series = sorted((r for r in rows if r[:7] == k), key=lambda r: r[7]) if memory else []
            lines.extend([*k, len(series), *map(sql.bar_csv, series)])
        self.path.write_text('\n'.join(map(str, lines)) + '\n', encoding='ascii')
        with closing(sqlite3.connect(self.db)) as db, db:
            db.execute('DELETE FROM bars')
            db.executemany(sql.INSERT, rows)

    def run(self, mode='db', failure=None):
        p = sql.probe(self.db, self.path, mode)
        if failure:
            assert p.returncode != 0 and failure in p.stderr, (failure, mode, p.stderr, p.stdout[:100])
        else:
            assert p.returncode == 0, (mode, p.stderr)
        return p.stdout.splitlines()

    def compare(self, doc, request, keys, rows, limits=LIMITS, suffix=''):
        self.load(doc, request, keys, rows, limits, suffix)
        expected = oracle(doc, request, keys, rows, suffix)
        for mode in ['db', 'memory']:
            actual = self.run(mode)
            assert actual == expected, (mode, next(((a, b) for a, b in zip(actual, expected) if a != b), 'length'))
        return expected


def fixed():
    doc = calendar([(START, 10)])
    request = scope(START, START + 3 * MINUTE, START + 6 * MINUTE, 120)
    a, b = key('A'), key('B')
    rows = [sql.row(k, stamp(START + i * MINUTE), i) for k, i in
            [(a, 1), (a, 4), (a, 8), (b, 1), (b, 6), ((*a[:4], '1Day', *a[5:]), 2), (key('A', '2024-01-01'), 3)]]
    return doc, request, [b, a], rows


def contract(f):
    doc, req, keys, rows = fixed()
    exact = [2, 1, 7, 14, 4, 1]
    baseline = f.compare(doc, req, keys, rows, exact)
    assert baseline[0] == '55f2e8bf181c9bc27c42b5961f9aa55fd1eb37afa7b4ddffc32a5cec56ae3f4e'
    assert baseline[1] == '7 14 4 10'
    assert [i for i, b in enumerate(baseline[4:]) if b.endswith('|-|-')] == [0, 2, 3, 5]
    assert sum('WARM_UP' in b for b in baseline) == 3
    assert f.compare(doc, req, keys[::-1], rows[::-1]) == baseline
    assert f.compare(doc, req, keys, rows, suffix=' ')[0] != baseline[0]
    for index in (2, 4):
        changed = rows.copy()
        changed[index] = sql.row(rows[index][:7], rows[index][7], 17)
        result = f.compare(doc, req, keys, changed)
        if index == 2:
            assert result == baseline
        else:
            assert result[4:-1] == baseline[4:-1] and result[-1] != baseline[-1] and result[0] != baseline[0]
    f.load(doc, req, keys, rows, exact)
    assert f.run('cancel') == ['reused', *baseline]
    for mode in ('wrong-key', 'overpage', 'unfiltered'):
        f.run(mode, 'INVALID_OBSERVATION')
    # Corrupt just the synchronous source, not SQLite's unique index.
    # Supply both bad rows in the same callback; with a one-row limit the
    # fixture's own range filter would hide the second, earlier timestamp.
    f.load(doc, req, keys, rows)
    original = f.path.read_text()
    one, two = map(sql.bar_csv, rows[:2])
    for replacement in (two + '\n' + one, one + '\n' + one, one.replace('A,', 'Z,') + '\n' + two):
        f.path.write_text(original.replace(one + '\n' + two, replacement))
        f.run('memory', 'INVALID_OBSERVATION')
    for i in (0, 2, 3, 4):
        smaller = exact.copy()
        smaller[i] -= 1
        f.load(doc, req, keys, rows, smaller)
        for mode in ('db', 'memory'):
            f.run(mode, 'LIMIT_EXCEEDED')
    split = calendar([(START, 3), (START + 3 * MINUTE, 7)])
    f.load(split, req, keys, rows, exact)
    f.run('memory', 'LIMIT_EXCEEDED')
    for i in range(6):
        for invalid in (0, LIMITS[i] + 1):
            limits = LIMITS.copy()
            limits[i] = invalid
            f.load(doc, req, keys, rows, limits)
            f.run('memory', 'CONSTRAINT_ERROR')
    f.load(doc, req[:-1] + ['complete'], keys, rows)
    for mode in ('db', 'memory'):
        f.run(mode, 'INCOMPLETE_COVERAGE')
    daily = (*keys[0][:4], '1Day', *keys[0][5:])
    for invalid in ([], [daily], [daily, *keys], keys * 2, [key('')], [key('A', '2024-02-30')]):
        f.load(doc, req, invalid, rows)
        f.run('memory', 'INVALID_REQUEST')
    for i, value in [(0, '2024-01-02T14:29:00Z'), (1, req[2][:-3] + '01Z'), (2, '2024-01-02T14:40:00Z'),
                     (1, '2024-01-02T14:38:00Z'), (4, '2024-02-30T00:00:00Z'), (4, '2024-01-02T14:38:59Z')]:
        bad = req.copy()
        bad[i] = value
        f.load(doc, bad, keys, rows[:4])
        for mode in ('db', 'memory'):
            f.run(mode, 'INVALID_REQUEST')
    gap = calendar([(START, 3), (START + 4 * MINUTE, 3)])
    f.load(gap, req, keys, rows)
    f.run('memory', 'INVALID_REQUEST')
    end = START.replace(year=2399, month=12, day=31, hour=23, minute=58)
    f.load(calendar([(end, 1)]), [stamp(end)] * 3 + [60, '2399-12-31T23:59:59Z', 'allow-missing'], keys, [])
    f.run('memory', 'INVALID_REQUEST')
    print('fixture, invalid input, bounds and cancellation passed', baseline[0], flush=True)


def transactions(f):
    doc, request, keys, rows = fixed()
    limits = LIMITS[:-1] + [1]
    f.load(doc, request, keys, rows, limits)
    before = f.db.read_bytes()
    expected = oracle(doc, request, keys, rows)
    with sql.audited(f.db, f.path, 'db', shifted_clock=True) as (proc, events, _):
        sql.receive(events, b'C')
        assert sql.completed(proc).splitlines() == expected
    assert before == f.db.read_bytes()
    new = sql.row(keys[0], stamp(START), 11)
    with closing(sqlite3.connect(f.db, timeout=0.05)) as writer:
        writer.execute('BEGIN EXCLUSIVE')
        f.run('db', 'STORAGE.BUSY')
        writer.rollback()
        with sql.audited(f.db, f.path, 'pause', between=True) as (proc, events, gate):
            sql.receive(events, b'H')
            writer.execute('BEGIN IMMEDIATE')
            writer.execute(sql.INSERT, new)
            try:
                writer.commit()
                raise AssertionError('commit between pages')
            except sqlite3.OperationalError as exc:
                assert exc.sqlite_errorcode == sqlite3.SQLITE_BUSY
                writer.rollback()
            os.write(gate, b'G')
            sql.receive(events, b'C')
            assert proc.stdout.readline() == 'captured\n'
            writer.execute('BEGIN EXCLUSIVE')
            writer.execute(sql.INSERT, new)
            writer.commit()
            proc.stdin.write('\n')
            proc.stdin.flush()
            assert sql.completed(proc).splitlines() == expected
    assert f.run() == oracle(doc, request, keys, rows + [new])
    for seconds, error in [('01', 'INVALID_OBSERVATION'), ('59', 'INVALID_OBSERVATION'), ('99', 'INVALID_DATABASE')]:
        bad = sql.row(keys[1], f'{DAY}T14:31:{seconds}Z', 12)
        f.load(doc, request, keys, rows + [bad], limits, memory=False)
        with sql.audited(f.db, f.path, 'db') as (proc, events, _):
            sql.receive(events, b'C')
            sql.completed(proc, error)
        with closing(sqlite3.connect(f.db, timeout=0)) as db:
            db.execute('BEGIN EXCLUSIVE')
            db.rollback()
    print('one read-only snapshot, contention, mutation and cleanup passed', flush=True)


def tail_sample(split):
    k = key('A')
    req = scope(START, START, START + 2 * MINUTE, 0, 'complete')
    good = [sql.row(k, stamp(START + i * MINUTE), i) for i in range(3)]
    spans = [(START, 2), (START + 2 * MINUTE, 1)] if split else [(START, 3)]
    return calendar(spans), req, [k], good


def selected_seconds(doc, req):
    def seconds(first, stop):
        return {first + i * SECOND for i in range((stop - first) // SECOND)}

    authorized = set().union(*(seconds(dt.datetime.fromisoformat(span['open_utc']),
                                       dt.datetime.fromisoformat(span['close_utc']))
                               for day in doc['sessions'] for span in day['intervals']))
    requested = seconds(dt.datetime.fromisoformat(req[0]), dt.datetime.fromisoformat(req[2]) + SECOND)
    return authorized & requested


def internal_interval_tail(f):
    k = key('A')
    failures = []

    def check(name, doc, req, good, tail, outside=()):
        selected = selected_seconds(doc, req)
        # Include ignored rows alongside every case; none can fill a slot or
        # mask rejection. The same-symbol decoy differs only by mapping date.
        decoys = [(k, t) for t in outside] + [(key('A', '2024-01-01'), tail + SECOND)]
        assert all(key_ != k or t not in selected for key_, t in decoys)
        inputs = good + [sql.row(key_, stamp(t), 8) for key_, t in decoys]
        assert all(dt.datetime.fromisoformat(row[7]) in selected for row in good)
        expected = oracle(doc, req, [k], good)
        assert [line.split()[3] for line in expected[3:]] == sorted(stamp(t) for t in selected if t.second == 0)
        for size in (1, 2, 16384):
            caps = LIMITS[:-1] + [size]
            assert f.compare(doc, req, [k], inputs, caps) == expected
            for offset in (1, 59):
                t = tail + offset * SECOND
                assert t in selected
                f.load(doc, req, [k], inputs + [sql.row(k, stamp(t), 4)], caps)
                for mode in ('memory', 'db'):
                    # Run every backend and page size even if a case fails.
                    p = sql.probe(f.db, f.path, mode)
                    if not (p.returncode and 'MARKET.REPLAY.INVALID_OBSERVATION' in p.stderr and not p.stdout):
                        failures.append((name, size, stamp(t), mode, p.returncode, p.stderr.strip()))
        return expected

    results = []
    for flag, name in ((False, 'whole'), (True, 'adjacent')):
        doc, req, _, good = tail_sample(flag)
        results.append(check(name, doc, req, good, START + MINUTE, (START + 2 * MINUTE + SECOND,)))
    whole, split = results
    assert whole[0] != split[0] and whole[1:3] == split[1:3]
    assert [line.split()[2] for line in whole[3:]] == ['1', '1', '1']
    assert [line.split()[2] for line in split[3:]] == ['1', '1', '2']
    assert [line.split()[3] for line in split[3:]] == [stamp(START + i * MINUTE) for i in range(3)]

    doc, req, _, good = tail_sample(True)
    req[-1] = 'allow-missing'
    check('allow-full', doc, req, good, START + MINUTE)
    check('allow-absent-tail-label', doc, req, good[:1] + good[2:], START + MINUTE)

    night = START.replace(hour=23, minute=58)
    for name, spans, first, last, tail, outside in (
        ('one-minute', [(START, 1), (START + MINUTE, 2)], START, START + 2 * MINUTE, START, ()),
        ('break', [(START - 3 * MINUTE, 1), (START - MINUTE, 3), (START + 4 * MINUTE, 3)],
         START, START + 5 * MINUTE, START + MINUTE,
         (START - 3 * MINUTE, START - SECOND, START + 2 * MINUTE, START + 3 * MINUTE + 59 * SECOND,
          START + 5 * MINUTE + SECOND)),
        ('overnight', [(night, 4), (night + 4 * MINUTE, 2)], night + MINUTE, night + 4 * MINUTE, night + 3 * MINUTE,
         (night + 59 * SECOND, night + 4 * MINUTE + SECOND)),
    ):
        doc = calendar(spans)
        req = scope(first, first, last, 0, 'complete')
        labels = sorted(t for t in selected_seconds(doc, req) if t.second == 0)
        good = [sql.row(k, stamp(label), i) for i, label in enumerate(labels)]
        check(name, doc, req, good, tail, outside)
    assert not failures, 'internal interval tail:\n' + '\n'.join(map(str, failures))
    print('internal interval tails, adjacent opens, breaks and clipped second bounds passed', flush=True)


def tail_paging(f):
    env = dict(os.environ, LD_PRELOAD=str(sql.AUDIT), MINUTE_BENCHMARK='1')
    for split, counts in ((False, (3, 2, 1)), (True, (4, 3, 2))):
        doc, req, keys, rows = tail_sample(split)
        for size, queries in zip((1, 2, 16384), counts):
            f.load(doc, req, keys, rows, LIMITS[:-1] + [size])
            p = sql.probe(f.db, f.path, 'bench', env=env)
            assert p.returncode == 0 and p.stdout.split()[:2] == ['3', '3'], (p.stdout, p.stderr)
            assert int(p.stderr) == queries, (split, size, p.stderr)

    # The first query is exactly full; the next page rejects the last second
    # of the interval. Audit close in-process before replaying the reused target.
    doc, req, keys, rows = tail_sample(True)
    bad = sql.row(keys[0], stamp(START + 2 * MINUTE - SECOND), 4)
    f.load(doc, req, keys, rows + [bad], LIMITS[:-1] + [2])
    before = f.db.read_bytes()
    reused = ['reused', *oracle(doc, req, keys, rows)]
    assert f.run('memory-reuse') == reused
    with sql.audited(f.db, f.path, 'db-reuse', between=True) as (proc, events, gate):
        sql.receive(events, b'H')
        os.write(gate, b'G')
        sql.receive(events, b'C')
        assert sql.completed(proc).splitlines() == reused
    assert f.db.read_bytes() == before
    with closing(sqlite3.connect(f.db, timeout=0)) as db:
        db.execute('BEGIN EXCLUSIVE')
        db.rollback()
    print('interval-tail query counts, late rejection cleanup and target reuse passed', flush=True)


def generated(f):
    rng = random.Random(2002)
    for case in range(1000):
        n = rng.randrange(3, 16)
        start = START + dt.timedelta(days=rng.randrange(300), minutes=rng.randrange(-360, 360))
        spans = [(start, n), (start + (n + rng.choice([0, 3, 60])) * MINUTE, n)]
        if case % 5 == 0:
            spans = [(START.replace(month=2, day=29, hour=23, minute=58), n)]
        elif case % 5 == 1:
            spans = [(START.replace(month=3, day=8), n), (START.replace(month=3, day=11, hour=13), n)]
        doc = calendar(spans)
        labels = [t for _, _, t in schedule(doc)]
        first, last = labels[rng.randrange(2)], labels[-rng.randrange(1, 3)]
        lag = rng.choice([0, 1, 120, 604800, rng.randrange(604801)])
        evaluation = rng.choice([t for t in labels if first <= t <= last])
        request = scope(first, evaluation, last, lag, 'complete' if case % 4 == 0 else 'allow-missing')
        keys = [key('A'), key('A', '2024-02-29'), key('AA'), ('alpaca', 'B', 'iex', 'split', '1Min', 'CAD', DAY)]
        rng.shuffle(keys)
        rows = [sql.row(k, stamp(t), rng.randrange(100)) for k in keys for t in labels
                if case % 4 == 0 or (case % 4 != 1 and rng.random() < 0.35)]
        # Rows during closures and outside authorized hours are not replay events.
        for t in [labels[0] - MINUTE, labels[-1] + MINUTE, labels[n-1] + MINUTE]:
            if t not in labels and not any(r[7] == stamp(t) for r in rows):
                rows.append(sql.row(keys[0], stamp(t), 2))
        rng.shuffle(rows)
        limits = LIMITS[:-1] + [rng.choice([1, 2, 3, 8, 16384])]
        f.compare(doc, request, keys, rows, limits)
        if case % 10 == 0:
            request[4] = stamp(dt.datetime.fromisoformat(request[4]) - dt.timedelta(seconds=1))
            f.load(doc, request, keys, rows, limits)
            for mode in ('memory', 'db'):
                f.run(mode, 'INVALID_REQUEST')
    print('1000 oracle matches + 100 one-second rejections per backend, seed 2002')


def workload(n):
    return calendar([(START + dt.timedelta(days=i), min(n - i * 390, 390)) for i in range((n + 389) // 390)])


def ceilings(f):
    # All spans count, not just the single one selected by the request.
    doc = calendar([(START + i * MINUTE, 1) for i in range(16384)])
    f.compare(doc, scope(START, START, START, 0), [key('A')], [])
    f.load(doc, scope(START, START, START, 0), [key('A')], [], [1, 16383, 1, 1, 1, 1])
    f.run('memory', 'LIMIT_EXCEEDED')
    for n, width in [(100001, 1), (100000, 11), (1, 33), (1, 32), (100000, 10)]:
        doc = workload(n)
        end = list(schedule(doc))[-1][2]
        keys = [key('S' + str(i)) for i in range(width)]
        f.load(doc, scope(START, START, end, 0), keys, [])
        if n > 100000 or n * width > 1000000 or width > 32:
            f.run('memory', 'LIMIT_EXCEEDED')
        else:
            assert f.run('bench')[0].split()[:2] == [str(n), '0']
    print('hard workload ceilings passed')


def benchmark(f):
    for n, width in [(390, 1), (1950, 1), (9750, 1), (100000, 1), (100000, 10)]:
        doc = workload(n)
        labels = [t for _, _, t in schedule(doc)]
        keys = [key('S' + str(i)) for i in range(width)]
        for stride in (1, 20):
            rows = (sql.row(k, stamp(t), i) for k in keys for i, t in enumerate(labels[::stride]))
            f.load(doc, scope(START, START, labels[-1], 120), keys, rows, LIMITS[:-1] + [256], memory=False)
            env = dict(os.environ, LD_PRELOAD=str(sql.AUDIT), MINUTE_BENCHMARK='1')
            with subprocess.Popen([sql.PROBE, f.db, f.path, 'bench'], stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True, env=env) as proc:
                _, status, usage = os.wait4(proc.pid, 0)
                proc.returncode = os.waitstatus_to_exitcode(status)
                out, err = proc.communicate()
                assert proc.returncode == 0, err
                assert out.split()[:2] == [str(n), str(width * len(labels[::stride]))]
                print(width, stride, out.strip(), int(err), usage.ru_maxrss, flush=True)


if __name__ == '__main__':
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='replay-minute-') as directory:
        fixture = Fixture(Path(directory))
        if sys.argv[1:] == ['--benchmark']:
            benchmark(fixture)
        else:
            contract(fixture)
            internal_interval_tail(fixture)
            tail_paging(fixture)
            transactions(fixture)
            ceilings(fixture)
            generated(fixture)
