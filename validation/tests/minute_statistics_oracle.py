# SPDX-License-Identifier: Apache-2.0
"""Independent oracle for VALIDATION-014: generated session captures and bootstraps.

Each case is simulated here with the VALIDATION-013 integer ledgers (one active,
one passive). Sessions, staleness, returns, sampled indexes, all twenty path
statistics, distributions, quantiles, intervals and event counts are then derived
in exact fractions, with 50-digit decimals for roots and interpolation. Ada
output supplies only the opaque parent and origin digests; every other identity
is rebuilt from its framing (minute_statistics_identity).

Events have two separate checks. Mathematical accuracy: each replicate statistic
must agree with the exact one within TOLERANCE. Exact accounting: the documented
comparison is on the reported approximate statistic, so every classification is
redone here on the program's own replicate values, which are printed without loss
as integer mantissa and binary exponent. Counts and fractions must then agree
exactly; no value is close enough to its threshold to be excused.

Output per case: 'invalid', 'selection', or a standalone and a paired record.
A record is 'STALE' or a header (ACTIVE or PAIRED), one ROW per session, then
'UNDEFINED' or RUN, HIST, PATH per retained replicate, DIST per statistic, FREQ
per event and END. An experiment without retained replicates is followed, before
END, by TWIN: the same design with retention, in the same layout. Only its
identity may differ. The program closes with COMPLETE.

Evidence rules follow VALIDATION-013-R2. A record is validated before any value
is compared. Fields fixed by the admitted plan (counts, ordinals, clocks) must
equal it; other values must lie in their type and mutual constraints. Anything
else is invalid evidence: it earns no credit and stops the reading. A possible but
wrong value is a discrepancy. One ORACLE-RESULT line and a closing
ORACLE-COMPLETE line; exit 0 clean, 3 valid evidence with a discrepancy, 4
invalid, incomplete, uncovered or fewer than 1,000 simulations.
"""
from collections import Counter
from decimal import Decimal, getcontext
from fractions import Fraction
from functools import lru_cache
from itertools import product
import json
from pathlib import Path
from random import Random
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).parent))
import minute_continuous_benchmarks_oracle as v13  # noqa: E402
import minute_statistics_identity as ident  # noqa: E402
from minute_continuous_sensitivity_oracle import (  # noqa: E402
    CLEAN_STATUS, INVALID_STATUS, MINIMUM_EXECUTIONS, exit_status, finding, plan)

getcontext().prec = 50
TOLERANCE = Decimal('1e-12')      # times max(1, |expected|)
MANTISSA = 64                     # bits of Performance.Ratio; the program asserts it
RATE = 250
STATISTICS = ['terminal wealth', 'total return', 'mean', 'variance', 'volatility', 'sharpe', 'maximum drawdown',
              'current drawdown', 'ruin', 'largest loss', 'benchmark return', 'excess return', 'relative wealth',
              'relative return', 'mean active', 'tracking error', 'information ratio', 'beta', 'alpha',
              'relative drawdown']
# Bounds of each statistic; None is unbounded.
DOMAINS = [(0, None), (-1, None), (-1, None), (0, None), (0, None), (None, None), (0, 1), (0, 1), (0, 1), (0, 1),
           (-1, None), (None, None), (0, None), (-1, None), (None, None), (0, None), (None, None), (None, None),
           (None, None), (0, 1)]
# The directed queries, then both thresholds a flat path meets exactly.
QUERIES = [*ident.EVENTS, ('DRAWDOWN_ABOVE', 0), ('WEALTH_BELOW', 10_000)]
# Event statistic, comparison and exact threshold, in QUERIES order.
EVENTS = [(1, '<', Fraction(0)), (8, '=', Fraction(1)), (6, '>', Fraction(17, 100)), (0, '<', Fraction(87, 100)),
          (11, '<', Fraction(0)), (12, '<', Fraction(1)), (14, '<', Fraction(0)), (18, '<', Fraction(0)),
          (6, '>', Fraction(0)), (0, '<', Fraction(1))]
# Discrepancy kinds of the exact accounting, such as 'WEALTH_BELOW/8700 occurrences'.
EVENT_FIELDS = ('occurrences', 'valid', 'unavailable', 'availability', 'fraction')
EVENT_KINDS = [f'{name}/{threshold} {field}' for name, threshold in QUERIES for field in EVENT_FIELDS]


def parts(value):
    """(mantissa, exponent) of the Performance.Ratio nearest to an exact value, ties to even."""
    if not value:
        return 0, 0
    size, exponent = abs(value), 0
    exponent = size.numerator.bit_length() - size.denominator.bit_length() - MANTISSA
    while size >= Fraction(2) ** (exponent + MANTISSA):
        exponent += 1
    while size < Fraction(2) ** (exponent + MANTISSA - 1):
        exponent -= 1
    mantissa = round(size / Fraction(2) ** exponent)
    if mantissa == 2**MANTISSA:
        mantissa, exponent = mantissa // 2, exponent + 1
    return (mantissa if value > 0 else -mantissa), exponent


