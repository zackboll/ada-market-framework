# SPDX-License-Identifier: Apache-2.0
"""Independent VALIDATION-016 model. Parent IDs are opaque, never the new IDs.

Generate the expected rows before running the child. Decode bounded JSON arrays
against the expected shape; neither loop bounds nor denominators come from Ada.
"""
from collections import Counter
from datetime import datetime, timedelta
from decimal import Decimal, getcontext
from fractions import Fraction as F
from hashlib import sha256
from itertools import groupby, accumulate
import json
import random
import re
import subprocess
import sys

getcontext().prec = 70
UNIT = 10**8
BASE = 100 * UNIT
LABELS = ('UNKNOWN', 'RISING_LOW', 'RISING_HIGH', 'SIDEWAYS_LOW', 'SIDEWAYS_HIGH', 'FALLING_LOW', 'FALLING_HIGH')
WHY = ('READY', 'INSUFFICIENT_HISTORY', 'MISSING_BAR', 'NOT_RELEASED')


def cases():
    rng = random.Random(160016)
    for pattern in ([64, 64, 72, 63], [64, 64, 56, 63], [64]*4, [64, 65, 66, 67],
                    [64, 64, 64, 71], [64, 64, 64, 73], [64, 64, 64, 57], [64, 64, 64, 55]):
        # Equal peaks, equal troughs, exact recovery, second equal loss left open.
        yield (0, 1, 1250, 3, 1250, 1, 0, 0), [
            (5, a*10**6, 10**7, r*10**6) for a, r in zip([10, 11, 11, 9, 9, 11, 10, 9], pattern+[0, 66, 64, 64])]
    for i in range(240):
        n = 2 + i % 7
        policy = (rng.choice([0, 1, 30, 59]), rng.randint(1, 4), rng.choice([20, 100, 500, 1250]),
                  rng.randint(2, 4), rng.choice([100, 1250, 5000, 15000]), rng.choice([1, 4, 252]),
                  rng.choice([0, 1, UNIT]), rng.choice([0, 100]))
        yield policy, [(rng.randint(5, 8), rng.choice([0, 10**7, rng.randint(1, 25*10**6)]),
                        rng.choice([0, 10**7, rng.randint(1, 20*10**6)]),
                        rng.choice([0] + [rng.randint(40, 90)*10**6 for _ in range(8)])) for _ in range(n)]


def frame(*fields):
    return sha256(b''.join(str(len(x)).encode() + b':' + x.encode('ascii') for x in fields)).hexdigest()


def img(x):
    return f'{x: d}'


def usd(x):
    return f'{x // UNIT}.{x % UNIT:08}'


def dec(x):
    return Decimal(x.numerator) / Decimal(x.denominator)


def deviation(xs, scale=1):
    avg = sum(xs) / len(xs)
    return dec(sum((x - avg)**2 for x in xs) * scale / (len(xs)-1)).sqrt()


def distribution(xs):
    return [len(xs), sum(x > 0 for x in xs), sum(x < 0 for x in xs), xs.count(0),
            *([sum(xs)/len(xs), max(xs), min(xs)] if xs else ['NA']*3),
            deviation(xs) if len(xs) > 1 else 'NA']


def calendar(tape, lag):
    seq = 0
    groups = []
    for d, (length, *_) in enumerate(tape, 1):
        groups.append([])
        for m in range(length):
            seq += 1
            t = datetime(2024, 1, d, 14, 30+m)
            groups[-1].append([seq, str(t.date()), t.isoformat()+'Z', (t+timedelta(seconds=60+lag)).isoformat()+'Z'])
    return groups


