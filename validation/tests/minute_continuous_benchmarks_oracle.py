# SPDX-License-Identifier: Apache-2.0
"""Independent integer oracle for VALIDATION-013. No Ada output is used as input.

Each generated case is simulated here from first principles: the
chronological plan, training at the validation costs, frozen winners, ONE
continuously funded active minute ledger (VALIDATION-011 semantics, reused
from the VALIDATION-012 oracle model) and ONE continuously funded passive
ledger over the same evaluation clock: cash, fixed shares or allocated
capital on instrument P, first present evaluation observation, all-in cash
budget sizing on the slipped close, strictly later eligible openings,
deferral without partial fills, missing openings, no liquidation, plus a
passive warm-up prefix and an independent passive publication lag.

Relative wealth, its drawdown, wins/losses/ties and streaks are computed in
exact fractions; fold attribution partitions both ledgers at the active
boundaries with carried balances as return denominators.

Records are validated structurally (declared counts, value types, domains,
finite ratios) before any value is compared. One ORACLE-RESULT JSON line per
campaign and a closing ORACLE-COMPLETE line; exit status 0 clean, 3 complete
valid evidence with a discrepancy, 4 invalid or incomplete evidence or fewer
than 1,000 validated executions.
"""
from collections import Counter
from fractions import Fraction
import json
import math
from pathlib import Path
from random import Random
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).parent))
import minute_continuous_sensitivity_oracle as v12  # noqa: E402
from minute_continuous_sensitivity_oracle import (  # noqa: E402
    BPS, TICK, UNIT, Ledger, Reader, Stop, execution_price, fee, plan, rule)
from minute_continuous_sensitivity_oracle import (  # noqa: E402
    CLEAN_STATUS, INVALID_STATUS, MINIMUM_EXECUTIONS, MISMATCH_STATUS, TOLERANCE, exit_status, finding)

SHARE = 10**8         # share ticks per share
CEILING = 1000        # passive and active share ceiling in generated cases
MICRO = 100           # USD ticks per micro-dollar (capital and passive P prices)
FUNDING = [100 * 10**8]


def funding():
    """Starting capital of the case being simulated (the V12 Ledger reads v12.CAPITAL)."""
    return FUNDING[0]


def fund(micro):
    FUNDING[0] = v12.CAPITAL = micro * MICRO


def cash_budget(budget, price, fixed, rate, limit):
    """Largest share-tick quantity whose rounded notional plus fee fits the budget."""
    if budget == 0 or budget < fixed:
        return 0
    low, high = 0, limit * SHARE
    while low < high:
        mid = low + (high - low + 1) // 2
        notional = half_even(price * mid, SHARE)
        if notional <= budget and fee(fixed, rate, notional) <= budget - notional:
            low = mid
        else:
            high = mid - 1
    return low


def half_even(numerator, denominator):
    q, r = divmod(numerator, denominator)
    if 2 * r > denominator or (2 * r == denominator and q % 2 == 1):
        q += 1
    return q