def native(value):
    mantissa, exponent = parts(value)
    return mantissa * Fraction(2) ** exponent


NATIVE = [native(bound) for _, _, bound in EVENTS]


class Active(v13.Traded):
    """The VALIDATION-013 active ledger, also keeping carried closes per release."""

    def __init__(self, *args):
        super().__init__(*args)
        self.carried = []

    def release(self, *args):
        held, flat = self.held, self.flat
        super().release(*args)
        self.carried.append((self.held - held, self.flat - flat))


def simulate(case):
    """'invalid', 'selection', or both sides' per-release rows (equity, held, flat) and fold count."""
    (kind, train, test, warm, short, lag, aware, width, threshold, minimum, cost, policy, passive_warm, _, days,
     capital) = case
    v13.fund(capital)
    folds = None if warm > train else plan(days, kind, train, test, short)
    if folds is None:
        return 'invalid'
    floor = threshold * v13.TICK if aware else None
    winners = []
    for left, first, _ in folds:
        profits = [Active(*cost, width).play(days[left:first], lag, c == 1, floor) - v13.funding() for c in (1, 2)]
        eligible = [c for c in (1, 2) if profits[c - 1] >= minimum * v13.UNIT]
        if not eligible:
            return 'selection'
        winners.append(max(eligible, key=lambda c: (profits[c - 1], -c)))
    book = Active(*cost, width)
    for (_, first, end), winner in zip(folds, winners):
        book.play(days[first:end], lag, winner == 1, floor)
    start, stop = folds[0][1], folds[-1][2]
    before = days[start - min(passive_warm, start):start]
    passive = v13.Passive(*cost, *policy)
    v13.play_passive(passive, days[start:stop], lag, before)
    active = [(row[2], *carried) for row, carried in zip(book.rows, book.carried)]
    return active, passive.rows, len(folds), sum(map(len, before))


def stamp(day, seconds):
    return f'2024-01-{day:02}T{14 + seconds // 3600}:{seconds % 3600 // 60:02}:{seconds % 60:02}Z'


def geometry(case):
    """Admitted clock: per session (first, last, day ordinal, label, available) and every evaluation's row."""
    days, lag, folds = case[14], case[5], plan(case[14], *case[0:3], case[4])
    sessions, clock = [], []
    for d in range(folds[0][1], folds[-1][2]):
        first = len(clock) + 1
        for i in range(len(days[d])):
            opens = 60 * (30 + i)
            clock.append((f'2024-01-{d + 1:02}', stamp(d + 1, opens), stamp(d + 1, opens + 60 + lag)))
        sessions.append((first, len(clock), d + 1, clock[-1][1], clock[-1][2]))
    return sessions, clock


def root(value):
    return (Decimal(value.numerator) / value.denominator).sqrt()


def decimal(value):
    return Decimal(value.numerator) / value.denominator if isinstance(value, Fraction) else Decimal(value)


def losses(path):
    peak, out = Fraction(1), []
    for value in path:
        peak = max(peak, value)
        out.append(1 - value / peak)
    return out


def compound(returns):
    value, out = Fraction(1), []
    for r in returns:
        value *= 1 + r
        out.append(value)
    return out


def measure(strategy, benchmark):
    """All twenty statistics of one path of exact returns; None where undefined."""
    n = len(strategy)
    wealth, drawdown, mean = compound(strategy), losses(compound(strategy)), sum(strategy) / n

    def moment(x, y):
        mx, my = sum(x) / n, sum(y) / n
        return sum((a - mx) * (b - my) for a, b in zip(x, y)) / (n - 1)
    out = [wealth[-1], wealth[-1] - 1, mean, None, None, None, max(drawdown), drawdown[-1],
           Fraction(int(wealth[-1] == 0)), max(Fraction(0), *(-r for r in strategy))] + [None] * 10
    if n > 1:
        variance = moment(strategy, strategy)
        out[3:5] = variance, root(variance * RATE)
        if variance:
            out[5] = decimal(mean) * RATE / out[4]
    if benchmark is not None:
        active = [a - b for a, b in zip(strategy, benchmark)]
        other, gain = compound(benchmark), sum(active) / n
        out[10], out[11], out[14] = other[-1] - 1, wealth[-1] - other[-1], gain
        if other[-1]:
            relative = [a / b for a, b in zip(wealth, other)]
            out[12], out[13], out[19] = relative[-1], relative[-1] - 1, max(losses(relative))
        if n > 1:
            spread, risk = moment(active, active), moment(benchmark, benchmark)
            out[15] = root(spread * RATE)
            if spread:
                out[16] = decimal(gain) * RATE / out[15]
            if risk:
                out[17] = moment(strategy, benchmark) / risk
                out[18] = RATE * (mean - out[17] * (sum(benchmark) / n))
    return out