def decisions(policy, tape, groups):
    _, trend, band, window, threshold, scale, *_ = policy
    prices = [row[3]*100 for row in tape]
    for i, day in enumerate(groups[1:], 1):
        def reading(n, sigma):
            if i <= n:
                return [WHY[1], 'NA', None, None]
            coords = [groups[i-n-1][-1], groups[i-1][-1]]
            xs = prices[i-n-1:i]
            if any(g[-1][3] >= day[0][2] for g in groups[i-n-1:i]):
                return [WHY[3], 'NA', *coords]
            if not all(xs):
                return [WHY[2], 'NA', *coords]
            value = (deviation([F(b-a, a) for a, b in zip(xs, xs[1:])], scale)
                     if sigma else F(xs[-1]-xs[0], xs[0]))
            return [WHY[0], value, *coords]
        a, b = reading(trend, False), reading(window, True)
        move = ('UNCLASSIFIED' if a[1] == 'NA' else 'RISING' if a[1]*10000 >= band
                else 'FALLING' if a[1]*10000 <= -band else 'SIDEWAYS')
        risk = 'UNMEASURED' if b[1] == 'NA' else 'HIGH' if b[1]*10000 >= threshold else 'LOW'
        label = 'UNKNOWN' if 'NA' in (a[1], b[1]) else move+'_'+risk
        yield [i, day[0], day[-1], a, b, move, risk, label]


def coverage(labels, label):
    indexes = [i for i, x in enumerate(labels, 1) if x == label]
    runs = [len(list(g)) for x, g in groupby(labels) if x == label]
    edges = Counter(b for a, b in zip(labels, labels[1:]) if a == label)
    return [len(indexes), len(runs), max(runs, default=0), min(indexes, default=0), max(indexes, default=0),
            F(len(indexes), len(labels)), F(len(indexes), len(runs)) if runs else 'NA'] + [
                edges[x] for x in LABELS]


def episodes(rows, wealth):
    # Partition maximal strict-underwater runs using prefix maxima, then
    # select the first maximum and minimum by searching the original path.
    peaks = list(accumulate(wealth, max))
    def point(i):
        row = rows[max(0, i-1)]
        return [i, row[1][1], row[2][3] if i else row[1][2], row[-1], wealth[i]]
    for under, group in groupby(range(len(wealth)), lambda i: wealth[i] < peaks[i]):
        if under:
            indexes = list(group)
            p = wealth.index(peaks[indexes[0]])
            t = min(indexes, key=wealth.__getitem__)
            r = indexes[-1]+1
            loss = wealth[p]-wealth[t]
            counts = Counter(row[-1] for row in rows[indexes[0]-1:t])
            yield [point(p), point(t), point(r) if r < len(wealth) else None, loss,
                   F(loss, wealth[p]), len(indexes), *(counts[x] for x in LABELS)]


def finance(policy, tape, rows, paired, calendar_id, parent, origin):
    # At 0..59 seconds lag both purchases fill at :32 for $10. All minutes
    # before the endpoint are $10. No subsequent targets or liquidation.
    fee, slip = policy[-2:]
    slippage = 10*UNIT*slip//10000
    strategy, passive = [BASE], [BASE]
    assignments, changes = [], []
    source = ['market-bootstrap-source-v1', parent, origin, rows[0][1][2], img(250), 'ALLOW_STALE',
              str(paired).upper(), img(len(rows)), usd(BASE), usd(BASE if paired else 0)]
    evidence = []
    for row, (_, a, b, _) in zip(rows, tape[1:]):
        x, y = [(v or 10**7)*100 - 10*UNIT - slippage for v in (a, b)]
        strategy.append(BASE+x+2*y-2*fee)
        passive.append(BASE+x-fee)
        i, first, last = row[:3]
        lo, hi = first[0]-tape[0][0], last[0]-tape[0][0]
        held, flat = int(not a)+int(not b), int(not b) if paired else 0
        def mark(path, stale, carried):
            return [*path[-2:], F(path[-1]-path[-2], path[-2]), stale, carried]
        costs = [0, 2*fee, 3*slippage] if i == 1 else [0]*3
        assignments.append([row[-1], lo, hi, mark(strategy, held, 0),
                            mark(passive, int(not a), flat) if paired else costs])
        changes.append([strategy[-1]-strategy[-2], *(costs if not paired else [0]*3),
                        passive[-1]-passive[-2] if paired else 0])
        source.extend([img(i), img(hi), last[1], last[3], usd(strategy[-1]), img(held)])
        evidence.extend([img(0), img(flat)])
        if paired:
            source.extend([usd(passive[-1]), img(int(not a))])
        else:
            evidence.extend(map(img, costs))
    buckets = []
    for label in LABELS:
        selected = [i for i, x in enumerate(assignments) if x[0] == label]
        s = [assignments[i][3] for i in selected]
        b = [assignments[i][4] for i in selected] if paired else []
        gains = [sum(changes[i][j] for i in selected) for j in range(5)]
        u, v = [[x[2] for x in side] for side in (s, b)]
        exact = [len(s), 0, sum(x[3] for x in s), sum(x[3] for x in b), *gains,
                 gains[0]-gains[4] if paired else 0]
        evidence.extend(map(img, exact))
        buckets.append([*exact, 0, sum(x[4] for x in b), distribution(u), distribution(u if paired else []),
                        distribution(v), distribution([a-b for a, b in zip(u, v)])])
    dd = list(episodes(rows, strategy))
    worst = max(range(len(dd)), key=lambda i: dd[i][4], default=-1)+1
    sid = frame(*source)
    rid = frame('market-minute-regime-attribution-v1', calendar_id, sid, parent, *evidence)
    return [[parent, origin, sid, rid, len(rows), strategy[-1]-BASE, passive[-1]-BASE if paired else 0,
             worst, len(dd)], *assignments, *buckets, *dd]


