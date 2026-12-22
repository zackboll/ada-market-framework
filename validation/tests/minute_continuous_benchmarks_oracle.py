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

Two deterministic campaigns: v1 (seed 130013, 1,300 cases, unchanged), whose
plan kind and policy share one index, and v2 (seed 130113, 1,296 generated
plus 18 zero-passive-equity cases), which crosses plan kind, policy, strategy
mode, active width, publication lag and passive warm-up.

Records are validated structurally (declared counts, value types, domains
implied by the admitted geometry, count identities, finite ratios) before any
value is compared; an impossible record is invalid evidence, a possible but
wrong value is a discrepancy. One ORACLE-RESULT JSON line per campaign and a
closing ORACLE-COMPLETE line; exit status 0 clean, 3 complete valid evidence
with a discrepancy, 4 invalid or incomplete evidence, an uncovered v2 cell or
fewer than 1,000 validated executions in either campaign.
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
            a, p = day[i][-3], day[i][-1]     # same columns in both row formats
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


class Traded:
    """One funded active account over one or two traded instruments (v2).

    Prices are micro-dollars, quantities whole shares. At each opening gaps
    are recorded, then sales settle, then purchases, each in slot order.
    An account-aware rule sizes every target from one cash snapshot.
    """

    def __init__(self, fixed, rate, slip, width):
        self.fixed, self.rate, self.slip, self.width = fixed * TICK, rate, slip, width
        self.cash, self.n, self.rows = funding(), 0, []
        self.shares, self.marks, self.pending = [0] * width, [None] * width, [None] * width
        self.fills = [0] * width
        self.fees = self.slips = self.buys = self.sells = self.deferrals = self.missing = self.held = self.flat = 0

    def settle(self, slot, price):
        delta = self.pending[slot] - self.shares[slot]
        raw, qty = price * MICRO, abs(delta)
        notional = execution_price(raw, delta > 0, self.slip) * qty
        cost = fee(self.fixed, self.rate, notional)
        after = self.cash - cost + (notional if delta < 0 else -notional)
        if after < 0:
            self.deferrals += 1
            return
        self.cash = after
        self.fees += cost
        self.slips += abs(notional - raw * qty)
        self.buys += delta > 0
        self.sells += delta < 0
        self.fills[slot] += 1
        self.shares[slot], self.pending[slot] = self.pending[slot], None

    def opening(self, prices):
        self.missing += sum(not price for price in prices)
        for buying in (False, True):
            for slot, price in enumerate(prices):
                if price and self.pending[slot] is not None and (self.pending[slot] > self.shares[slot]) == buying:
                    self.settle(slot, price)

    def release(self, prices, wants, active, floor):
        self.n += 1
        for slot, price in enumerate(prices):
            if price:
                self.marks[slot] = price
            elif self.marks[slot] is not None:
                self.held += self.shares[slot] > 0
                self.flat += self.shares[slot] == 0
        equity = self.cash + sum(m * MICRO * s for m, s in zip(self.marks, self.shares) if s)
        self.rows.append((self.cash, None, equity))
        cash = self.cash
        for slot, (price, want) in enumerate(zip(prices, wants)):
            if active and price and want >= 0:
                target = want // 2 if floor is not None and cash < floor and want > 0 else want
                self.pending[slot] = None if target == self.shares[slot] else target

    def play(self, days, lag, active, floor):
        """FLOOR is the account-aware cash threshold in ticks, or None for a fixed rule."""
        self.pending = [None] * self.width
        for day in days:
            agenda = sorted((60 * (i + phase) + phase * lag, phase, i) for i in range(len(day)) for phase in (0, 1))
            for _, phase, i in agenda:
                wants, prices = day[i][:self.width], day[i][2:2 + self.width]
                if phase:
                    self.release(prices, wants, active, floor)
                else:
                    self.opening(prices)
        return self.rows[-1][2] if self.rows else funding()


