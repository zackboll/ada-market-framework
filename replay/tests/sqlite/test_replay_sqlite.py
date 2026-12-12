# SPDX-License-Identifier: Apache-2.0
"""Synthetic v1 SQLite fixtures and a separate, compatible rollback writer."""
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import select
import shutil
import sqlite3
import subprocess
import sys
import tempfile
from contextlib import closing, contextmanager

ROOT = Path(__file__).resolve().parents[3]
INIT = ROOT / 'build/bin/market-storage'
PROBE = ROOT / 'build/bin/test_replay_sqlite'
AUDIT = ROOT / 'build/obj/replay_sqlite_tests/replay_audit.so'
INSERT = ('INSERT INTO bars(provider,symbol,feed,adjustment,timeframe,currency,asof,'
          'timestamp,open,high,low,close,volume) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)')


def keys(count):
    return [('synthetic', f'TEST{chr(65 + i // 10)}{i % 10}', 'synthetic', 'raw',
             '1Day', 'USD', '2024-01-01') for i in range(count)]


def schedule(path, days):
    days = [day.isoformat() for day in days]
    doc = dict(schema_version=1, calendar_id='invented-v1', timezone='UTC',
               from_date=days[0], through_date=days[-1],
               sessions=[dict(date=d, label_utc=d + 'T05:00:00Z', eligible_utc=d + 'T21:10:00Z') for d in days])
    path.write_text(json.dumps(doc, separators=(',', ':')), encoding='ascii')
    path.chmod(0o600)
    return doc


def row(key, label, n):
    close = (20 + (n * 31) % 47) * 100_000_000 + 12_345_678
    return (*key, label, close, close + 100_000_001, close - 1, close, 1)


def make_db(path, rows):
    subprocess.run([INIT, 'init', '--db', path], check=True, capture_output=True, timeout=10)
    with closing(sqlite3.connect(path)) as writer, writer:
        writer.executemany(INSERT, rows)
    return path


def probe(db, calendar, mode, **kwargs):
    return subprocess.run([PROBE, db, calendar, mode], text=True, capture_output=True, timeout=10, **kwargs)


def receive(fd, expected):
    assert select.select([fd], [], [], 10)[0], f'timed out waiting for {expected!r}'
    assert os.read(fd, len(expected)) == expected


@contextmanager
def audited(db, calendar, mode, *, between=False, shifted_clock=False):
    er, ew = os.pipe()
    gr, gw = os.pipe()
    try:
        env = dict(os.environ, LD_PRELOAD=str(AUDIT), REPLAY_EVENTS=str(ew), REPLAY_RELEASE=str(gr))
        if between:
            env['REPLAY_PAUSE'] = '1'
        if shifted_clock:
            env['REPLAY_CLOCK_SHIFT'] = '1'
        with subprocess.Popen([PROBE, db, calendar, mode], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, text=True, env=env, pass_fds=(ew, gr)) as proc:
            try:
                yield proc, er, gw
            finally:
                if proc.poll() is None:
                    proc.kill()
    finally:
        for fd in (er, ew, gr, gw):
            os.close(fd)


def completed(proc, error=None):
    out, err = proc.communicate(timeout=10)
    if error is None:
        assert proc.returncode == 0, (proc.returncode, err)
    else:
        assert proc.returncode != 0 and error in err, (proc.returncode, err)
    return out


def bar_csv(item):
    provider, symbol, feed, adjustment, _, _, _, label, *values = item
    fixed = [f'{v // 100_000_000}.{v % 100_000_000:08d}' for v in values]
    return ','.join([symbol, label, *fixed, provider, feed, adjustment])


def oracle(doc, raw_calendar, targets, rows):
    sessions = doc['sessions']
    fields = ['market-replay-v1', doc['from_date'], doc['from_date'], doc['through_date'],
              doc['through_date'] + 'T23:59:59Z', 'allow-missing', doc['calendar_id'], doc['timezone'],
              doc['from_date'], doc['through_date'], hashlib.sha256(raw_calendar).hexdigest(), str(len(sessions))]
    fields += [s[f] for s in sessions for f in ('date', 'label_utc', 'eligible_utc')]
    fields += [str(len(targets)), *(part for key in sorted(targets) for part in key)]
    fields.append(str(len(sessions)))
    by_key_label = {r[:8]: r for r in rows}
    output = []
    for seq, s in enumerate(sessions, 1):
        output.append(f"release {seq} {s['eligible_utc']}")
        for key in sorted(targets):
            r = by_key_label.get((*key, s['label_utc']))
            fields.append('' if r is None else bar_csv(r))
            if r is not None:
                output.append(f'{key[5]} {key[6]} {bar_csv(r)}')
    digest = hashlib.sha256(''.join(f'{len(f)}:{f}' for f in fields).encode('ascii')).hexdigest()
    return '\n'.join(['digest ' + digest, *output, ''])