class Passive:
    """One passive account over slots (A, P), trading only P, funded once.

    A prices are in cents, P prices in micro-dollars, quantities in share ticks. Sequences are evaluation
    release ordinals (warm-up openings use sequences <= 0). Events are
    (sequence, outcome, commission, slippage), outcome 0 missing, 1
    deferred, 2 filled, one per absent slot and per settlement attempt.
    """

    def __init__(self, fixed, rate, slip, mode, value):
        self.fixed, self.rate, self.slip, self.mode, self.value = fixed * TICK, rate, slip, mode, value
        self.cash, self.shares = funding(), 0
        self.marks = [None, None]
        self.desired = self.pending = self.fill = None
        self.fees = self.slips = self.buys = self.deferrals = self.missing = self.warm_missing = 0
        self.events, self.rows = [], []

    def opening(self, seq, prices):
        for price in prices:
            if not price:
                if seq <= 0:
                    self.warm_missing += 1
                else:
                    self.missing += 1
                    self.events.append((seq, 0, 0, 0))
        price = prices[1]
        if not price or self.pending is None:
            return
        origin, target = self.pending
        raw = price * MICRO
        exe = execution_price(raw, True, self.slip)
        qty = target - self.shares
        notional = half_even(exe * qty, SHARE)
        cost = fee(self.fixed, self.rate, notional)
        if notional + cost > self.cash:
            self.deferrals += 1
            self.events.append((seq, 1, 0, 0))
            return
        slip = abs(notional - half_even(raw * qty, SHARE))
        self.cash -= notional + cost
        self.fees += cost
        self.slips += slip
        self.buys += 1
        self.shares, self.pending = target, None
        self.fill = (seq, origin, qty, exe, notional, cost, slip)
        self.events.append((seq, 2, cost, slip))

    def release(self, seq, prices):
        """Value an evaluation release (seq >= 1); select on the first present P close."""
        held = flat = 0
        for slot, price in enumerate(prices):
            if price:
                self.marks[slot] = price
            elif self.marks[slot] is not None and seq >= 1:
                if slot == 1 and self.shares:
                    held += 1
                else:
                    flat += 1
        if seq <= 0:
            return
        value = half_even(self.marks[1] * MICRO * self.shares, SHARE) if self.shares else 0
        self.rows.append((self.cash + value, held, flat))
        if self.mode and self.desired is None and prices[1]:
            if self.mode == 1:
                target = self.value * SHARE
            else:
                budget = funding() // BPS * self.value + funding() % BPS * self.value // BPS
                close = execution_price(prices[1] * MICRO, True, self.slip)
                target = cash_budget(budget, close, self.fixed, self.rate, CEILING)
            self.desired = (seq, target)
            self.pending = (seq, target) if target != self.shares else None


def play_passive(book, days, lag, warm_days):
    """Openings precede releases at equal instants; lag delays releases only.

    Warm-up days update marks only; they never decide or value.
    """
    seq = -sum(len(d) for d in warm_days)
    for day in [*warm_days, *days]:
        agenda = sorted((60 * (i + phase) + phase * lag, phase, i) for i in range(len(day)) for phase in (0, 1))
        for _, phase, i in agenda:
            _, a, _, p = day[i]
            if phase == 0:
                book.opening(seq + i + 1, (a, p))
            else:
                book.release(seq + i + 1, (a, p))
        seq += len(day)


def view(points):
    """Paired path statistics over (index, active, passive) in exact integers.

    Relative wealth is active/passive equity (common funding cancels); its
    drawdown tracks the running relative high, never absolute drawdowns.
    """
    a_prev = p_prev = funding()
    wins = losses = ties = undefined = streak_w = streak_l = run_w = run_l = 0
    peak_a = peak_p = funding()
    peak = best_peak = trough = recovery = 0
    worst = Fraction(0)
    available = True
    for index, x, y in points:
        if a_prev == 0 or p_prev == 0:
            undefined += 1
            run_w = run_l = 0
        else:
            num = x * p_prev - y * a_prev
            run_w = run_w + 1 if num > 0 else 0
            run_l = run_l + 1 if num < 0 else 0
            if run_w:
                wins += 1
                streak_w = max(streak_w, run_w)
            elif run_l:
                losses += 1
                streak_l = max(streak_l, run_l)
            else:
                ties += 1
        a_prev, p_prev = x, y
        if y == 0:
            available = False
        elif available:
            den = y * peak_a
            loss = den - x * peak_p
            if loss <= 0:
                if trough and not recovery:
                    recovery = index
                if loss < 0:
                    peak, peak_a, peak_p = index, x, y
            elif Fraction(loss, den) > worst:
                worst, best_peak, trough, recovery = Fraction(loss, den), peak, index, 0
    if not available:
        return [len(points), undefined, wins, losses, ties, streak_w, streak_l, 0, 0.0, 0, 0, 0]
    return [len(points), undefined, wins, losses, ties, streak_w, streak_l, 1, float(worst), best_peak, trough,
            recovery]


