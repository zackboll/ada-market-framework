# SPDX-License-Identifier: Apache-2.0
"""Independent exhaustive eligible-history selection and chronological wire oracle."""
import datetime as dt
import hashlib
import os
from pathlib import Path
import random
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'replay/tests/sqlite'))
import test_minute_replay as replay

sql = replay.sql
sql.PROBE = ROOT / 'build/bin/minute_execution_probe'
sql.AUDIT = ROOT / 'build/obj/execution_probe/audit.so'
START, MIN, DAY = replay.START, replay.MINUTE, dt.timedelta(days=1)
UNIT, MAX = 10**8, 10**18 - 1
GOLDEN = Path(__file__).with_name('minute_execution.golden')


def decimal(x):
    return f'{x // UNIT}.{x % UNIT:08d}'


def bar(key, t, price, extra=0):
    return (*key, replay.stamp(t), price, price + extra, price, price + extra, UNIT + extra)


def oracle(doc, req, keys, rows, script, ceiling):
    digest = replay.oracle(doc, req, keys, rows)[0]
    keys = sorted(keys)
    source = {r[:8]: r for r in rows}
    times = [(i, d, t) for i, d, t in replay.schedule(doc) if req[0] <= replay.stamp(t) <= req[2]]
    fields = ['market-backtest-minute-v1', digest, 'next-eligible-minute-open', 1, decimal(ceiling), len(keys)]
    for k in keys:
        fields.extend([*k, decimal(0)])
    fields.append(len(times))
    callbacks, decisions, events = [], [], []
    chunks = {}
    history = {k: [] for k in keys}
    warm = 0
    for seq, (ordinal, day, t) in enumerate(times, 1):
        release = t + dt.timedelta(seconds=60 + req[3])
        label, available = map(replay.stamp, (t, release))
        stage = 'WARM_UP' if label < req[1] else 'EVALUATION'
        warm += stage == 'WARM_UP'
        meta = f'{seq} {day} {ordinal} {label} {available} {stage}'
        callbacks.append('C ' + meta)
        decisions.append('M ' + meta)
        chunk = ['release', seq, available, stage]
        for slot, k in enumerate(keys, 1):
            row = source.get((*k, label))
            callbacks.append('K ' + ' '.join(k) + ' ' + (sql.bar_csv(row) if row else '-'))
            value = script.get((seq, slot))
            if value is not None:
                assert row and stage == 'EVALUATION' and 0 <= value <= ceiling
                history[k].append((release, seq, label, available, value))
                decisions.append(f'D {seq} {slot} {decimal(value)}')
            if stage == 'EVALUATION':
                chunk.append('' if value is None else decimal(value))
        chunks[release, 1] = chunk

    def origin(x):
        return [*x[1:4], decimal(x[-1])] if x else [0]

    balances = dict.fromkeys(keys, 0)
    for seq, (ordinal, day, t) in enumerate(times, 1):
        label = replay.stamp(t)
        chunk = ['opening', seq, day, ordinal, label]
        for slot, k in enumerate(keys, 1):
            newest = max((x for x in history[k] if x[0] < t), default=None)
            before = balances[k]
            pending = newest if newest and newest[-1] != before else None
            row = source.get((*k, label))
            if not row:
                event = ['missing', slot, *origin(pending)]
            elif pending:
                after = pending[-1]
                event = ['fill', slot, *origin(pending), 'buy' if after > before else 'sell',
                         decimal(abs(after - before)), decimal(row[8]), decimal(before), decimal(after)]
                balances[k] = after
            else:
                continue
            chunk.extend(event)
            events.append((seq, *event))
        chunks[t, 0] = chunk
    for key in sorted(chunks):
        fields.extend(chunks[key])
    fields.extend(['final', warm, len(times) - warm])
    for k in keys:
        latest = max(history[k], default=None)
        fields.extend([decimal(balances[k]), *origin(latest),
                       *origin(latest if latest and latest[-1] != balances[k] else None)])
    trace = ''.join(f'{len(v)}:{v}' for v in map(str, fields))
    return trace, callbacks, decisions, events


def compare(f, spans, req, keys, rows, script, ceiling=MAX, forward=False, slow=False, page=8):
    doc = replay.calendar(spans)
    trace, callbacks, decisions, events = oracle(doc, req, keys, rows, script, ceiling)
    digest = hashlib.sha256(trace.encode('ascii')).hexdigest()
    expected = ['admitted', *callbacks, trace, digest, *decisions]
    f.load(doc, req, keys, rows, replay.LIMITS[:-1] + [page])
    n = len(callbacks) // (len(keys) + 1)
    with f.path.open('a') as out:
        print(decimal(ceiling), int(forward), int(slow), n, sep='\n', file=out)
        for i in range(1, n + 1):
            for j in range(1, len(keys) + 1):
                print(decimal(script[i, j]) if (i, j) in script else '-1.0', file=out)
    memory = f.run('memory')
    with sql.audited(f.db, f.path, 'db', shifted_clock=True) as (proc, changes, _):
        sql.receive(changes, b'C')  # No live statements; subsequent opens/prepares abort.
        proc.stdin.write('run\n')
        proc.stdin.flush()
        storage = sql.completed(proc).splitlines()
    for backend, actual in [('memory', memory), ('db', storage)]:
        if actual != expected:
            for a, b in zip(actual, expected):
                if a != b:
                    pos = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                    raise AssertionError((backend, req, pos, a[pos:pos+130], b[pos:pos+130]))
            raise AssertionError((backend, len(actual), len(expected)))
    # Every returned record and trace has been checked against both probes.
    return trace, callbacks, decisions, events