def qualify(root):
    cal = root / 'calendar.json'
    doc = schedule(cal, [dt.date(2000, 1, n) for n in (1, 3, 4)])
    labels = [s['label_utc'] for s in doc['sessions']]
    a, b = keys(2)
    b_later = (*b[:6], '2024-02-01')
    a_cad = (*a[:5], 'CAD', a[6])
    a_split = ('alpaca', a[1], 'iex', 'split', *a[4:])
    selected = [a, b_later, a_cad, a_split]
    rows = [row(k, label, n + offset) for offset, k in enumerate(selected, 1)
            for n, label in enumerate(labels, 1)]
    # These adjacent ticks near the upper bound would collapse in binary64.
    top = 999_999_999_999_999_999
    rows[0] = (*rows[0][:8], top - 1, top, top - 2, top, top)
    # Distractors differ from selected keys in symbol, feed, adjustment,
    # timeframe, currency, asof, and the provider/feed pair.
    distractors = [b, (*a[:4], '1Min', *a[5:]), (*a[:5], 'EUR', a[6]),
                   (*a[:3], 'dividend', *a[4:]), (*a_split[:2], 'sip', *a_split[3:]),
                   ('alpaca', a[1], 'sip', *a[3:]), (*a[:1], 'OTHER', *a[2:])]
    all_rows = rows + [row(k, labels[0], 40) for k in distractors]
    first = make_db(root / 'first.db', all_rows)
    second = make_db(root / 'second.db', reversed(all_rows))
    other = root / 'copy'
    other.mkdir(mode=0o700)
    copied = Path(shutil.copy2(first, other / 'copied.db'))
    expected = oracle(doc, cal.read_bytes(), selected, rows)
    for database, mode in ((first, 'small'), (second, 'small'), (copied, 'slow')):
        before = database.read_bytes()
        assert probe(database, cal, mode, check=True).stdout == expected
        assert database.read_bytes() == before and not Path(str(database) + '-journal').exists()
    with audited(first, cal, 'small', shifted_clock=True) as (proc, events, _):
        receive(events, b'C')
        assert completed(proc) == expected
    changed_cal = root / 'changed.json'
    changed_cal.write_bytes(cal.read_bytes() + b'\n')
    changed_cal.chmod(0o600)
    altered = probe(first, changed_cal, 'small', check=True).stdout
    assert altered == oracle(doc, changed_cal.read_bytes(), selected, rows)
    assert altered.splitlines()[0] != expected.splitlines()[0]
    assert altered.splitlines()[1:] == expected.splitlines()[1:]

    # The first statement has finished. A separate compatible writer can
    # modify its own transaction, but cannot commit between the two reads.
    new_bar = row(b, labels[0], 9)
    before_rows = [row(a, labels[0], 1)]
    concurrent = make_db(root / 'concurrent.db', before_rows)
    with audited(concurrent, cal, 'pause', between=True) as (proc, events, gate):
        receive(events, b'H')
        with closing(sqlite3.connect(concurrent, timeout=0.05)) as writer:
            writer.execute('BEGIN IMMEDIATE')
            writer.execute(INSERT, new_bar)
            try:
                writer.commit()
                raise AssertionError('writer committed between selected-series reads')
            except sqlite3.OperationalError as exc:
                assert exc.sqlite_errorcode == sqlite3.SQLITE_BUSY
                writer.rollback()
            os.write(gate, b'G')
            receive(events, b'C')
            assert select.select([proc.stdout], [], [], 10)[0]
            assert proc.stdout.readline() == 'captured\n'
            # Capture has returned; the still-running process has no DB handle
            # and a commit before the first advance cannot change the snapshot.
            writer.execute('BEGIN EXCLUSIVE')
            writer.execute(INSERT, new_bar)
            writer.commit()
            assert proc.stdin is not None
            proc.stdin.write('go\n')
            proc.stdin.flush()
            assert completed(proc) == oracle(doc, cal.read_bytes(), [a, b], before_rows)
    assert probe(concurrent, cal, 'normal', check=True).stdout == oracle(
        doc, cal.read_bytes(), [a, b], before_rows + [new_bar])

    for mode, extra, error in (
        ('normal', row(b, '2000-01-02T05:00:00Z', 2), 'INVALID_OBSERVATION'),
        ('normal', row(b, '2000-01-03T05:00:99Z', 2), 'INVALID_DATABASE'),
        ('overflow', row(a, labels[1], 2), 'LIMIT_EXCEEDED'),
    ):
        failed = make_db(root / (error + '.db'), [*before_rows, extra])
        before = failed.read_bytes()
        with audited(failed, cal, mode) as (proc, events, _):
            receive(events, b'C')
            completed(proc, error)
        assert failed.read_bytes() == before
        with closing(sqlite3.connect(failed, timeout=0)) as writer:
            writer.execute('BEGIN EXCLUSIVE')
            writer.rollback()

    with closing(sqlite3.connect(concurrent)) as writer:
        writer.execute('BEGIN EXCLUSIVE')
        busy = probe(concurrent, cal, 'normal')
        assert busy.returncode != 0 and 'MARKET.STORAGE.BUSY' in busy.stderr, busy.stderr
        writer.rollback()
    print('SQLite replay tests passed')


def benchmark(root):
    start, stop = dt.date(2000, 1, 1), dt.date(2010, 1, 1)
    ten_years = [start + dt.timedelta(days=n) for n in range((stop - start).days)
                 if (start + dt.timedelta(days=n)).weekday() < 5]
    for count, days in [(10, ten_years), (32, [start + dt.timedelta(days=n) for n in range(4096)])]:
        work = root / str(count)
        work.mkdir(mode=0o700)
        cal = work / 'calendar.json'
        doc = schedule(cal, days)
        db = make_db(work / 'bench.db', (row(k, s['label_utc'], n)
                     for k in keys(count) for n, s in enumerate(doc['sessions'], 1)))
        print(f'{count} series × {len(days)} sessions = {count * len(days)} observations', flush=True)
        # Per-child peak, separate from fixture generation and other workloads.
        result = subprocess.Popen([PROBE.parent / 'replay-opt' / PROBE.name, db, cal, 'bench', str(count)])
        _, status, usage = os.wait4(result.pid, 0)
        result.returncode = os.waitstatus_to_exitcode(status)
        assert result.returncode == 0
        print(f'process peak RSS: {usage.ru_maxrss} KiB', flush=True)


if __name__ == '__main__':
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='market-replay-') as work:
        if sys.argv[1:] == ['--benchmark']:
            benchmark(Path(work))
        else:
            qualify(Path(work))