def metric(numerator, denominator):
    return [0, 0.0] if denominator == 0 else [1, float(Fraction(numerator, denominator))]



def counters(book):
    """Cumulative active counters of the VALIDATION-012 ledger model."""
    return (book.fees, book.slips, book.buys, book.sells, book.deferrals, book.missing, book.held, book.flat)


def side(entry, exit_, delta):
    return [entry, exit_, exit_ - entry, *delta, *metric(exit_ - entry, entry)]


def passive_delta(pas, first, last):
    events = [e for e in pas.events if first <= e[0] <= last]
    rows = pas.rows[first - 1:last]
    return [sum(e[2] for e in events), sum(e[3] for e in events), sum(e[1] == 2 for e in events), 0,
            sum(e[1] == 1 for e in events), sum(e[1] == 0 for e in events),
            sum(r[1] for r in rows), sum(r[2] for r in rows)]


def warm_releases(days, live_first, passive_warm):
    return sum(len(d) for d in days[live_first - passive_warm:live_first])


def simulate(case):
    """(folds, winners, active ledger, per-fold (first, last, sessions, delta, cancelled), passive) or a string."""
    (kind, train, test, warm, short, lag, aware, width, threshold, minimum, cost, policy, passive_warm,
     passive_lag, days, capital) = case
    fund(capital)
    if warm > train:
        return 'invalid'
    folds = plan(days, kind, train, test, short)
    if folds is None:
        return 'invalid'
    a_days = [[(t, a, b) for t, a, b, _ in day] for day in days]
    winners = []
    for left, first, _ in folds:
        profits = [Ledger(*cost, width).play(a_days[left:first], lag, rule(c == 1, aware, threshold)) - funding()
                   for c in (1, 2)]
        eligible = [c for c in (1, 2) if profits[c - 1] >= minimum * UNIT]
        if not eligible:
            return 'selection'
        winners.append(max(eligible, key=lambda c: (profits[c - 1], -c)))
    if passive_lag != lag:
        return 'clock'
    book = Ledger(*cost, width)
    parts = []
    for n, ((_, first, end), winner) in enumerate(zip(folds, winners), 1):
        start, before = book.n + 1, counters(book)
        book.play(a_days[first:end], lag, rule(winner == 1, aware, threshold))
        delta = [x - y for x, y in zip(counters(book), before)]
        parts.append((start, book.n, end - first, delta, int(n < len(folds) and book.pending is not None)))
    live_first, live_last = folds[0][1], folds[-1][2]
    passive_warm = min(passive_warm, live_first)
    pas = Passive(*cost, *policy)
    play_passive(pas, days[live_first:live_last], passive_lag, days[live_first - passive_warm:live_first])
    ends, total = [], 0
    for d in range(live_first, live_last):
        total += len(days[d])
        ends.append(total)
    return folds, winners, book, parts, pas, ends, warm_releases(days, live_first, passive_warm)