def expected(index, case, opaque):
    policy, tape = case
    groups = calendar(tape, policy[0])
    rows = list(decisions(policy, tape, groups))
    labels = [r[-1] for r in rows]
    clock = frame('market-minute-regime-clock-v1', *(v for g in groups[1:] for t in g for v in t[1:]))
    fields = [s for r in rows for s in (r[3][0], r[4][0], *r[5:])]
    cid = frame('market-regimes-minute-prior-open-v1', opaque[0], img(2), img(groups[1][0][0]),
                img(groups[-1][-1][0]), 'LAST_REPRESENTED', clock, *map(img, policy[1:6]), *fields)
    why = [sum(r[-1] != 'UNKNOWN' for r in rows)] + [sum(w in (r[3][0], r[4][0]) for r in rows) for w in WHY[1:]]
    yield 'clock', [index, opaque[0], clock, cid, len(rows), *why]
    for r in rows:
        yield 'decision', r
    for l in LABELS:
        yield 'coverage', coverage(labels, l)
    for n, paired in [(1, False), (3, True)]:
        report = finance(policy, tape, rows, paired, cid, *opaque[n:n+2])
        for j, record in enumerate(report):
            tag = ('report' if not j else 'assignment' if j <= len(rows) else 'bucket'
                   if j <= len(rows)+7 else 'episode')
            yield tag, record


def invalid(*_):
    raise ValueError('invalid record')


def integer(s):
    return int(s) if len(s) <= 40 else invalid()


def decode(line):
    # Only arrays are permitted; this rejects objects including duplicate keys.
    if len(line) > 4096 or not line.isascii() or line.count('[') > 20:
        invalid()
    obj = json.loads(line, parse_int=integer, parse_float=invalid, object_pairs_hook=invalid, parse_constant=invalid)
    if type(obj) is not list:
        invalid()
    return obj


def binary(token):
    if type(token) is not str or not re.fullmatch(r'-?[1-9]\d{0,19}p[+-](?:0|[1-9]\d{0,2})|0p\+0', token):
        invalid()
    m, e = map(int, token.split('p'))
    if (m and not 2**63 <= abs(m) < 2**64) or abs(e) > 320:
        invalid()
    return F(m)*F(2)**e


def compare(got, want, path, errors):
    if type(want) is list:
        if type(got) is not list or len(got) != len(want):
            invalid()
        for i, (x, y) in enumerate(zip(got, want)):
            compare(x, y, path+f'/{i}', errors)
        return
    if isinstance(want, (F, Decimal)):
        target = dec(want) if isinstance(want, F) else want
        if abs(dec(binary(got))-target) <= Decimal('2e-17')*max(1, abs(target)):
            return
    elif type(got) is not type(want):
        invalid()
    elif type(want) is str:
        if len(want) == 64:
            if not re.fullmatch('[a-f0-9]{64}', got):
                invalid()
        elif got != want:
            invalid()
        if got == want:
            return
    elif got == want:
        return
    if len(errors) < 6:
        errors.append(f'{path}: {str(got)[:75]} != {str(want)[:75]}')