def hand(f):
    a, b = replay.key('A'), replay.key('B')
    keys = [b, a]
    spans = [(START, 10)]
    req = replay.scope(START, START + MIN, START + 9 * MIN, 120)
    script = {(2, 1): 2*UNIT+1, (2, 2): UNIT, (3, 1): 5*UNIT, (3, 2): 0, (4, 1): 5*UNIT,
              (4, 2): 3*UNIT, (5, 1): 0, (7, 2): 0, (10, 1): 125000001}
    rows = [bar(k, START + i*MIN, (price+i)*UNIT + (12345678 if i == 5 else 0))
            for k, price, gap in [(a, 100, 8), (b, 200, 5)] for i in range(10) if i != gap]
    args = (f, spans, req, keys, rows, script, 10*UNIT)
    trace, callbacks, decisions, events = compare(*args)
    assert [(e[0], e[1], e[2], e[3]) for e in events] == [
        (6, 'fill', 1, 2), (6, 'missing', 2, 2), (7, 'fill', 1, 3),
        (8, 'fill', 2, 4), (9, 'missing', 1, 5), (10, 'fill', 1, 5)]
    raw = trace.encode('ascii')
    print('golden', len(raw), hashlib.sha256(raw).hexdigest(), flush=True)
    assert hashlib.sha256(raw).hexdigest() == "cd1233c0474ac4b9e1e315850f3e59655c0e744fd7b5c4d918ed490bc4f567c9"
    assert raw == GOLDEN.read_bytes()
    assert compare(*args, forward=True)[0] == compare(*args, slow=True)[0] == trace
    assert compare(f, spans, req, keys[::-1], rows, script, 10*UNIT)[0] == trace
    changed = [bar(r[:7], dt.datetime.fromisoformat(r[7]), r[8], 9) for r in rows]
    assert compare(f, spans, req, keys, changed, script)[2:] == (decisions, events)
    changed = rows.copy()
    changed[8] = bar(a, START + 9*MIN, 111*UNIT)
    _, cb, ds, es = compare(f, spans, req, keys, changed, script)
    assert cb[:-3] == callbacks[:-3] and ds == decisions and es[:-1] == events[:-1]
    assert es[-1][-3] == '111.00000000'
    _, _, later, unchanged = compare(f, spans, req, keys, rows, {**script, (10, 1): 0})
    assert unchanged == events and later[:-1] == decisions[:-1] and later[-1] != decisions[-1]
    assert compare(f, spans, req, keys, rows+[bar(a, START+10*MIN, UNIT)], script, 10*UNIT)[0] == trace


def temporal(f):
    a, b = replay.key('A'), replay.key('B')
    dense = [bar(k, START+i*MIN, UNIT+i, 1) for k in [a, b] for i in range(9)]
    for lag, earliest in [(0, 3), (1, 3), (59, 3), (60, 4), (61, 4), (119, 4), (120, 5),
                          (14400, None), (604800, None)]:
        req = replay.scope(START, START, START+8*MIN, lag)
        events = compare(f, [(START, 9)], req, [a, b], dense, {(1, 1): MAX, (1, 2): 1})[3]
        assert [e[0] for e in events] == ([earliest]*2 if earliest else [])
    compare(f, [(START, 1)], replay.scope(START, START, START, 0), [a], [], {})
    compare(f, [(START, 1)], replay.scope(START, START, START, 0), [a], dense[:1], {(1, 1): MAX})
    # Clipped leap eve, cross-midnight carry, early Friday close, Monday.
    eve = START.replace(month=2, day=28, hour=23, minute=56)
    friday = START.replace(month=3, day=1)
    spans = [(eve, 6), (friday, 3), (friday+3*DAY, 4)]
    labels = [t for _, _, t in replay.schedule(replay.calendar(spans))]
    rows = [bar(a, t, UNIT+1) for t in labels if t not in (labels[4], labels[5])]
    req = replay.scope(labels[1], labels[1], labels[-2], 0)
    es = compare(f, spans, req, [a], rows, {(2, 1): 1, (7, 1): 0})[3]
    assert [(e[0], e[3]) for e in es] == [(4, 2), (5, 2), (6, 2), (9, 7)]
    # At 5 the liquidation is pending. At 6 it has been cancelled.
    # A new target equal to the holding cancels the sale before 6.
    rows = [dense[i] for i in [0, 1, 2, 3, 6, 7, 8]]
    req = replay.scope(START, START, START+8*MIN, 0)
    es = compare(f, [(START, 3), (START+3*MIN, 6)], req, [a], rows,
                 {(1, 1): MAX, (3, 1): 0, (4, 1): MAX})[3]
    assert [(e[0], e[3]) for e in es] == [(3, 1), (5, 3), (6, 0)]
    # Multiple decisions released in a lunch break; newest replaces both
    # earlier proposals before the first eligible (missing) label.
    spans = [(START, 3), (START+90*MIN, 3), (START+3*DAY, 2)]
    req = replay.scope(START, START, START+3*DAY+MIN, 120)
    rows = [bar(a, t, UNIT) for i, (_, _, t) in enumerate(replay.schedule(replay.calendar(spans))) if i not in (3, 4)]
    es = compare(f, spans, req, [a], rows, {(1, 1): 1, (2, 1): 0, (3, 1): 2, (6, 1): 0})[3]
    assert [(e[0], e[3]) for e in es] == [(4, 3), (5, 3), (6, 3), (7, 6)]