def predict(case):
    simulated = simulate(case)
    if isinstance(simulated, str):
        return [simulated]
    folds, winners, book, parts, pas, ends, shift = simulated
    active = [row[2] for row in book.rows]
    passive = [r[0] for r in pas.rows]
    final_a, final_p = active[-1], passive[-1]
    out = [len(folds), *winners, final_a, final_p, final_a - final_p, float(Fraction(final_a - final_p, funding())),
           *metric(final_a, final_p), *metric(final_a - final_p, final_p)]
    out += view([(i + 1, a, p) for i, (a, p) in enumerate(zip(active, passive))])
    out += view([(e, active[e - 1], passive[e - 1]) for e in ends])
    out.append(int(pas.desired is not None))
    if pas.desired is not None:
        out += [pas.desired[0] + shift, pas.desired[1]]
    out.append(int(pas.fill is not None))
    if pas.fill is not None:
        seq, origin, qty, exe, notional, cost, slip = pas.fill
        out += [seq + shift, origin + shift, qty, exe, notional, cost, slip]
    out += [int(pas.pending is not None), pas.shares, pas.cash, pas.fees, pas.slips, pas.buys, 0, pas.deferrals,
            pas.missing + pas.warm_missing, 1]
    for a, (p, held, flat) in zip(active, pas.rows):
        out += [a, p, held, flat]
    out += ends
    entry_a = entry_p = funding()
    decided = pas.desired[0] if pas.desired else 0
    bought = pas.fill[0] if pas.fill else 0
    wanted = pas.desired is not None and pas.desired[1] != 0
    for first, last, sessions, delta, cancelled in parts:
        exit_a, exit_p = active[last - 1], passive[last - 1]
        out += [first, last, sessions, *side(entry_a, exit_a, delta),
                *side(entry_p, exit_p, passive_delta(pas, first, last)), (exit_a - entry_a) - (exit_p - entry_p)]
        if entry_a and entry_p:
            out += [1, float(Fraction(exit_a - entry_a, entry_a) - Fraction(exit_p - entry_p, entry_p))]
        else:
            out += [0, 0.0]
        out += [cancelled, int(first <= decided <= last), int(first <= bought <= last),
                int(wanted and 1 <= decided < first and (bought == 0 or bought >= first)),
                int(wanted and 1 <= decided <= last and (bought == 0 or bought > last))]
        entry_a, entry_p = exit_a, exit_p

    def locate(index):
        return next((k for k, (f, l, *_) in enumerate(parts, 1) if f <= index <= l), 0)
    out += [shift, pas.warm_missing, locate(decided) if decided else 0, locate(bought)]
    return out



def encode(case):
    (kind, train, test, warm, short, lag, aware, width, threshold, minimum, cost, policy, passive_warm,
     passive_lag, days, capital) = case
    fields = [kind, train, test, warm, short, lag, aware, width, threshold, minimum, len(days), *cost, *policy,
              passive_warm, passive_lag, capital]
    for day in days:
        fields.append(len(day))
        for row in day:
            fields += row
    return ' '.join(map(str, fields))


def generate(rng, i):
    """Deterministic case: plan geometry, costs, policy, missing bars, lags, warm-up."""
    width = 1 + (i % 4 == 0)
    cost = (rng.choice([0, 0, 1, 25, 100, 600, 9500]), rng.choice([0, 0, 3, 50]), rng.choice([0, 0, 7, 100, 333]))
    mode = i % 3
    value = rng.choice([1, 2, 4, 5, 10, 20]) if mode == 1 else rng.choice([0, 2500, 5000, 9999, 10000])
    days = []
    for _ in range(6):
        day = []
        for _ in range(rng.randint(2, 6)):
            target = rng.choice([-1, -1, 0, 1, 2, 4, 8, 10])
            a = rng.choice([0, 500, 801, 999, 1000, 1333, 1800])
            b = rng.choice([0, 2500, 10000]) if width == 2 else 0
            p = rng.choice([0, 0, 9_000_000, 10_000_000, 10_010_000, 9_999_999, 12_345_678, 49_990_003])
            day.append((target, a, b, p))
        days.append(day)
    if i % 13 == 0:
        days[3] = [(-1, 0, 0, 0)] * 3
    if i % 11 == 5:
        # Exact zero active equity: a $10 fee, ten A bought at $9 and sold at
        # $1 leaves nothing, so later active fold returns are unavailable.
        def day(exit_price):
            p = rng.choice([9_000_000, 10_000_000])
            return [(10, 900, 2500, p), (-1, 900, 2500, p), (0, 900, 2500, p), *[(-1, exit_price, 2500, p)] * 3]
        train = rng.randint(1, 2)
        days = [day(1200)] * train + [day(100)] * (6 - train)
        cost = (1000, 0, 0)
    lag = rng.choice([0, 0, 60, 120])
    # Mostly matching clocks; a few deliberate mismatches must be rejected.
    passive_lag = lag if i % 29 else (lag + 60) % 180
    return (i % 3, rng.randint(1, 3), rng.randint(1, 2), rng.choice([0, 0, 1]), rng.randrange(3), lag,
            int(i % 2 == 1), width, rng.choice([0, 3000, 6000, 9000]), 1000 if i % 17 == 0 else -100,
            cost, (mode, value), rng.choice([0, 0, 1, 2]), passive_lag, days,
            100_000_000 if i % 4 else rng.choice([100_003_700, 99_999_999, 123_456_789]))