def integrity(tag, row, want):
    # Counters, denominators and structural evidence must be exact. Only
    # plausible changes to a digest or numerical reading are discrepancies.
    if tag in ('clock', 'report'):
        if row[4:] != want[4:] or (tag == 'clock' and row[0] != want[0]):
            invalid()
    elif tag == 'bucket':
        if row[:12] != want[:12]:
            invalid()
        for got, expected_row in zip(row[12:], want[12:]):
            if got[:4] != expected_row[:4] or sum(got[1:4]) != got[0]:
                invalid()
            if got[0] and not binary(got[6]) <= binary(got[4]) <= binary(got[5]):
                invalid()
            if got[0] > 1 and binary(got[7]) < 0:
                invalid()
    elif tag == 'coverage':
        if row[:5] != want[:5] or row[7:] != want[7:] or not 0 <= binary(row[5]) <= 1:
            invalid()
    elif tag == 'assignment':
        if row[:3] != want[:3]:
            invalid()
        for side, model in zip(row[3:], want[3:]):
            if len(side) == 3:
                if side != model:
                    invalid()
            elif side[:2] != model[:2] or side[3:] != model[3:] or binary(side[2]) < -1:
                invalid()
    elif tag == 'decision':
        if row[:3] != want[:3] or any(a[2:] != b[2:] for a, b in zip(row[3:5], want[3:5])):
            invalid()
        if row[4][0] == 'READY' and binary(row[4][1]) < 0:
            invalid()
    elif tag == 'episode':
        if row[:4] != want[:4] or row[5:] != want[5:] or not 0 < binary(row[4]) <= 1:
            invalid()


def validate(data, fixtures):
    # No output counters drive parsing. Check the complete experiment, even
    # after an identity difference. Broken structure always takes priority.
    lines = iter(data.splitlines())
    errors, totals = [], Counter()
    for i, case in enumerate(fixtures, 1):
        model = list(expected(i, case, ['0'*64]*5))
        block = [decode(next(lines, '')) for _ in model]
        if any(len(r) != len(want) for r, (_, want) in zip(block, model)):
            invalid()
        opaque = [block[0][1]] + [x for (tag, _), r in zip(model, block) if tag == 'report' for x in r[:2]]
        if len(opaque) != 5 or any(type(x) is not str or not re.fullmatch('[a-f0-9]{64}', x) for x in opaque):
            invalid()
        for (tag, want), got in zip(expected(i, case, opaque), block, strict=True):
            compare(got, want, f'{i}/{tag}', errors)
            integrity(tag, got, want)
            if tag == 'decision':
                totals[want[-1]] += 1
                if want[4][0] == 'READY':
                    # All campaign thresholds are binary-exact except 100 bps.
                    # No random observation is allowed an unchecked boundary.
                    cutoff = F(case[0][4], 10000)
                    if cutoff == F(1, 100):
                        cutoff = F(round(cutoff*2**70), 2**70)
                    if (binary(got[4][1]) >= cutoff) != (got[6] == 'HIGH'):
                        invalid()
            elif tag == 'report':
                totals['reports'] += 1
    if next(lines, None) is not None or not data.endswith('\n'):
        invalid()
    return errors, totals


def execute(binary_path, fixtures):
    payload = [str(len(fixtures))]
    for policy, tape in fixtures:
        payload.append(' '.join(map(str, [len(tape), *policy, *(v for row in tape for v in row)])))
    proc = subprocess.run([binary_path, 'generated'], input='\n'.join(payload)+'\n', text=True,
                          capture_output=True, timeout=120)
    if proc.returncode or proc.stderr:
        raise ValueError('child failed: '+proc.stderr[:160])
    return validate(proc.stdout, fixtures)


if __name__ == '__main__':
    fixtures = list(cases())
    direct = subprocess.run([sys.argv[1]], text=True, capture_output=True, timeout=60)
    if direct.returncode or direct.stdout != 'directed ok\n' or direct.stderr:
        sys.exit('directed failed: '+direct.stderr[:160])
    try:
        errors, totals = execute(sys.argv[1], fixtures)
    except (ValueError, subprocess.TimeoutExpired) as error:
        sys.exit('invalid campaign: '+str(error)[:200])
    if errors:
        sys.exit('; '.join(errors))
    if not all(totals[l] for l in LABELS) or totals['reports'] != 2*len(fixtures):
        sys.exit('incomplete coverage')
    print('directed ok;', len(fixtures), 'cases;', sum(totals[l] for l in LABELS), 'decisions;', dict(totals))
