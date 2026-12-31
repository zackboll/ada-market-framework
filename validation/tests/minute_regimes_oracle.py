# SPDX-License-Identifier: Apache-2.0
"""Independent VALIDATION-016 model. Parent IDs are opaque, never the new IDs.

Generate the expected rows before running the child. Decode bounded JSON arrays
against the expected shape; neither loop bounds nor denominators come from Ada.

Three outcomes. Impossible evidence raises ValueError before any discrepancy is
credited: a value that contradicts exact fields of the same output, such as a
return that is not its printed equity change over its printed base. Possible but
wrong digests, readings, means and deviations are discrepancies, all recorded as
(experiment, record, field, got, want). Everything else is clean, allowing only
machine rounding: a zero is exactly zero and a nonzero value keeps its sign.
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


def finance(policy, tape, rows, paired, calendar_id, parent, origin, omit=None):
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
    rid = frame('market-minute-regime-attribution-v1', calendar_id, sid, *([] if omit == 'parent' else [parent]),
                *evidence)
    return [[parent, origin, sid, rid, len(rows), strategy[-1]-BASE, passive[-1]-BASE if paired else 0,
             worst, len(dd)], *assignments, *buckets, *dd]


def expected(index, case, opaque, omit=None):
    # With omit, predict an identity that leaves out one framed field.
    policy, tape = case
    groups = calendar(tape, policy[0])
    rows = list(decisions(policy, tape, groups))
    labels = [r[-1] for r in rows]
    clock = frame('market-minute-regime-clock-v1', *(v for g in groups[1:] for t in g for v in t[1:]))
    fields = [s for r in rows for s in (r[3][0], r[4][0], *r[5:])]
    bound = {'reference': opaque[0], 'slot': img(2), 'first': img(groups[1][0][0]), 'last': img(groups[-1][-1][0]),
             'endpoints': 'LAST_REPRESENTED', 'clock': clock,
             **dict(zip(('trend', 'threshold', 'window', 'volatility', 'periods'), map(img, policy[1:6])))}
    cid = frame('market-regimes-minute-prior-open-v1', *(v for k, v in bound.items() if k != omit), *fields)
    why = [sum(r[-1] != 'UNKNOWN' for r in rows)] + [sum(w in (r[3][0], r[4][0]) for r in rows) for w in WHY[1:]]
    yield 'clock', [index, opaque[0], clock, cid, len(rows), *why]
    for r in rows:
        yield 'decision', r
    for l in LABELS:
        yield 'coverage', coverage(labels, l)
    for n, paired in [(1, False), (3, True)]:
        report = finance(policy, tape, rows, paired, cid, *opaque[n:n+2], omit)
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
    # Accumulated values carry 168 decimal places, so no exponent is lower.
    if (m and not 2**63 <= abs(m) < 2**64) or abs(e) > 640:
        invalid()
    return F(m)*F(2)**e


# One rounded division of rounded operands; a sum rounded once after exact
# cancellation and scaled by a computed power of ten.
DIVISION, SUM = F(1, 2**60), F(2, 10**17)


def near(got, want, tolerance=DIVISION):
    # Relative to the value itself: never a lost or invented quantity or sign.
    if not want or not got or (got > 0) != (want > 0):
        return got == want
    return abs(F(got)-F(want)) <= tolerance*abs(F(want))


def exactly(token, want, tolerance=DIVISION):
    # Derived from exact evidence in the same output: wrong is impossible.
    if want == 'NA' or token == 'NA':
        if token != want:
            invalid()
    elif not near(binary(token), want, tolerance):
        invalid()


def spread(sigma, xs, slop=0):
    # Sample deviation bounds for a known range, attained by a two-point
    # sample and by an even split. Equal observations deviate by exactly
    # zero. Slop is the absolute error of a floating recurrence, if any; it
    # also bounds the dispersion that a zero reading can hide. Without one, a
    # zero is lost precision, which the caller judges.
    width, n, slack = max(xs)-min(xs), len(xs), 1+F(1, 10**15)
    if sigma < 0 or (not width and sigma):
        invalid()
    low, high = (sigma+slop)**2*slack, max(sigma-slop, 0)**2
    if (sigma or slop) and not (width**2/F(2*(n-1)) <= low and high <= slack*width**2*n/F(4*(n-1))):
        invalid()


def check_distribution(got, xs, note):
    # Counts, extrema and singletons are exact consequences of the equities.
    want = distribution(xs)
    if type(got) is not list or len(got) != 8 or any(type(x) is not int for x in got[:4]) or got[:4] != want[:4]:
        invalid()
    exactly(got[5], want[5])
    exactly(got[6], want[6])
    if len(xs) < 2:
        if got[4] != got[5] or got[4] != got[6] or got[7] != 'NA':
            invalid()
        return
    mean, best, worst, sigma = map(binary, got[4:])
    if not worst <= mean <= best:
        invalid()
    # Distinct printed extrema contradict a zero deviation. Extrema that round
    # together do not, so a dispersion lost there is a wrong result instead.
    if not sigma and best != worst:
        invalid()
    spread(sigma, xs)
    for i, value in ((4, mean), (7, sigma)):
        if not near(value, want[i], SUM):
            note(i, got[i], want[i])


def same(got, want):
    # Exact structural evidence. Booleans are not integers here.
    if type(got) is not type(want) or (type(want) is list and len(got) != len(want)):
        invalid()
    if type(want) is list:
        for x, y in zip(got, want):
            same(x, y)
    elif got != want:
        invalid()


def digests(tag, row, want, note):
    # Opaque parents are equal by construction; derived digests may differ.
    for i, (x, y) in enumerate(zip(row, want)):
        if type(y) is not str:
            same(x, y)
        elif type(x) is not str or not re.fullmatch('[a-f0-9]{64}', x):
            invalid()
        elif x != y:
            note(i, x, y)


def check_decision(row, want, case, note):
    policy, tape = case
    _, trend, band, window, threshold, scale, *_ = policy
    same(row[:3]+row[5:], want[:3]+want[5:])
    for x, y in zip(row[3:5], want[3:5]):
        if type(x) is not list or len(x) != 4:
            invalid()
        same([x[0], *x[2:]], [y[0], *y[2:]])
        if (x[1] == 'NA') != (y[1] == 'NA'):
            invalid()
    move, sigma = row[3][1], row[4][1]
    if move != 'NA':
        value, exact = binary(move), want[3][1]
        # Identical closes read exactly zero, prices stay positive, and the
        # retained reading supports the retained direction. The equality
        # thresholds themselves round, so only a clear contradiction counts.
        if value <= -1 or (value > 0) != (exact > 0) or (value < 0) != (exact < 0):
            invalid()
        edge, slack = F(band, 10000), 2*DIVISION
        if {'RISING': value < edge*(1-slack), 'FALLING': value > -edge*(1-slack),
                'SIDEWAYS': abs(value) >= edge*(1+slack)}[row[5]]:
            invalid()
        if not near(value, exact):
            note('3/1', move, exact)
    if sigma != 'NA':
        value, exact, i = binary(sigma), F(want[4][1]), row[0]
        prices = [r[3] for r in tape[i-window-1:i]]
        xs = [F(b-a, a) for a, b in zip(prices, prices[1:])]
        # The recurrence's error in one period, before annualization.
        slop = SUM*max(map(abs, xs))
        spread(F(dec(value)/Decimal(scale).sqrt()), xs, slop)
        # All campaign thresholds are binary-exact except 100 bps. No random
        # observation is allowed an unchecked boundary.
        cutoff = F(threshold, 10000)
        if cutoff == F(1, 100):
            cutoff = F(round(cutoff*2**70), 2**70)
        if (value >= cutoff) != (row[6] == 'HIGH'):
            invalid()
        # Annualization multiplies the reading and its error by the square root
        # of the periods. Compare squares; a zero is never merely inexact.
        if bool(value) != bool(exact) or (value-exact)**2 > scale*slop**2:
            note('4/1', sigma, want[4][1])


def check_record(tag, row, want, case, samples, note):
    if tag in ('clock', 'report'):
        digests(tag, row, want, note)
    elif tag == 'decision':
        check_decision(row, want, case, note)
    elif tag == 'coverage':
        same(row[:5]+row[7:], want[:5]+want[7:])
        exactly(row[5], want[5])
        exactly(row[6], want[6])
    elif tag == 'assignment':
        same(row[:3], want[:3])
        for side, model in zip(row[3:], want[3:]):
            if type(side) is not list or len(side) != len(model):
                invalid()
            if len(model) == 3:
                same(side, model)
            else:
                same(side[:2]+side[3:], model[:2]+model[3:])
                exactly(side[2], model[2])
    elif tag == 'bucket':
        same(row[:12], want[:12])
        for i, xs in enumerate(samples, 12):
            check_distribution(row[i], xs, lambda j, x, y: note(f'{i}/{j}', x, y))
    elif tag == 'episode':
        same(row[:4]+row[5:], want[:4]+want[5:])
        exactly(row[4], want[4])


def experiments(data, fixtures):
    # No output counters drive parsing. Yield complete experiments in order;
    # the caller must exhaust this generator to check for surplus records.
    lines = iter(data.splitlines())
    for i, case in enumerate(fixtures, 1):
        model = list(expected(i, case, ['0'*64]*5))
        block = [decode(next(lines, '')) for _ in model]
        if any(len(r) != len(want) for r, (_, want) in zip(block, model)):
            invalid()
        opaque = [block[0][1]] + [x for (tag, _), r in zip(model, block) if tag == 'report' for x in r[:2]]
        if len(opaque) != 5 or any(type(x) is not str or not re.fullmatch('[a-f0-9]{64}', x) for x in opaque):
            invalid()
        yield i, case, opaque, block
    if next(lines, None) is not None or not data.endswith('\n'):
        invalid()


def regime_samples(assignments, label):
    # Exact returns behind one bucket's four distributions.
    rows = [r for r in assignments if r[0] == label]
    u = [r[3][2] for r in rows]
    v = [r[4][2] for r in rows if len(r[4]) == 5]
    return [u, u, v, [a-b for a, b in zip(u, v)]] if v else [u, [], [], []]


def validate(data, fixtures):
    # Check every experiment, even after an identity difference. Impossible
    # evidence anywhere rejects the campaign, whatever else it shows.
    errors, totals = [], Counter()
    for i, case, opaque, block in experiments(data, fixtures):
        assignments, labels = [], iter(())
        for k, ((tag, want), got) in enumerate(zip(expected(i, case, opaque), block, strict=True)):
            samples = None
            if tag == 'report':
                totals['reports'] += 1
                assignments, labels = [], iter(LABELS)
            elif tag == 'assignment':
                assignments.append(want)
            elif tag == 'decision':
                totals[want[-1]] += 1
            elif tag == 'bucket':
                samples = regime_samples(assignments, next(labels))
            check_record(tag, got, want, case, samples,
                         lambda field, x, y: errors.append((i, k, f'{tag}/{field}', x, y)))
    return errors, totals


def omission(data, fixtures, field):
    # Every discrepancy, in order, of an identity that leaves out one field.
    # Dependent identities follow from the model, not from observed output.
    result = []
    for i, case, opaque, _ in experiments(data, fixtures):
        for k, ((tag, want), (_, wrong)) in enumerate(zip(expected(i, case, opaque), expected(i, case, opaque, field))):
            result.extend((i, k, f'{tag}/{n}', x, y) for n, (x, y) in enumerate(zip(wrong, want)) if x != y)
    return result


def describe(errors, limit=6):
    # A bounded sample for people; decisions use the complete list.
    return f'{len(errors)} discrepancies {dict(Counter(e[2] for e in errors))}: ' + '; '.join(
        f'{i}/{field}: {str(x)[:75]} != {str(y)[:75]}' for i, _, field, x, y in errors[:limit])


def precision_cases():
    # (name, shares in 1e-8 units, exact A closes, exact B closes). Element
    # zero buys the position; each later element ends one session.
    share, x, y = UNIT, 127*2**52, 2**59
    fib = [4807526976, 7778742049, 12586269025]
    yield 'cancelled active mean', share, [1, x, y, y], [1, 1, 1, x]
    yield 'lost dispersion', share, fib, [fib[0]]*3
    yield 'near-equal benchmark', share, [fib[0]]*3, fib
    yield 'near-equal pair', share, fib+[20365011074], [fib[0], 7778742050, 12586269027, 20365011077]
    yield 'singleton', share, [3, 4], [3, 2]
    yield 'singleton flat', share, [7, 7], [7, 7]
    yield 'constant', share, [3**k for k in range(9)], [3]*9
    yield 'constant loss', share, [2**(40-k) for k in range(9)], [2**40]*9
    yield 'exact zero mean', share, [18, 24, 28, 14], [18, 36, 72, 144]
    # Half a share of one or two quanta rounds to zero and later recovers.
    yield 'zero equity', share//2, [8, 1, 1, 6, 12], [8, 8, 4, 4, 16]
    yield 'zero benchmark', share//2, [8, 12, 12, 6, 12], [8, 1, 6, 8, 16]
    yield 'large', 10**18-1, [10**17-1, 10**18-1, 10**17+7, 10**18-3], [10**17-1, 10**17-3, 10**18-1, 10**17]
    rng = random.Random(160161)
    for i in range(120):
        n = 1+i % 8
        if i % 3 == 0:
            # Multiples of one ratio, displaced by at most two quanta.
            step, start = rng.randint(2, 7), rng.randint(10**8, 10**11)
            a, b = [[start*step**k+(rng.randint(-2, 2) if k else 0) for k in range(n+1)] for _ in 'ab']
        elif i % 3 == 1:
            # Steep moves in both directions whose means nearly cancel.
            a, b = [[1]+[rng.choice([1, 2, rng.randint(1, 10**9), rng.randint(1, 10**18-1)]) for _ in range(n)]
                    for _ in 'ab']
        else:
            start = rng.randint(10**15, 10**17)
            a, b = [[start]+[start+rng.randint(-start//10, start//10)*rng.choice([0, 1, 1]) for _ in range(n)]
                    for _ in 'ab']
        yield f'random {i}', (rng.randint(UNIT, 10**17) if i % 3 == 2 else UNIT), a, b


def notional(price, shares):
    return round(F(price*shares, UNIT))


def check_precision(data, trials):
    # All returns are exact fractions of printed, independently predicted
    # equities. Both existing whole-session engines must agree too.
    lines, errors, seen = data.splitlines(), [], Counter()
    if len(lines) != len(trials) or not data.endswith('\n'):
        invalid()
    for i, ((name, shares, a, b), line) in enumerate(zip(trials, lines), 1):
        got = decode(line)
        if len(got) != len(a)+6:
            invalid()
        x, y = [[notional(v, shares) for v in path] for path in (a, b)]
        y = [x[0]-y[0]+v for v in y]
        same(got[:len(a)], [list(v) for v in zip(x, y)])
        u, v = [[F(q-p, p) if p else None for p, q in zip(path, path[1:])] for path in (x, y)]
        both = [(p, q) for p, q in zip(u, v) if p is not None and q is not None]
        defined = [p for p in u if p is not None]
        active = [p-q for p, q in both]
        samples = [defined, defined, [p for p, _ in both], [q for _, q in both], active]
        for n, xs in enumerate(samples):
            check_distribution(got[len(a)+n], xs, lambda j, g, w: errors.append((i, n, f'precision/{n}/{j}', g, w)))
        engine = got[-1]
        if type(engine) is not list or len(engine) != 6:
            invalid()
        for n, (xs, places) in enumerate([(u, 108), (v, 108), (active if len(active) == len(u) else [None], 168)]):
            want = distribution(xs) if None not in xs else ['NA']*8
            for j, field in enumerate((4, 7)):
                token = engine[2*n+j]
                if (token == 'NA') != (want[field] == 'NA'):
                    invalid()
                if token == 'NA':
                    continue
                value, exact = binary(token), want[field]
                if field == 7:
                    spread(value, xs)
                elif not any(xs):
                    # Nothing was truncated, so nothing can remain.
                    if value:
                        invalid()
                elif value and not exact:
                    # The engine truncates each return at its last decimal
                    # place. Only the sum of those errors can remain.
                    exact = F(sum(int(x*10**places) for x in xs), len(xs)*10**places)
                if not near(value, exact, F(1, 10**16)):
                    errors.append((i, n, f'engine/{n}/{field}', token, want[field]))
        for xs in samples:
            seen['distributions'] += bool(xs)
            seen['singletons'] += len(xs) == 1
            seen['constant'] += len(xs) > 1 and len(set(xs)) == 1
            seen['mixed signs'] += min(xs, default=0) < 0 < max(xs, default=0)
        seen['undefined'] += len(x)-1-len(active)
    return errors, seen


def run_precision(binary_path):
    trials = list(precision_cases())
    payload = [str(len(trials))]+[' '.join(map(str, [len(a)-1, shares, *a, *b])) for _, shares, a, b in trials]
    return check_precision(child([binary_path, 'precision'], payload), trials)


def child(command, payload):
    proc = subprocess.run(command, input='\n'.join(payload)+'\n', text=True, capture_output=True, timeout=120)
    if proc.returncode or proc.stderr:
        raise ValueError('child failed: '+proc.stderr[:160])
    return proc.stdout


def campaign(binary_path, fixtures):
    return child([binary_path, 'generated'], [str(len(fixtures))]+[
        ' '.join(map(str, [len(tape), *policy, *(v for row in tape for v in row)])) for policy, tape in fixtures])


def execute(binary_path, fixtures):
    return validate(campaign(binary_path, fixtures), fixtures)


if __name__ == '__main__':
    fixtures = list(cases())
    direct = subprocess.run([sys.argv[1]], text=True, capture_output=True, timeout=60)
    if direct.returncode or direct.stdout != 'directed ok\n' or direct.stderr:
        sys.exit('directed failed: '+direct.stderr[:160])
    try:
        errors, totals = execute(sys.argv[1], fixtures)
        inexact, seen = run_precision(sys.argv[1])
    except (ValueError, subprocess.TimeoutExpired) as error:
        sys.exit('invalid campaign: '+str(error)[:200])
    if errors or inexact:
        sys.exit(describe(errors+inexact))
    if not all(totals[l] for l in LABELS) or totals['reports'] != 2*len(fixtures):
        sys.exit('incomplete coverage')
    print('directed ok;', len(fixtures), 'cases;', sum(totals[l] for l in LABELS), 'decisions;', dict(totals))
    print('precision ok;', len(list(precision_cases())), 'paths;', dict(seen))