OUTCOMES = (['invalid'], ['selection'], ['clock'])
EXPECTED_OUTCOMES = {'invalid', 'selection', 'clock'}


def layout(reader, case):
    """Read one record of the generated schema, driven by its declared counts.

    Record: fold count, winners; active and passive final equity, excess
    profit, excess return, terminal wealth and cumulative return (flag,
    ratio); release then session view (count, undefined, wins, losses,
    ties, two streaks, drawdown flag and ratio, peak, trough, recovery);
    passive decision (flag [, origin, target]); fill (flag [, sequence,
    origin, quantity, price, notional, commission, slippage]); unresolved
    flag, shares, cash, commissions, slippage, buys, sells, deferrals,
    missing, passive runs; per release (active, passive, stale held, stale
    flat); per session its last evaluation; per fold (first, last,
    sessions, active side, passive side, excess profit, excess return,
    cancelled, four flags); diagnostics (warm-up releases, warm-up
    missing, decision fold, acquisition fold). Optional segments are
    declared by their flags, so a fault may change the layout; only the
    flags themselves are then compared.
    """
    simulated = simulate(case)
    folds, rows, sessions = len(simulated[0]), len(simulated[2].rows), len(simulated[5])
    item, flag = reader.item, (lambda: reader.item(low=0, high=1, count=True))

    def metric_item():
        return [item(low=0, high=1), item(True)]

    def view_item(count):
        return [item(low=count, high=count, kind='schema'), *(item(low=0) for _ in range(6)), *metric_item(),
                item(low=0), item(low=0), item(low=0)]

    def side_item():
        return [item(low=0), item(low=0), item(), item(low=0), item(low=0), *(item(low=0) for _ in range(6)),
                *metric_item()]
    try:
        head = [item(low=folds, high=folds, count=True, kind='schema')] + [item(low=1, high=2) for _ in range(folds)]
        head += [item(low=0), item(low=0), item(), item(True), *metric_item(), *metric_item()]
        head += view_item(rows) + view_item(sessions)
        decision = flag()
        chosen = [item(low=1), item(low=0)] if decision[1] else []
        fill = flag()
        filled = [item(low=1), item(low=1), item(low=1), item(low=1), item(low=0), item(low=0), item(low=0)] \
            if fill[1] else []
        body = [item(low=0, high=1), item(low=0), item(low=0), item(low=0), item(low=0), item(low=0, high=1),
                item(low=0, high=0), item(low=0), item(low=0), item(low=1, high=1)]
        for _ in range(rows):
            body += [item(low=0), item(low=0), item(low=0, high=1), item(low=0, high=2)]
        body += [item(low=1, high=rows) for _ in range(sessions)]
        for _ in range(folds):
            body += [item(low=1, high=rows), item(low=1, high=rows), item(low=1), *side_item(), *side_item(),
                     item(), *metric_item(), item(low=0), *(item(low=0, high=1) for _ in range(4))]
        body += [item(low=0), item(low=0), item(low=0, high=folds), item(low=0, high=folds)]
    except Stop:
        return None
    if reader.at < len(reader.values):
        reader.errors.append((reader.at, 'surplus', f'{len(reader.values) - reader.at} extra fields'))
    # Optional payloads may legitimately differ in length under a fault;
    # their presence flags are compared exactly, then the common prefix.
    return [head, [decision], chosen, [fill], filled, body]



