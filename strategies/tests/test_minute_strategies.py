# SPDX-License-Identifier: Apache-2.0
"""Independent decision evidence from synthetic source rows; Linux streaming benchmark."""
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
import test_minute_replay as data

# Reuse only fixture transport, SQLite schema setup and the connection audit.
sql = data.sql
sql.PROBE = ROOT / 'build/bin/minute_strategy_probe'
sql.AUDIT = ROOT / 'build/obj/minute_probe/audit.so'
MIN = dt.timedelta(minutes=1)
DAY = dt.timedelta(days=1)
START = data.START
UNIT = 100_000_000
LONG = '1.25000001'
FLAT = '0.00000000'


def row(key, t, price):
    x = price * UNIT
    return (*key, data.stamp(t), x, x, x, x, UNIT)


def oracle(spans, request, keys, rows):
    first, evaluation, last, delay = request[:4]
    table = {r[:8]: r for r in rows}
    # For two observations the sign of close - mean is exactly the sign
    # of the first difference. No indicator model or floating-point math.
    previous = {}
    output = ['admitted']
    seq = 0
    for ordinal, (opening, length) in enumerate(spans, 1):
        for offset in range(length):
            t = opening + offset * MIN
            label = data.stamp(t)
            if not first <= label <= last:
                continue
            seq += 1
            phase = 'WARM_UP' if label < evaluation else 'EVALUATION'
            fields = [seq, opening.date(), ordinal, label,
                      data.stamp(t + dt.timedelta(seconds=60 + delay)), phase]
            meta = ' '.join(map(str, fields))
            output.append('C ' + meta)
            targets = []
            for key in sorted(keys):
                bar = table.get((*key, label))
                output.append('K ' + ' '.join(key) + ' ' + (sql.bar_csv(bar) if bar else '-'))
                if bar:
                    close = bar[11]
                    old = previous.get(key, close)
                    if old != close:
                        targets.append((*key, LONG if close > old else FLAT))
                    previous[key] = close
            if phase == 'EVALUATION':
                output.append(f'D {meta} {len(targets)}')
                output.extend('T ' + ' '.join(item) for item in targets)
                values = ['market-decisions-minute-v1', *fields, len(targets),
                          *(field for item in targets for field in item)]
                output.append('B ' + ''.join(f'{len(s)}:{s}' for s in map(str, values)))
    return output


def compare(f, spans, request, keys, rows, page=8):
    f.load(data.calendar(spans), request, keys, rows, data.LIMITS[:-1] + [page])
    expected = oracle(spans, request, keys, rows)
    memory = f.run('memory')
    # The audit rejects a second open, preparation without the sole reader,
    # and close with live statements. Even the shifted clock must match.
    with sql.audited(f.db, f.path, 'db', shifted_clock=True) as (proc, events, _):
        sql.receive(events, b'C')
        proc.stdin.write('run\n')
        proc.stdin.flush()
        storage = sql.completed(proc).splitlines()
    for name, actual in [('memory', memory), ('db', storage)]:
        if actual != expected:
            mismatch = next(((a, b) for a, b in zip(actual, expected) if a != b), 'length')
            raise AssertionError((name, spans, request, mismatch, len(actual), len(expected)))
    return [line[2:] for line in memory if line.startswith('B ')]


def golden(f):
    a, b = data.key('A'), data.key('B')
    spans = [(START, 10)]
    request = data.scope(START, START + 3 * MIN, START + 6 * MIN, 120)

    def run(final=22, outside=100):
        rows = [row(k, START + i * MIN, p) for k, prices in
                [(a, [10, None, 12, 14, None, 14, 12]),
                 (b, [20, None, 18, 16, None, None, final, outside])]
                for i, p in enumerate(prices) if p is not None]
        return compare(f, spans, request, [b, a], rows, 2)

    baseline = run()
    assert len(baseline) == 4 and run(outside=7) == baseline
    variant = run(final=14)
    assert variant[:-1] == baseline[:-1] and baseline[-1].endswith(LONG)
    assert variant[-1] == baseline[-1][:-len(LONG)] + FLAT
    trace = ''.join(baseline).encode('ascii')
    digest = hashlib.sha256(trace).hexdigest()
    print('golden', len(trace), digest, flush=True)
    assert trace == Path(__file__).with_name('minute_decisions.golden').read_bytes()
    assert digest == '9259c5c3e24136b64cc07c68aa1aa4c1a46052274d9a2ca56325feef3cf7ad42'