def supplemental(case):
    """v2 rows are (target A, target B, price A, price B, price P); v1 rows have four fields."""
    return len(case[14][0][0]) == 5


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
    if supplemental(case):
        a_days, floor, new = days, threshold * TICK if aware else None, Traded

        def play(ledger, span, active):
            return ledger.play(span, lag, active, floor)
    else:
        a_days, new = [[(t, a, b) for t, a, b, _ in day] for day in days], Ledger

        def play(ledger, span, active):
            return ledger.play(span, lag, rule(active, aware, threshold))

    def waiting(ledger):
        targets = ledger.pending if isinstance(ledger.pending, list) else [ledger.pending]
        return sum(target is not None for target in targets)
    winners = []
    for left, first, _ in folds:
        profits = [play(new(*cost, width), a_days[left:first], c == 1) - funding() for c in (1, 2)]
        eligible = [c for c in (1, 2) if profits[c - 1] >= minimum * UNIT]
        if not eligible:
            return 'selection'
        winners.append(max(eligible, key=lambda c: (profits[c - 1], -c)))
    if passive_lag != lag:
        return 'clock'
    book = new(*cost, width)
    parts = []
    for n, ((_, first, end), winner) in enumerate(zip(folds, winners), 1):
        start, before = book.n + 1, counters(book)
        play(book, a_days[first:end], winner == 1)
        delta = [x - y for x, y in zip(counters(book), before)]
        parts.append((start, book.n, end - first, delta, waiting(book) if n < len(folds) else 0))
    live_first, live_last = folds[0][1], folds[-1][2]
    passive_warm = min(passive_warm, live_first)
    pas = Passive(*cost, *policy)
    play_passive(pas, days[live_first:live_last], passive_lag, days[live_first - passive_warm:live_first])
    ends, total = [], 0
    for d in range(live_first, live_last):
        total += len(days[d])
        ends.append(total)
    return folds, winners, book, parts, pas, ends, warm_releases(days, live_first, passive_warm)



def predict(case, simulated=None):
    simulated = simulate(case) if simulated is None else simulated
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
    if supplemental(case):
        out += book.fills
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


# Largest values of the types the driver prints, which bound a field even where
# the Ada component behind it is wider. Every other integer is a Natural
# ordinal, count or flag with a tighter bound from the admitted geometry.
AMOUNT = 10**37 - 1       # Backtest.Money.Amount'Last: all money but the fold excess
INT64 = 2**63 - 1         # Long_Long_Integer'Last: the fold excess, an Exact_Change printed through it
PRICE = 10**18 - 1        # Bars.Price'Last in USD ticks
PASSIVE_WIDTH = 2         # the passive replay holds P and A


def geometry(case):
    """(session endpoints, fold (first, last, sessions)) in evaluation ordinals.

    Derived from the admitted days and plan alone, never from a ledger. The
    folds of a plan are adjacent runs of whole days, and each evaluated day
    is one session.
    """
    days = case[14]
    ends, folds, last = [], [], 0
    for _, start, stop in plan(days, *case[0:3], case[4]):
        first = last + 1
        for day in days[start:stop]:
            last += len(day)
            ends.append(last)
        folds.append((first, last, stop - start))
    return ends, folds