def compare(lines, cases):
    """Validate and compare every case; never stop at the first difference.

    Executions and comparisons are credited only for records whose prediction
    and output are both completely valid. A record with any invalid value
    contributes no discrepancy at all.
    """
    counts = {'executions': 0, 'expected_executions': 0, 'exact': 0, 'ratios': 0, 'invalid': 0, 'selection': 0,
              'clock': 0, 'experiments': 0, 'validated_experiments': 0}
    mismatches, errors = [], []
    for i, case in enumerate(cases):
        want = predict(case)
        line = lines[i] if i < len(lines) else None
        fields = None if line is None else line.split()
        if isinstance(want[0], str):
            if fields is None:
                errors.append((i, None, 'missing', want[0], None))
            elif fields == want:
                counts[want[0]] += 1
            elif fields in OUTCOMES:
                mismatches.append((i, 0, 'outcome', want[0], fields[0]))
            else:
                errors.append((i, 0, 'malformed', want[0], line[:80]))
            continue
        counts['expected_executions'] += 1
        counts['experiments'] += 1
        expected = Reader(want, observed=False)
        wanted = layout(expected, case)
        found = [(i, field, kind, raw, None) for field, kind, raw in expected.errors]
        if fields is None:
            errors += found + [(i, None, 'missing', 'comparison', None)]
            continue
        if fields in OUTCOMES:
            errors += found
            mismatches.append((i, 0, 'outcome', 'comparison', fields[0]))
            continue
        reader = Reader(fields, observed=True)
        got = layout(reader, case)
        found += [(i, field, kind, None, raw) for field, kind, raw in reader.errors]
        if found or wanted is None or got is None:
            errors += found
            continue
        for want_segment, got_segment in zip(wanted, got):
            for (_, value, ratio), (field, observed, _) in zip(want_segment, got_segment):
                if ratio:
                    counts['ratios'] += 1
                    if not abs(observed - value) < TOLERANCE:
                        mismatches.append((i, field, 'ratio', value, observed))
                else:
                    counts['exact'] += 1
                    if observed != value:
                        mismatches.append((i, field, 'exact', value, observed))
        counts['executions'] += 1
        counts['validated_experiments'] += 1
    for i in range(len(cases), len(lines)):
        errors.append((i, None, 'surplus', None, lines[i][:80]))
    return counts, mismatches, errors


def folds_entries(book, parts):
    equity = [row[2] for row in book.rows]
    return [(first, funding() if first == 1 else equity[first - 2]) for first, *_ in parts]