def generated(f):
    rng = random.Random(3003)
    keys = [data.key('A'), data.key('A', '2024-01-01'), data.key('AA'),
            ('synthetic', 'A', 'synthetic', 'split', '1Min', 'CAD', data.DAY)]
    aggregate = hashlib.sha256()
    batches = 0
    for case in range(1000):
        start = START + DAY * case
        n = rng.randint(2, 7)
        # Adjacent spans or lunch gap, then an interval crossing midnight
        # and a shorter next session; keep trading day distinct from UTC date.
        spans = [(start, n), (start + (n + (0 if case % 2 else 60)) * MIN, rng.randint(2, 6)),
                 (start.replace(hour=23, minute=59), 3), (start + DAY, rng.randint(1, 3))]
        labels = [t + j * MIN for t, size in spans for j in range(size)]
        left = rng.randrange(n + 1)
        right = rng.randrange(len(labels) - 3, len(labels))
        boundary = rng.choice([left, right, rng.randint(left, right)])
        req = data.scope(labels[left], labels[boundary], labels[right], rng.choice([0, 1, 59, 120, 3601, 604800]))
        rng.shuffle(keys)
        density = [0, 0.2, 0.7, 1][case % 4]
        rows = [row(k, t, rng.randrange(1, 10)) for k in keys for t in labels if rng.random() < density]
        page = rng.choice([1, 2, 8])
        images = compare(f, spans, req, keys, rows, page)
        batches += len(images)
        aggregate.update(''.join(images).encode('ascii'))
        if case % 10 == 3:
            # A dense future point is replaced, not added to a missing slot.
            changed = [row(keys[0], labels[right], 99) if r[:8] == (*keys[0], req[2]) else r for r in rows]
            after = compare(f, spans, req, keys, changed, page)
            assert after[:-1] == images[:-1]
    print('1000 cases,', batches, 'evaluation batches + 100 perturbations and 3 golden cases per backend;',
          'zero discrepancies; aggregate', aggregate.hexdigest())


def benchmark(f):
    print('minutes keys stride mode seconds releases/s slots/s intentions/s peak_KiB')
    probe = ROOT / 'build/bin/minute-opt/minute_strategy_probe'
    for n, width in [(390, 1), (1950, 1), (9750, 1), (100000, 1), (100000, 10)]:
        doc = data.workload(n)
        labels = [t for _, _, t in data.schedule(doc)]
        keys = [data.key(f'S{i}') for i in range(width)]
        for stride in ([1, 20] if n == 100000 else [1]):
            # Every ready sample differs from its predecessor, including gaps.
            rows = (row(k, t, 10 + (i % 2)) for k in keys for i, t in enumerate(labels[::stride]))
            f.load(doc, data.scope(START, START, labels[-1], 120), keys, rows, memory=False)
            output = subprocess.check_output([probe, f.db, f.path, 'bench'], timeout=300, text=True)
            for line in output.splitlines():
                mode, seconds, *stats = line.split()
                elapsed = float(seconds)
                if mode == 'ADMIT':
                    print(n, width, stride, mode, seconds, '- - -', stats[0])
                else:
                    calls, count, size, peak = map(int, stats)
                    assert calls == n and (size > 0) == (mode == 'ENCODE')
                    assert count == (width * (len(labels[::stride]) - 1) if mode in ('DECIDE', 'ENCODE') else 0)
                    print(n, width, stride, mode, seconds, round(n / elapsed), round(n * width / elapsed),
                          round(count / elapsed) if count else '-', peak, flush=True)


if __name__ == '__main__':
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='strategy-minute-') as directory:
        fixture = data.Fixture(Path(directory))
        if sys.argv[1:] == ['--benchmark']:
            benchmark(fixture)
        else:
            golden(fixture)
            generated(fixture)