def quantile(ordered, p):
    h = (len(ordered) - 1) * p
    i = h.numerator // h.denominator
    return ordered[i] if h == i else ordered[i] + decimal(h - i) * (ordered[i + 1] - ordered[i])


def sides(case, simulated, sessions):
    """Per side and session: (before, after, (sequence, interval, held, flat, held releases, flat releases, fewest))."""
    active, passive, _, shift = simulated
    out = []
    for rows, offset in ((active, 0), (passive, shift)):
        prior, side = case[15] * v13.MICRO, []
        for first, last, day, _, _ in sessions:
            group = rows[first - 1:last]
            equity, held, flat = group[-1]
            side.append((prior, equity, (last + offset, day, held, flat, sum(r[1] > 0 for r in group),
                                         sum(r[2] > 0 for r in group), min(r[1] + r[2] for r in group))))
            prior = equity
        out.append(side)
    return out


def predict(case, design, simulated, paired):
    """The record's expected values, with digests as functions of the opaque parents."""
    policy, method, block, horizon, replicates, seed, coverage, retain = design
    sessions, clock = geometry(case)
    both = sides(case, simulated, sessions)[:1 + paired]
    stale = [[row[2][2] > 0 for row in side] for side in both]
    if policy == 0 and any(map(any, stale)):
        return 'STALE'
    count, name = len(sessions), ('REJECT_STALE', 'ALLOW_STALE')[policy]
    block = min(block, count)
    undefined = sum(any(side[k][0] == 0 for side in both) for k in range(count))
    counts = [sum(stale[0]), sum(stale[1]) if paired else 0, sum(any(s[k] for s in stale) for k in range(count)),
              undefined]
    out = {'sessions': sessions, 'both': both, 'counts': counts, 'funding': clock[0][1], 'count': count,
           'undefined': undefined, 'experiment': None}
    cost = (case[10][0] * v13.TICK, *case[10][1:])
    out['alignment'] = ident.alignment_id(cost, clock)
    rows = [(last, f'2024-01-{day:02}', available, both[0][k][1], both[0][k][2][2],
             *((both[1][k][1], both[1][k][2][2]) if paired else ())) for k, (_, last, day, _, available) in
            enumerate(sessions)]
    out['source'] = lambda parent, origin: ident.source_id(parent, origin, clock[0][1], case[15] * v13.MICRO, rows, name)
    if undefined:
        return out
    paths = ident.sampled(seed, count, horizon, replicates, block)
    returns = [[Fraction(after - before, before) for before, after, _ in side] for side in both]
    cache = {}

    def metrics(path):
        if path not in cache:
            picked = [[side[i - 1] for i in path] for side in returns]
            cache[path] = measure(picked[0], picked[1] if paired else None)
        return cache[path]
    index = ident.index_id(paths)
    confidence = [ident.CONFIDENCE] if horizon == count else []
    out['index'] = index
    out['id'] = lambda source, retain=retain: ident.experiment_id(
        source, index, ('INDEPENDENT', 'CIRCULAR_BLOCK')[method], seed, block, replicates, horizon, name, coverage,
        bool(retain), confidence, QUERIES)
    historical = metrics(tuple(range(1, count + 1)))
    table = [metrics(path) for path in paths]
    distributions = []
    needed = -(-replicates * coverage // 10_000)
    for k in range(len(STATISTICS)):
        ordered = sorted(decimal(row[k]) for row in table if row[k] is not None)
        n = len(ordered)
        short = n == 0 or n < needed
        if short:
            values = [None] * (5 + len(ident.PERCENTILES))
        else:
            mean = sum(ordered) / n
            spread = (sum((x - mean) ** 2 for x in ordered) / (n - 1)).sqrt() if n > 1 else None
            values = [ordered[0], ordered[-1], mean, quantile(ordered, Fraction(1, 2)), spread]
            values += [quantile(ordered, Fraction(p, 10_000)) for p in ident.PERCENTILES]
        for level in confidence:
            values += [None if short or historical[k] is None else quantile(ordered, Fraction(10_000 + s * level, 20_000))
                       for s in (-1, 1)]
        distributions.append(((replicates, n, replicates - n, int(short)), values))
    #  A resampling space is exhausted when every possible path was drawn.
    space = count ** horizon if block == 1 else None
    exhausted = space is not None and space <= 256 and len(set(paths)) == space
    if exhausted:
        every = [metrics(p) for p in product(range(1, count + 1), repeat=horizon)]
        for k, (counted, values) in enumerate(distributions):
            known = [decimal(row[k]) for row in every if row[k] is not None]
            assert counted[3] or (values[0] == min(known) and values[1] == max(known)), 'enumeration'
    out['experiment'] = (historical, table, distributions)
    out['facts'] = {'exhausted': exhausted, 'truncated': block > 1 and horizon % block != 0, 'block': block > 1,
                    'scenario': horizon != count, 'short': any(0 < d[0][1] and d[0][3] for d in distributions)}
    return out


class Invalid(Exception):
    """(kind, observed) of evidence no completed run can print."""


HEX = re.compile('[0-9a-f]{64}')
INTEGER = re.compile('-?[0-9]+')
REAL = re.compile(r'(-?[0-9]+)p([+-][0-9]+)')
AMOUNT = 10**37 - 1


class Record:
    """Cursor over the program's lines, returning typed (field, value) lists."""

    def __init__(self, lines):
        self.lines, self.at = lines, 0

    def take(self):
        if self.at >= len(self.lines):
            raise Invalid('missing', 'end of output')
        self.at += 1
        return self.lines[self.at - 1]

    def fields(self, tag, count):
        line = self.take()
        fields = line.split()
        if fields[:1] != [tag]:
            raise Invalid('malformed', line[:60])
        if len(fields) != count + 1:
            raise Invalid('truncated' if len(fields) <= count else 'surplus', line[:60])
        return fields[1:]


def whole(text, low=0, high=None):
    if not INTEGER.fullmatch(text):
        raise Invalid('malformed', text)
    value = int(text)
    if value < low or (high is not None and value > high):
        raise Invalid('domain', text)
    return value


def real(text, low=None, high=None):
    """Exact value of a printed ratio, None when unavailable."""
    if text == 'NA':
        return None
    match = REAL.fullmatch(text)
    if not match:
        bad = text.lower().lstrip('+-').rstrip('*') in ('nan', 'inf', 'infinity')
        raise Invalid('nonfinite' if bad else 'malformed', text)
    mantissa, exponent = map(int, match.groups())
    #  One spelling per value: a full mantissa, or 0p+0.
    if not (2**(MANTISSA - 1) <= abs(mantissa) < 2**MANTISSA and abs(exponent) < 2**14 + MANTISSA
            if mantissa else text == '0p+0'):
        raise Invalid('malformed', text)
    value = Fraction(mantissa * 2**exponent) if exponent >= 0 else Fraction(mantissa, 2**-exponent)
    if (low is not None and value < low) or (high is not None and value > high):
        raise Invalid('domain', text)
    return value


def digest(text):
    if not HEX.fullmatch(text):
        raise Invalid('malformed', text)
    return text


def require(condition, kind, observed):
    if not condition:
        raise Invalid(kind, str(observed)[:80])


@lru_cache(maxsize=4096)
def metrics_of(fields):
    """One replicate or historical row; equal rows are common and share one tuple."""
    values = [real(text, *bounds) for text, bounds in zip(fields, DOMAINS)]
    require(values[8] in (0, 1), 'domain', values[8])
    return tuple(values)


def read(reader, case, design, paired):
    """Validate one record against the admitted geometry; no prediction is consulted."""
    sessions, clock = geometry(case)
    replicates, retain, horizon, count = design[4], design[7], design[3], len(sessions)
    if reader.at < len(reader.lines) and reader.lines[reader.at] == 'STALE':
        reader.at += 1
        return 'STALE'
    head = reader.fields('PAIRED' if paired else 'ACTIVE', 13)
    digests = [digest(text) for text in head[:6]]
    require(head[6] == clock[0][1], 'schema', head[6])
    require([whole(x) for x in head[7:9]] == [count, RATE], 'schema', head[7:9])
    counts = [whole(x, 0, count) for x in head[9:]]
    require(max(counts[:2]) <= counts[2] <= sum(counts[:2]), 'domain', counts)
    require(paired or counts[1] == 0, 'domain', counts)
    rows = []
    for k, (first, last, day, label, available) in enumerate(sessions, 1):
        fields = reader.fields('ROW', 7 + 11 * (1 + paired))
        require(fields[:3] == [f'2024-01-{day:02}', available, label], 'schema', fields[:3])
        require([whole(x) for x in fields[3:7]] == [k, last, first, last], 'schema', fields[3:7])
        row = []
        for s in range(1 + paired):
            part = fields[7 + 11 * s:18 + 11 * s]
            width = 2 if s else case[7]
            before, after = whole(part[0], 0, AMOUNT), whole(part[1], 0, AMOUNT)
            change = real(part[2], -1)
            marks, sequence, interval, held, flat = [whole(x) for x in part[3:8]]
            busy, idle, fewest = [whole(x, 0, last - first + 1) for x in part[8:10]] + [whole(part[10])]
            warm = sum(len(d) for d in case[14][max(0, sessions[0][2] - 1 - case[12]):sessions[0][2] - 1]) if s else 0
            require(sequence == last + warm and interval == day, 'schema', part[4:6])
            require(held + flat <= width and marks <= width and fewest <= held + flat, 'domain', part)
            require((held == 0 or busy) and (flat == 0 or idle), 'domain', part)
            row.append((before, after, change, marks, (sequence, interval, held, flat, busy, idle, fewest)))
        rows.append(row)
    out = {'digests': digests, 'counts': counts, 'rows': rows, 'experiment': None}
    if reader.at < len(reader.lines) and reader.lines[reader.at] == 'UNDEFINED':
        reader.at += 1
        return out
    out['experiment'] = experiment(reader, 'RUN', replicates, retain, horizon == count)
    out['twin'] = None if retain else experiment(reader, 'TWIN', replicates, True, horizon == count)
    require(reader.take() == 'END', 'malformed', 'record end')
    return out


def experiment(reader, tag, replicates, retain, confident):
    """One validated bootstrap report."""
    out = {'run': [digest(text) for text in reader.fields(tag, 2)]}
    start = reader.at
    out['historical'] = metrics_of(tuple(reader.fields('HIST', 20)))
    out['table'] = [metrics_of(tuple(reader.fields('PATH', 20))) for _ in range(replicates * retain)]
    summary = reader.at
    distributions = out['distributions'] = []
    for _ in STATISTICS:
        fields = reader.fields('DIST', 14 + 2 * confident)
        attempted, available, absent = [whole(x, 0, replicates) for x in fields[:3]]
        short = whole(fields[3], 0, 1)
        require(attempted == replicates and available + absent == attempted, 'domain', fields[:3])
        values = [real(text) for text in fields[4:]]
        require(all((v is None) == bool(short) for v in values[:4] + values[5:10]), 'domain', fields)
        require((values[4] is None) == (short or available < 2), 'domain', fields)
        if not short:
            low, high = values[:2]
            slack = Fraction(TOLERANCE) * max(1, abs(low), abs(high))
            require(all(low - slack <= v <= high + slack for v in values[2:4] + values[5:] if v is not None), 'domain',
                    fields)
            require(values[4] is None or values[4] >= 0, 'domain', fields)
        distributions.append(((attempted, available, absent, short), values))
    events = out['events'] = []
    for _ in EVENTS:
        fields = reader.fields('FREQ', 4)
        hits, valid, absent = [whole(x, 0, replicates) for x in fields[:3]]
        share = real(fields[3], 0, 1)
        require(hits <= valid and valid + absent == replicates and (share is None) == (valid == 0), 'domain', fields)
        events.append((hits, valid, absent, share))
    #  Everything retention must not change.
    out['report'] = [reader.lines[start], *reader.lines[summary:reader.at]]
    return out


class Tally:
    """Comparisons and discrepancies of one validated case."""

    def __init__(self, case):
        self.case, self.field = case, 0
        self.found, self.counts = [], Counter()

    def exact(self, want, got, kind='exact'):
        self.field += 1
        self.counts['event_fields' if kind in EVENT_KINDS else kind] += 1
        if want != got:
            self.found.append((self.case, self.field, kind, want, got))

    def ratio(self, want, got):
        """Availability is exact; the value has a relative tolerance."""
        self.exact(int(want is not None), int(got is not None))
        if want is not None and got is not None:
            self.field += 1
            self.counts['ratios'] += 1
            want, got = decimal(want), decimal(got)
            if abs(got - want) > TOLERANCE * max(1, abs(want)):
                self.found.append((self.case, self.field, 'ratio', float(want), float(got)))


def matching(op, value, bound):
    return value < bound if op == '<' else value > bound if op == '>' else value == bound


def classify(row, bounds):
    """One path's outcome per event: None if unavailable, else whether it occurred."""
    return [None if row[k] is None else matching(op, row[k], bound) for (k, op, _), bound in zip(EVENTS, bounds)]


def account(tally, table, printed, reports):
    """Recount every event from the PRINTED replicates, exactly; TABLE holds the exact statistics."""
    outcomes = [classify(row, NATIVE) for row in printed]
    exact = [classify(row, [bound for _, _, bound in EVENTS]) for row in table]
    for j, ((name, threshold), (k, op, bound)) in enumerate(zip(QUERIES, EVENTS)):
        found = [row[j] for row in outcomes]
        tally.counts['verified_classifications'] += len(found)
        hits, absent = found.count(True), found.count(None)
        valid = len(found) - absent
        share = native(Fraction(hits, valid)) if valid else None
        for events in reports:
            seen = events[j]
            values = [(hits, seen[0]), (valid, seen[1]), (absent, seen[2]), (int(share is not None), int(seen[3] is not None)),
                      (share, seen[3])]
            for field, (a, b) in zip(EVENT_FIELDS, values):
                if field != 'fraction' or (a is not None and b is not None):
                    tally.exact(a, b, f'{name}/{threshold} {field}')
        #  Diagnostics: where rounding, not arithmetic, decides an outcome.
        unexplained = 0
        for row, a, b in zip(table, exact, outcomes):
            near = op != '=' and row[k] is not None and abs(row[k] - bound) <= Fraction(TOLERANCE)
            differs = None not in (a[j], b[j]) and a[j] != b[j]
            tally.counts['borderline_classifications'] += near
            tally.counts['disagreements'] += differs
            unexplained += differs and not near
        tally.exact(0, unexplained)


def compare_record(tally, want, got, design):
    if isinstance(want, str) or isinstance(got, str):
        same = want == got
        tally.exact(want if isinstance(want, str) else 'capture', got if isinstance(got, str) else 'capture', 'outcome')
        return same
    parent, origin, held_parent, held_origin, source, alignment = got['digests']
    tally.exact(parent, held_parent, 'digest')
    tally.exact(origin, held_origin, 'digest')
    tally.exact(want['source'](parent, origin), source, 'digest')
    tally.exact(want['alignment'], alignment, 'digest')
    for a, b in zip(want['counts'], got['counts']):
        tally.exact(a, b)
    for k, row in enumerate(got['rows']):
        for side, (before, after, change, marks, evidence) in zip(want['both'], row):
            prior, equity, diagnostics = side[k]
            tally.exact(prior, before)
            tally.exact(equity, after)
            tally.ratio(Fraction(equity - prior, prior) if prior else None, change)
            tally.exact(diagnostics[2], marks)
            for a, b in zip(diagnostics, evidence):
                tally.exact(a, b)
    if (want['experiment'] is None) != (got['experiment'] is None):
        tally.exact(*('undefined' if x['experiment'] is None else 'sampled' for x in (want, got)), 'outcome')
        return False
    if want['experiment'] is None:
        return True
    run, twin = got['experiment'], got['twin']
    source_id = want['source'](parent, origin)
    tally.exact(want['index'], run['run'][0], 'digest')
    tally.exact(want['id'](source_id), run['run'][1], 'digest')
    historical, table, distributions = want['experiment']
    if twin is not None:
        tally.exact(want['index'], twin['run'][0], 'digest')
        tally.exact(want['id'](source_id, True), twin['run'][1], 'digest')
        for a, b in zip(run['report'], twin['report']):
            tally.exact(a, b, 'retention')
    for a, b in zip(historical, run['historical']):
        tally.ratio(a, b)
    printed = (twin or run)['table']
    for row, observed in zip(table, printed):
        tally.counts['replicates compared'] += 1
        for a, b in zip(row, observed):
            tally.ratio(a, b)
    for (counted, values), (seen, observed) in zip(distributions, run['distributions']):
        for a, b in zip(counted, seen):
            tally.exact(a, b)
        for a, b in zip(values, observed):
            tally.ratio(a, b)
    account(tally, table, printed, [report['events'] for report in (run, twin) if report is not None])
    return True


def facts_of(case, design, simulated, want, got, paired):
    """Behaviors shown by the program's own validated record, plus the case's inputs."""
    names = [f"{('fixed', 'rolling', 'expanding')[case[0]]} plan", 'account-aware' if case[6] else 'fixed rule',
             f'{case[7]} active instruments', 'delayed publication' if case[5] else 'immediate publication',
             'paired capture' if paired else 'standalone capture']
    if isinstance(got, str):
        return names + ['stale endpoint rejected']
    rows = got['rows']
    lengths = {last - first for first, last, *_ in want['sessions']}
    strategy = [row[0] for row in rows]
    names += ['single session'] * (len(rows) == 1) + ['unequal session lengths'] * (len(lengths) > 1)
    names += ['several sessions per fold'] * (len(rows) > simulated[2]) + ['passive warm-up'] * (paired and simulated[3] > 0)
    for row in rows:
        for side in row:
            _, _, held, flat, busy, _, fewest = side[4]
            names += ['stale-held endpoint'] * (held > 0) + ['stale-flat endpoint'] * (flat > 0)
            names += ['interior staleness, fresh endpoint'] * (busy > 0 and held == 0 and flat == 0)
        names += ['session without fresh observations'] * (row[0][4][6] == case[7])
    names += ['active zero equity'] * any(side[1] == 0 for side in strategy)
    names += ['both sides vary'] * (paired and all(len({row[s][1] for row in rows}) > 1 for s in (0, 1)))
    if paired:
        names += ['passive zero equity'] * any(row[1][1] == 0 for row in rows)
    if got['experiment'] is None:
        return names + ['undefined return rejected']
    names += ['final active ruin'] * (strategy[-1][1] == 0)
    names += ['final passive ruin'] * (paired and rows[-1][1][1] == 0)
    extra = want['facts']
    names += ['circular blocks' if design[1] else 'independent sampling', 'retained' if design[7] else 'not retained']
    names += ['exhausted resampling space'] * extra['exhausted'] + ['truncated final block'] * extra['truncated']
    names += ['scenario horizon'] * extra['scenario'] + ['insufficient coverage'] * extra['short']
    names += ['partly available statistic'] * any(0 < d[0][1] < d[0][0] for d in got['experiment']['distributions'])
    names += ['event without valid replicates'] * any(e[1] == 0 for e in got['experiment']['events'])
    return names


REQUIRED = ['fixed plan', 'rolling plan', 'expanding plan', 'account-aware', 'fixed rule', '1 active instruments',
            '2 active instruments', 'delayed publication', 'immediate publication', 'paired capture',
            'standalone capture', 'stale endpoint rejected', 'single session', 'unequal session lengths',
            'several sessions per fold', 'passive warm-up', 'stale-held endpoint', 'stale-flat endpoint',
            'interior staleness, fresh endpoint', 'session without fresh observations', 'active zero equity',
            'both sides vary', 'passive zero equity', 'undefined return rejected', 'final active ruin',
            'final passive ruin', 'circular blocks', 'independent sampling', 'retained', 'not retained',
            'exhausted resampling space', 'truncated final block', 'scenario horizon', 'insufficient coverage',
            'partly available statistic', 'event without valid replicates']


def compare(lines, cases):
    """(counts, mismatches, errors, coverage). Invalid evidence stops the reading; its case earns nothing."""
    counts = Counter({k: 0 for k in ('executions', 'expected_executions', 'exact', 'ratios', 'digest', 'invalid',
                                     'selection', 'experiments', 'validated_experiments', 'captures',
                                     'classifications', 'verified_classifications', 'borderline_classifications',
                                     'disagreements')})
    mismatches, errors, coverage, reader = [], [], Counter(), Record(lines)
    done = 0
    for number, (case, design) in enumerate(cases):
        simulated = simulate(case)
        plain = isinstance(simulated, str)
        counts['expected_executions'] += not plain
        counts['experiments'] += not plain
        if errors:
            continue
        start = reader.at
        try:
            line = reader.lines[start] if start < len(reader.lines) else None
            if line in ('invalid', 'selection') or plain:
                require(line is not None, 'missing', 'end of output')
                require(line in ('invalid', 'selection') or line == 'STALE' or line.startswith('ACTIVE '), 'malformed', line)
                if line != simulated:
                    mismatches.append((number, 0, 'outcome', simulated if plain else 'comparison', line[:20]))
                    #  Another outcome has another layout: consume it, validated.
                    if line in ('invalid', 'selection'):
                        reader.at += 1
                    else:
                        raise Invalid('schema', line)
                else:
                    reader.at += 1
                    counts[simulated] += 1
                done += 1
                continue
            records = [read(reader, case, design, paired) for paired in (False, True)]
        except Invalid as error:
            errors.append((number, reader.at, *error.args[:1], None, error.args[1]))
            continue
        tally = Tally(number)
        for paired, got in enumerate(records):
            want = predict(case, design, simulated, bool(paired))
            if compare_record(tally, want, got, design):
                coverage.update(set(facts_of(case, design, simulated, want, got, bool(paired))))
            sampled = not isinstance(got, str) and got['experiment'] is not None
            counts['captures'] += not isinstance(got, str)
            counts['bootstraps'] += sampled
            counts['twins'] += sampled and got['twin'] is not None
            counts['replicates'] += design[4] * sampled
            #  Expected from the admitted design, not from what was compared.
            counts['classifications'] += design[4] * len(EVENTS) * (sampled and not isinstance(want, str)
                                                                    and want['experiment'] is not None)
        mismatches += tally.found
        counts.update(tally.counts)
        counts['executions'] += 1
        counts['validated_experiments'] += 1
        done += 1
    if not errors and lines[reader.at:] != ['COMPLETE']:
        errors.append((None, reader.at, 'surplus' if reader.at < len(lines) else 'missing', 'COMPLETE',
                       '\n'.join(lines[reader.at:reader.at + 1])[:80]))
    return counts, mismatches, errors, coverage, done


def design_of(rng, i, case):
    """Sampling design; most horizons equal the session count."""
    folds = None if case[3] > case[1] else plan(case[14], *case[0:3], case[4])
    count = folds[-1][2] - folds[0][1] if folds else 1
    method = i % 2
    block = rng.randint(1, 4) if method else 1
    horizon = count if i % 5 else rng.randint(1, 7)
    return (int(i % 7 != 0), method, block, horizon, rng.choice([8, 16, 32]) if i % 40 else 256, rng.randrange(2**31),
            rng.choice([0, 0, 5_000, 10_000]), int(i % 3 != 0))


def ruined(kind, last):
    """Active ruin: a $10 fee and ten A at $9 spend $100; a sale at $1 pays only its fee."""
    def day(price, trade=True):
        targets = [10, -1, 0, -1, -1, -1] if trade else [-1] * 6
        return [(t, -1, 9_000_000 if n < 3 else price, 0, 10_000_000) for n, t in enumerate(targets)]
    days = [day(12_000_000), *([day(9_000_000, False)] * 2 if last else []), day(1_000_000)]
    days += [] if last else [day(1_000_000, False)] * 2
    return (kind, 1, 3 if kind == 0 else 1, 0, 0, 0, 0, 1, 0, -100, (1000, 0, 0), (1, 2), 0, 0, days, 100_000_000)


def final_zero(kind, lag):
    """VALIDATION-013-R2 Final_Only: passive equity first reaches zero at the last observation."""
    case = list(v13.zero_passive(kind, lag, 'interior'))
    flat = [(-1, -1, 10_000_000, 0, 10_000_000)] * (5 + (lag > 0))
    case[14] = [flat, flat, flat[:-1] + [(-1, -1, 10_000_000, 0, 1)]]
    case[2] = 2 if kind == 0 else 1
    return tuple(case)


SEED = 140114
GENERATED = 1296


def campaign(total=GENERATED):
    """VALIDATION-013's v2 matrix under new draws, then every zero-equity case."""
    rng = Random(SEED)
    cases = [v13.generate_v2(rng, i) for i in range(total)]
    cases += [v13.zero_passive(kind, lag, end) for kind in range(3) for lag in (0, 60)
              for end in ('recovers', 'terminal', 'interior')]
    cases += [final_zero(kind, lag) for kind in range(3) for lag in (0, 60)]
    cases += [ruined(kind, last) for kind in range(3) for last in (False, True)]
    return [(case, design_of(rng, i, case)) for i, case in enumerate(cases)]


FULL = {'v1': len(campaign())}


def encode(item):
    case, design = item
    return ' '.join(map(str, design)) + ' ' + v13.encode(case)


def text(value):
    """Finding values as JSON scalars."""
    return value if isinstance(value, (int, float, str, type(None))) else str(value)


def judge(process, output, cases, need_coverage=True):
    lines = output.split('\n')
    if lines[-1] == '':
        lines.pop()
    counts, mismatches, errors, coverage, done = compare(lines, cases)
    if process != 0:
        errors.append((None, None, 'timeout' if process == 'timeout' else 'process', 0, process))
    if need_coverage and not mismatches:
        errors += [(None, None, 'coverage', name, 0) for name in REQUIRED if not coverage[name]]
    unchecked = counts['classifications'] - counts['verified_classifications']
    if unchecked:
        errors.append((None, None, 'unchecked', 0, unchecked))
    if errors:
        status = 'invalid'
    elif counts['executions'] < MINIMUM_EXECUTIONS or counts['executions'] != counts['expected_executions']:
        status = 'insufficient'
    else:
        status = 'mismatch' if mismatches else 'clean'
    shown = [tuple(map(text, m)) for m in mismatches]
    exact = [m for m in shown if m[2] == 'exact']
    record = {'campaign': 'v1', 'cases': len(cases), 'lines': done, **counts,
              'unchecked_classifications': unchecked, 'mismatches': len(mismatches),
              'differing_cases': len({m[0] for m in mismatches}), 'kinds': dict(Counter(m[2] for m in mismatches)),
              'first': finding(shown[0] if shown else None), 'first_exact': finding(exact[0] if exact else None),
              'evidence_errors': len(errors), 'evidence': dict(Counter(e[2] for e in errors)),
              'invalid_cases': len({e[0] for e in errors if e[0] is not None}),
              'first_error': finding(tuple(map(text, errors[0])) if errors else None), 'status': status}
    print('ORACLE-RESULT', json.dumps(record, sort_keys=True), flush=True)
    for name in REQUIRED:
        print(f'  {name}: {coverage[name]}')
    overall, code = exit_status([status])
    print('ORACLE-COMPLETE', json.dumps({'campaigns': ['v1'], 'status': overall, 'exit': code}, sort_keys=True), flush=True)
    return code


def execute(binary, cases):
    try:
        run = subprocess.run([binary, 'generated'], input='\n'.join(map(encode, cases)) + '\n', stdout=subprocess.PIPE,
                             encoding='ascii', errors='replace', timeout=900)
    except subprocess.TimeoutExpired:
        return 'timeout', ''
    return run.returncode, run.stdout


def main(binary, total=GENERATED):
    cases = campaign(total)
    return judge(*execute(binary, cases), cases)


if __name__ == '__main__':
    # Usage: oracle.py BINARY [GENERATED_CASES]
    sys.exit(main(sys.argv[1], *map(int, sys.argv[2:3])))