def generated(f):
    rng = random.Random(4004)
    aggregate = hashlib.sha256()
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
                    rows.append(bar(k, t, rng.randrange(1, MAX-10), rng.randrange(10)))
                    if lo+warm <= i <= hi and rng.randrange(4):
                        script[i-lo+1, slot] = rng.choice([0, 0, 1, UNIT, MAX, rng.randrange(MAX)])
        rng.shuffle(keys)
        trace, _, _, events = compare(f, spans, req, keys, rows, script, page=rng.choice([1, 4, 16]))
        aggregate.update(trace.encode('ascii'))
        counts[0] += hi-lo+1
        counts[1] += len(script)
        counts[2] += len(events)
        counts[3] += sum(e[1] == 'fill' for e in events)
    assert aggregate.hexdigest() == '794995f6da074b0c866bc590451628ffa1cc14eeb08da054b5791223d81bf4d1'
    print('2000 per backend: releases targets events fills', *counts, 'aggregate', aggregate.hexdigest())


def boundaries(f):
    for n, width in [(100001, 1), (100000, 11), (1, 33), (31250, 32), (100000, 10)]:
        doc = replay.workload(n)
        end = list(replay.schedule(doc))[-1][2]
        f.load(doc, replay.scope(START, START, end, 0), [replay.key('S'+str(i)) for i in range(width)], [])
        with f.path.open('a') as out:
            print('0.0\n0\n0', file=out)
        p = subprocess.run([sql.PROBE, f.db, f.path, 'bench'], capture_output=True, text=True, timeout=180)
        if width > 32 or n > 100000 or width*n > 1000000:
            assert p.returncode and 'LIMIT_EXCEEDED' in p.stderr, p.stderr
        else:
            assert p.returncode == 0 and int(p.stdout.split()[5]) == 0, p.stderr
    print('exact and oversized geometries passed')


def benchmark(f):
    probe = ROOT / 'build/bin/execution-opt/minute_execution_probe'
    print('minutes keys stride lag admit runner init full encode fills bytes peak_KiB targets rel/s slots/s fills/s overhead_s arrays_B')
    for n, width in [(390, 1), (1950, 1), (9750, 1), (100000, 1), (100000, 10), (31250, 32)]:
        doc = replay.workload(n)
        labels = [t for _, _, t in replay.schedule(doc)]
        keys = [replay.key('S'+str(i)) for i in range(width)]
        for stride in ([1, 20] if n == 100000 else [1]):
            lag = 604800 if stride > 1 else 120
            rows = (bar(k, t, UNIT+1) for k in keys for t in labels[::stride])
            f.load(doc, replay.scope(START, START, labels[-1], lag), keys, rows, memory=False)
            with f.path.open('a') as out:
                print('0.0' if n == 390 else '1.0', 0, 0, sep='\n', file=out)
            stats = subprocess.check_output([probe, f.db, f.path, 'bench'], text=True, timeout=480).split()
            full, fills = float(stats[3]), int(stats[5])
            assert int(stats[8]) == len(labels[::stride])*width and (fills > 0) == (n != 390)
            print(n, width, stride, lag, *stats, round(n/full), round(n*width/full), round(fills/full),
                  round(full-float(stats[1]), 6), n*(72+40*width)+160*width, flush=True)


if __name__ == '__main__':
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='backtest-minute-') as directory:
        fixture = replay.Fixture(Path(directory))
        if sys.argv[1:] == ['--benchmark']:
            benchmark(fixture)
        else:
            hand(fixture)
            temporal(fixture)
            generated(fixture)
            boundaries(fixture)