def coverage(cases):
    """Classify simulated behavior so the generated matrix cannot silently narrow."""
    seen = set()
    for case in cases:
        simulated = simulate(case)
        if isinstance(simulated, str):
            seen.add(simulated)
            continue
        folds, _, book, parts, pas, _, shift = simulated
        seen.update({('kind', case[0]), ('mode', case[11][0]), ('aware', case[6]), ('width', case[7]),
                     ('lag', case[5] > 0), ('passive-warm', shift > 0), ('folds', min(len(folds), 2))})
        seen.update(('passive-event', e[1]) for e in pas.events)
        if pas.warm_missing:
            seen.add('warm-missing')
        if pas.fill and len(parts) > 1 and pas.fill[0] > parts[0][1] and pas.desired[0] <= parts[0][1]:
            seen.add('cross-boundary')
        if pas.desired and pas.pending is not None:
            seen.add('unresolved-eof')
        if pas.fill and pas.fill[3] % TICK:
            seen.add('off-cent-price')
        if case[11][0] == 2 and (funding() % BPS) * case[11][1] % BPS:
            seen.add('non-round-budget')
        if pas.fill and pas.fill[2] % SHARE:
            seen.add('fractional')
        if any(r[1] for r in pas.rows):
            seen.add('stale-held')
        if any(r[2] for r in pas.rows):
            seen.add('stale-flat')
        if pas.desired and pas.desired[1] == 0:
            seen.add('zero-target')
        if case[10][0] or case[10][1]:
            seen.add('commission')
        if case[10][2]:
            seen.add('slippage')
        if any(row[2] == 0 for row in book.rows[:-1]) and any(not entry for *_, entry in folds_entries(book, parts)):
            seen.add('zero-active-entry')
    required = {'invalid', 'selection', 'clock', 'cross-boundary', 'unresolved-eof', 'fractional', 'stale-held',
                'stale-flat', 'zero-target', 'commission', 'slippage', 'warm-missing', ('passive-event', 0),
                ('passive-event', 1), ('passive-event', 2), ('mode', 0), ('mode', 1), ('mode', 2), ('kind', 0),
                ('kind', 1), ('kind', 2), ('aware', 1), ('width', 2), ('lag', True), ('passive-warm', True),
                ('folds', 1), ('folds', 2), 'zero-active-entry', 'off-cent-price', 'non-round-budget'}
    missing = required - seen
    assert not missing, missing
    return seen


def run_campaign(binary, cases):
    try:
        result = subprocess.run([binary, 'generated'], input='\n'.join(map(encode, cases)) + '\n',
                                stdout=subprocess.PIPE, encoding='ascii', errors='replace', timeout=900)
    except subprocess.TimeoutExpired:
        return [], 'timeout'
    return result.stdout.splitlines(), result.returncode


def status_of(counts, mismatches, errors):
    if errors:
        return 'invalid'
    if counts['executions'] < MINIMUM_EXECUTIONS or counts['executions'] != counts['expected_executions']:
        return 'insufficient'
    return 'mismatch' if mismatches else 'clean'


def report(campaign, cases, lines, counts, mismatches, errors):
    exact = [m for m in mismatches if m[2] == 'exact']
    record = {'campaign': campaign, 'cases': len(cases), 'lines': len(lines), **counts,
              'mismatches': len(mismatches), 'differing_cases': len({m[0] for m in mismatches}),
              'first': finding(mismatches[0] if mismatches else None),
              'first_exact': finding(exact[0] if exact else None),
              'evidence_errors': len(errors), 'evidence': dict(sorted(Counter(e[2] for e in errors).items())),
              'invalid_cases': len({e[0] for e in errors if e[0] is not None}),
              'first_error': finding(errors[0] if errors else None),
              'status': status_of(counts, mismatches, errors)}
    print('ORACLE-RESULT', json.dumps(record, sort_keys=True), flush=True)
    return record


SEED = 130013
FULL_CASES = 1300


def campaign(total):
    rng = Random(SEED)
    return [generate(rng, i) for i in range(total)]


def main(binary, total):
    cases = campaign(total)
    coverage(cases)
    lines, process = run_campaign(binary, cases)
    counts, mismatches, errors = compare(lines, cases)
    if process != 0:
        errors.append((None, None, 'timeout' if process == 'timeout' else 'process', 0, process))
    record = report('v1', cases, lines, counts, mismatches, errors)
    print('minute continuous benchmarks oracle:', counts, f'{len(mismatches)} mismatches,',
          f'{len(errors)} evidence errors', record['evidence'])
    overall, code = exit_status([record['status']])
    print('ORACLE-COMPLETE', json.dumps({'campaigns': ['v1'], 'status': overall, 'exit': code}, sort_keys=True),
          flush=True)
    return code


if __name__ == '__main__':
    # Usage: oracle.py BINARY [CASES]
    sys.exit(main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else FULL_CASES))