def layout(reader, case, simulated):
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
    missing, decision fold, acquisition fold); v2 only, active fills per
    instrument. Optional segments are declared by their flags, so a fault
    may change the layout; only the flags themselves are then compared.

    Bounds come from the admitted geometry (folds, releases, sessions,
    warm-up, widths) and the printed Ada types, never from predicted results.
    A value outside them, or counts that contradict each other, cannot come
    from any completed comparison and is a 'domain' or 'schema' error. The
    evaluation count, session endpoints and fold ranges and session counts
    are fixed by the admitted plan, so they must equal it: no session can be
    split, repeated, omitted or moved to another fold. A possible but wrong
    value stays a discrepancy: in particular, whether a return is available
    and whether money adds up are compared, not assumed.

    Returns (segments, facts); facts describe the record for coverage.
    """
    admitted_ends, admitted_folds = geometry(case)
    folds, rows, sessions, warm = len(admitted_folds), admitted_ends[-1], len(admitted_ends), simulated[6]
    width, item = case[7], reader.item

    def fixed(value):
        """A value the admitted geometry determines completely."""
        return item(low=value, high=value, kind='schema')

    def flag(count=False):
        return item(low=0, high=1, count=count)

    def number(high, low=0):
        return item(low=low, high=high)

    def money(low=0):
        return item(low=low, high=AMOUNT)

    def require(condition, at, kind='domain'):
        """Relation between values already read; meaningless after an invalid value."""
        if not reader.errors and not condition():
            reader.errors.append((at[0], kind, reader.values[at[0]]))

    def metric_item(low=None, high=None):
        available, ratio = flag(), item(True, low=low, high=high)
        require(lambda: available[1] or ratio[1] == 0.0, ratio)
        return [available, ratio]

    def view_item(points):
        """One clock, observed at the evaluation ordinals POINTS."""
        count = len(points)
        out = [fixed(count), *(number(count) for _ in range(6)),
               *metric_item(0.0, 1.0), *(number(rows) for _ in range(3))]
        _, undefined, wins, losses, ties, up, down, available, loss, peak, trough, recovery = out
        require(lambda: wins[1] + losses[1] + ties[1] == count - undefined[1], undefined)
        for streak, total in ((up, wins), (down, losses)):
            require(lambda s=streak, t=total: s[1] <= t[1] and (s[1] > 0) == (t[1] > 0), streak)
        require(lambda: available[1] or peak[1] == trough[1] == recovery[1] == 0, trough)
        require(lambda: (trough[1] > 0) == (loss[1] > 0.0), trough)
        require(lambda: peak[1] < trough[1] or peak[1] == trough[1] == 0, peak)
        require(lambda: recovery[1] == 0 or 0 < trough[1] < recovery[1], recovery)
        for location in (peak, trough, recovery):
            require(lambda at=location: at[1] == 0 or at[1] in points, location)
        return out

    def side_item(length, slots, passive):
        out = [money(), money(), money(-AMOUNT), money(), money(), number(1 if passive else length * slots),
               number(0 if passive else length * slots), *(number(length * slots) for _ in range(4)),
               *metric_item(-1.0)]
        buys, sells, deferrals, missing, held, flat = out[5:11]
        require(lambda: buys[1] + sells[1] + deferrals[1] + missing[1] <= length * slots, buys)
        require(lambda: held[1] + flat[1] <= length * slots, held)
        return out
    try:
        head = [item(low=folds, high=folds, count=True, kind='schema')] + [number(2, 1) for _ in range(folds)]
        head += [money(), money(), money(-AMOUNT), item(True), *metric_item(0.0), *metric_item(-1.0)]
        head += view_item(range(1, rows + 1)) + view_item(admitted_ends)
        decision = flag(True)
        chosen = [number(warm + rows, warm + 1), number(CEILING * SHARE)] if decision[1] else []
        fill = flag(True)
        require(lambda: decision[1] or not fill[1], fill)
        filled = [number(warm + rows, warm + 2), number(warm + rows, warm + 1), number(CEILING * SHARE, 1),
                  number(PRICE, 1), money(), money(), money()] if fill[1] else []
        if filled:
            require(lambda: filled[1][1] < filled[0][1], filled[0])
        unresolved, shares, *_, buys, sells, deferrals, missing, _ = body = [
            flag(), number(CEILING * SHARE), money(), money(), money(), number(1), number(0), number(rows),
            number(PASSIVE_WIDTH * (warm + rows)), item(low=1, high=1)]
        require(lambda: buys[1] == fill[1], buys)
        require(lambda: (shares[1] > 0) == (fill[1] == 1), shares)
        require(lambda: decision[1] and not fill[1] or not unresolved[1], unresolved)
        equities = []
        for _ in range(rows):
            line = [money(), money(), number(1), number(PASSIVE_WIDTH)]
            require(lambda ln=line: ln[2][1] + ln[3][1] <= PASSIVE_WIDTH, line[2])
            equities.append(line[1][1])
            body += line
        body += [fixed(end) for end in admitted_ends]
        refused, entering, leaving = [], [], []       # per fold: passive deferrals, pending at entry and at exit
        for first, last, days in admitted_folds:
            length = last - first + 1
            body += [fixed(first), fixed(last), fixed(days), *side_item(length, width, False)]
            passive = side_item(length, PASSIVE_WIDTH, True)
            flags = [item(low=-INT64 - 1, high=INT64), *metric_item(), number(width), *(flag() for _ in range(4))]
            body += passive + flags
            refused.append(passive[7][1])
            entering.append(flags[-2][1])
            leaving.append(flags[-1][1])
        notes = [number(warm), number(PASSIVE_WIDTH * warm), number(folds), number(folds)]
        require(lambda: (notes[2][1] > 0) == (decision[1] == 1), notes[2])
        require(lambda: (notes[3][1] > 0) == (fill[1] == 1) and notes[2][1] <= (notes[3][1] or folds), notes[3])
        body += notes
        traded = [number(rows) for _ in range(width)] if supplemental(case) else []
        body += traded
    except Stop:
        return None
    if reader.at < len(reader.values):
        reader.errors.append((reader.at, 'surplus', f'{len(reader.values) - reader.at} extra fields'))
    if reader.errors:
        return None
    decided, bought = notes[2][1], notes[3][1]       # folds, from 1; zero if absent
    crossed = [bool(leaving[k] and entering[k + 1]) for k in range(folds - 1)]
    late = bool(filled) and bought > decided
    # Refused in a fold the target then left still pending, and filled later.
    before = late and any(refused[k] and crossed[k] for k in range(decided - 1, bought - 1))
    facts = {'fractional': bool(filled) and filled[2][1] % SHARE != 0,
             'carried': any(crossed), 'deferred-late': late and deferrals[1] > 0, 'deferred-before': before,
             'deferred-after': late and refused[bought - 1] > 0 and not any(refused[:bought - 1]),
             'zero-passive': 0 in equities,
             'recovery': any(a == 0 < b for a, b in zip(equities, equities[1:])),
             'warm-up': notes[0][1] > 0, 'fills': [n[1] for n in traded]}
    # Optional payloads may legitimately differ in length under a fault;
    # their presence flags are compared exactly, then the common prefix.
    return [head, [decision], chosen, [fill], filled, body], facts


def compare(lines, cases):
    """Validate and compare every case; never stop at the first difference.

    Also returns the observed facts of each validated record, None elsewhere.

    Executions and comparisons are credited only for records whose prediction
    and output are both completely valid. A record with any invalid value
    contributes no discrepancy at all.
    """
    counts = {'executions': 0, 'expected_executions': 0, 'exact': 0, 'ratios': 0, 'invalid': 0, 'selection': 0,
              'clock': 0, 'experiments': 0, 'validated_experiments': 0}
    mismatches, errors, facts = [], [], [None] * len(cases)
    for i, case in enumerate(cases):
        simulated = simulate(case)
        want = predict(case, simulated)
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
        wanted = layout(expected, case, simulated)
        found = [(i, field, kind, raw, None) for field, kind, raw in expected.errors]
        if fields is None:
            errors += found + [(i, None, 'missing', 'comparison', None)]
            continue
        if fields in OUTCOMES:
            errors += found
            mismatches.append((i, 0, 'outcome', 'comparison', fields[0]))
            continue
        reader = Reader(fields, observed=True)
        got = layout(reader, case, simulated)
        found += [(i, field, kind, None, raw) for field, kind, raw in reader.errors]
        if found or wanted is None or got is None:
            errors += found
            continue
        facts[i] = got[1]
        for want_segment, got_segment in zip(wanted[0], got[0]):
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
    return counts, mismatches, errors, facts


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


def run_campaign(binary, mode, cases):
    try:
        result = subprocess.run([binary, mode], input='\n'.join(map(encode, cases)) + '\n',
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


SEED_V2 = 130113
AXES = (3, 3, 2, 2, 2, 2)     # plan kind, policy, account-aware, width, lagged, passive warm-up
CELLS = math.prod(AXES)
FULL_V2 = 9 * CELLS
KINDS = ('fixed', 'rolling', 'expanding')
POLICIES = ('cash', 'shares', 'allocated')


def generate_v2(rng, i):
    """One case whose six matrix coordinates are the mixed-radix digits of i."""
    kind, mode, aware, wide, lagged, warmed = digits(i % CELLS)
    cost = (rng.choice([0, 0, 1, 25, 100]), rng.choice([0, 0, 3, 50]), rng.choice([0, 0, 7, 100, 333]))
    value = rng.choice([1, 2, 5, 9, 10, 11]) if mode == 1 else rng.choice([2500, 5000, 9999, 10000, 10000])
    days = [[(rng.choice([-1, -1, 0, 1, 2, 4, 8]), rng.choice([-1, -1, 0, 1, 2, 3]),
              rng.choice([0, 5_000_000, 8_010_001, 9_999_999, 13_333_333, 18_000_000]),
              rng.choice([0, 9_876_543, 11_111_111, 15_000_007]) if wide else 0,
              rng.choice([0, 9_000_000, 9_999_999, 10_010_000, 11_000_000, 12_345_678]))
             for _ in range(rng.randint(3, 6))] for _ in range(6)]
    train = rng.randint(1, 3)
    lag = rng.choice([60, 120]) * lagged
    return (kind, train, rng.randint(1, 2), rng.choice([0, 0, 1]), rng.randrange(2), lag,
            aware, 1 + wide, rng.choice([3000, 6000, 9000]), -100, cost, (mode, value),
            rng.randint(1, 2) * warmed, lag, days,
            rng.choice([100_000_000, 100_003_700, 99_999_999, 123_456_789]))


def zero_passive(kind, lag, ending):
    """Passive equity rounds to zero after a real purchase of ten share quanta for all cash.

    A lag delays the acquisition by one opening, so its day is one minute longer.
    """
    def day(prices):
        return [(-1, -1, 10_000_000, 0, p) for p in prices]
    high, low, held = 10_000_000, 1, 3 + (lag > 0)
    flat = [high] * (held + 2)
    second = [high] * held + ([low, high] if ending == 'interior' else [low, low])
    third = [low] * (held + 2) if ending == 'terminal' else flat
    return (kind, 1, 1, 0, 0, lag, 0, 1, 0, 0, (0, 0, 0), (2, 10000), 0, lag, [day(flat), day(second), day(third)], 1)


def digits(cell):
    out = []
    for size in AXES:
        cell, digit = divmod(cell, size)
        out.append(digit)
    return out


def campaign_v2(total):
    """TOTAL generated cases, then every zero-passive-equity case."""
    rng = Random(SEED_V2)
    cases = [generate_v2(rng, i) for i in range(total)]
    return cases + [zero_passive(kind, lag, ending) for kind in range(3) for lag in (0, 60)
                    for ending in ('recovers', 'terminal', 'interior')]


# Fact name -> coverage cell. A deferral anywhere does not show that a refusal
# preceded a boundary, so 'deferred-late' splits into the two that follow it.
BOUNDARY = {
    'carried': 'pending acquisition carried across a boundary',
    'deferred-late': 'acquisition in a later fold with any deferral',
    'deferred-before': 'cash-deferred acquisition carried across a boundary, then filled',
    'deferred-after': 'deferred only in its later acquisition fold',
}


def matrix(cases, facts):
    """Count validated successful comparisons per required v2 cell.

    Coordinates are the inputs of a case; everything else is read from the
    program's own record, so a cell is covered only by an execution that
    completed and was validated. The BOUNDARY counters read the reported
    per-fold deferrals, pending flags and acquisition fold.
    """
    names = [f'{k}/{p}' for k in KINDS for p in POLICIES]
    names += [f'{s}/width {w}' for s in ('fixed rule', 'account-aware') for w in (1, 2)]
    names += ['immediate', 'lagged', 'no passive warm-up', 'passive warm-up', 'account-aware, both instruments filled',
              *BOUNDARY.values(), 'fractional purchase', 'zero passive equity', 'recovery from zero passive equity']
    counts = dict.fromkeys(names, 0)
    crossed = Counter()
    for case, fact in zip(cases, facts):
        if fact is None:
            continue
        kind, lag, aware, width, mode = case[0], case[5], case[6], case[7], case[11][0]
        crossed[kind, mode, aware, width, lag > 0, fact['warm-up']] += 1
        hits = [f'{KINDS[kind]}/{POLICIES[mode]}', f"{'account-aware' if aware else 'fixed rule'}/width {width}",
                'lagged' if lag else 'immediate', 'passive warm-up' if fact['warm-up'] else 'no passive warm-up']
        hits += ['account-aware, both instruments filled'] * (aware and width == 2 and all(fact['fills']))
        hits += [name for key, name in BOUNDARY.items() if fact[key]]
        hits += ['fractional purchase'] * fact['fractional'] + ['zero passive equity'] * fact['zero-passive']
        hits += ['recovery from zero passive equity'] * fact['recovery']
        for name in hits:
            counts[name] += 1
    counts['full cross, cells covered'] = len(crossed)
    counts['full cross, fewest per cell'] = min(crossed.values()) if len(crossed) == CELLS else 0
    return counts


def main(binary, total):
    """Run both campaigns; TOTAL limits v1 (and v2 to as many) for incomplete-run controls."""
    first, second = campaign(total), campaign_v2(min(total, FULL_V2))
    coverage(first)
    statuses = []
    for name, mode, cases in (('v1', 'generated', first), ('v2', 'generated-v2', second)):
        lines, process = run_campaign(binary, mode, cases)
        counts, mismatches, errors, facts = compare(lines, cases)
        if process != 0:
            errors.append((None, None, 'timeout' if process == 'timeout' else 'process', 0, process))
        cells = matrix(cases, facts) if name == 'v2' else {}
        errors += [(None, None, 'coverage', cell, 0) for cell, count in cells.items() if not count]
        record = report(name, cases, lines, counts, mismatches, errors)
        statuses.append(record['status'])
        print(f'minute continuous benchmarks oracle {name}:', counts, f'{len(mismatches)} mismatches,',
              f'{len(errors)} evidence errors', record['evidence'])
        for cell, count in cells.items():
            print(f'  {cell}: {count}')
    overall, code = exit_status(statuses)
    print('ORACLE-COMPLETE', json.dumps({'campaigns': ['v1', 'v2'], 'status': overall, 'exit': code},
                                         sort_keys=True), flush=True)
    return code


if __name__ == '__main__':
    # Usage: oracle.py BINARY [CASES]
    sys.exit(main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else FULL_CASES))
