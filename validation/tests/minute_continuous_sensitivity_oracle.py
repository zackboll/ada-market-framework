# SPDX-License-Identifier: Apache-2.0
"""Independent integer oracle for VALIDATION-012. No Ada output is used as input.

Each generated case is simulated here from first principles: chronological
plan, baseline training at the baseline costs, frozen winners, and one funded
minute ledger per scenario with exact half-even commissions, adverse
price-grid slippage, cash refusal, retirement at boundaries and EOF retention.
"""
from fractions import Fraction
from itertools import accumulate
from pathlib import Path
from random import Random
import subprocess
import sys

UNIT = 10**8          # USD ticks per dollar
TICK = 10**6          # ticks per cent
CAPITAL = 100 * UNIT
BPS = 10_000


def half_even(numerator, denominator):
    q, r = divmod(numerator, denominator)
    if 2 * r > denominator or (2 * r == denominator and q % 2 == 1):
        q += 1
    return q


def fee(fixed, rate, notional):
    return fixed + half_even(notional * rate, BPS)


def execution_price(open_ticks, buy, slip):
    """Prices are on the 1e-8 grid; buys round up, sales truncate."""
    product = open_ticks * (BPS + (slip if buy else -slip))
    q, r = divmod(product, BPS)
    return q + (1 if buy and r else 0)


def drawdown(curve):
    peak, worst = CAPITAL, Fraction(0)
    for equity in curve:
        peak = max(peak, equity)
        worst = max(worst, Fraction(peak - equity, peak))
    return float(worst)


class Ledger:
    """One funded account; only slot A trades, slot B (if any) is observed."""

    def __init__(self, fixed, rate, slip, width):
        self.fixed, self.rate, self.slip, self.width = fixed * TICK, rate, slip, width
        self.cash, self.basis, self.realized, self.shares = CAPITAL, 0, 0, 0
        self.fees = self.slips = self.buys = self.sells = self.deferrals = self.missing = 0
        self.held = self.flat = 0
        self.pending = None
        self.marks = [(0, 0)] * width
        self.rows, self.events, self.sessions = [], [], []
        self.n = 0

    def opening(self, seq, prices):
        for slot in range(self.width):
            if not prices[slot]:
                self.events.append((seq, slot + 1, 0, 0, 0))
                self.missing += 1
        if not prices[0] or self.pending is None:
            return
        target, buy = self.pending, self.pending > self.shares
        qty = abs(target - self.shares)
        raw = prices[0] * TICK
        notional = execution_price(raw, buy, self.slip) * qty
        cost = fee(self.fixed, self.rate, notional)
        flow = (-notional if buy else notional) - cost
        if flow < -self.cash:
            self.deferrals += 1
            self.events.append((seq, 1, 1, notional, 0))
            return
        self.cash += flow
        self.fees += cost
        self.slips += abs(notional - raw * qty)
        if buy:
            self.basis += notional + cost
            self.buys += 1
        else:
            released = self.basis if qty == self.shares else half_even(self.basis * qty, self.shares)
            self.realized += flow - released
            self.basis -= released
            self.sells += 1
        self.shares, self.pending = target, None
        self.events.append((seq, 1, 2, notional, cost))

    def release(self, prices, decide):
        self.n += 1
        for slot in range(self.width):
            if prices[slot]:
                self.marks[slot] = (prices[slot] * TICK, self.n)
        for slot in range(self.width):
            origin = self.marks[slot][1]
            if 0 < origin < self.n:
                if slot == 0 and self.shares:
                    self.held += 1
                else:
                    self.flat += 1
        equity = self.cash + self.marks[0][0] * self.shares
        self.rows.append((self.cash, self.basis, equity))
        if prices[0]:
            target = decide(self.cash)
            if target is not None:
                self.pending = target if target != self.shares else None
        return equity

    def play(self, days, lag, decide):
        """Openings precede releases at equal instants; lag delays releases only."""
        self.pending = None
        for day in days:
            start = self.n + 1
            agenda = sorted((60 * (i + phase) + phase * lag, phase, i) for i in range(len(day)) for phase in (0, 1))
            for _, phase, i in agenda:
                target, *prices = day[i]
                prices = prices[:self.width]
                if phase == 0:
                    self.opening(start + i, prices)
                else:
                    equity = self.release(prices, lambda cash, t=target: decide(t, cash))
            self.sessions.append(equity)
        return self.rows[-1][2] if self.rows else CAPITAL


def rule(active, aware, threshold):
    def decide(target, cash):
        if not active or target < 0:
            return None
        if aware and cash < threshold * TICK and target > 0:
            return target // 2
        return target
    return decide


def plan(days, kind, train, test, short):
    out = []
    for first in range(train, len(days), test):
        end = min(first + test, len(days))
        if end - first < test:
            if short == 2:
                return None
            if short == 0:
                break
        out.append((first - train if kind == 1 else 0, first, end))
        if kind == 0:
            break
    return out or None


def predict(case):
    (kind, train, test, warm, short, lag, aware, width, threshold, minimum, scenarios, base, days) = case
    if warm > train:
        return ['invalid']
    folds = plan(days, kind, train, test, short)
    if folds is None:
        return ['invalid']
    fixed, rate, slip = scenarios[base - 1]
    winners = []
    for left, first, _ in folds:
        profits = [Ledger(fixed, rate, slip, width).play(days[left:first], lag, rule(c == 1, aware, threshold)) - CAPITAL
                   for c in (1, 2)]
        eligible = [c for c in (1, 2) if profits[c - 1] >= minimum * UNIT]
        if not eligible:
            return ['selection']
        # Maximize final equity; the raw ordinal breaks exact ties.
        winners.append(max(eligible, key=lambda c: (profits[c - 1], -c)))
    out = [len(folds), *winners]
    results = []
    for fixed, rate, slip in scenarios:
        book = Ledger(fixed, rate, slip, width)
        cancelled = []
        for n, ((_, first, end), winner) in enumerate(zip(folds, winners), 1):
            book.play(days[first:end], lag, rule(winner == 1, aware, threshold))
            cancelled.append(int(n < len(folds) and book.pending is not None))
        equity = book.rows[-1][2]
        results.append((book, equity, cancelled))
    reference = results[base - 1][1]
    for book, equity, cancelled in results:
        unrealized = equity - book.cash - book.basis
        out += [equity, book.cash, book.basis, book.realized, book.fees, book.slips,
                book.buys, book.sells, book.deferrals, book.missing, sum(cancelled),
                int(book.pending is not None), book.held, book.flat, equity - reference]
        out += [v for row in book.rows for v in row]
        out.append(len(book.events))
        out += [v for event in book.events for v in event]
        out += cancelled
        out += [drawdown(row[2] for row in book.rows), drawdown(book.sessions)]
        assert unrealized == book.marks[0][0] * book.shares - book.basis
    return out


def generate(rng, i):
    test = rng.randint(1, 2)
    width = 1 + (i % 4 == 0)
    count = rng.randint(1, 4)
    scenarios = []
    while len(scenarios) < count:
        point = (rng.choice([0, 0, 1, 25, 100, 600, 9500]), rng.choice([0, 0, 3, 50]), rng.choice([0, 0, 7, 100, 333]))
        if point not in scenarios:
            scenarios.append(point)
    days = []
    for _ in range(6):
        day = []
        for _ in range(rng.randint(2, 6)):
            target = rng.choice([-1, -1, 0, 1, 2, 4, 8, 10])
            a = rng.choice([0, 500, 801, 999, 1000, 1333, 1800])
            b = rng.choice([0, 2500, 10000]) if width == 2 else 0
            day.append((target, a, b))
        days.append(day)
    if i % 13 == 0:
        days[3] = [(-1, 0, 0)] * 3
    return (i % 3, rng.randint(1, 3), test, rng.choice([0, 0, 1]), rng.randrange(3), rng.choice([0, 0, 60, 120]),
            int(i % 2 == 1), width, rng.choice([0, 3000, 6000, 9000]), 1000 if i % 17 == 0 else -100,
            scenarios, rng.randint(1, count), days)


def encode(case):
    (kind, train, test, warm, short, lag, aware, width, threshold, minimum, scenarios, base, days) = case
    fields = [kind, train, test, warm, short, lag, aware, width, threshold, minimum, len(days), len(scenarios), base]
    for point in scenarios:
        fields += point
    for day in days:
        fields.append(len(day))
        for row in day:
            fields += row
    return ' '.join(map(str, fields))


def main(binary, total):
    rng = Random(120012)
    cases = [generate(rng, i) for i in range(total)]
    coverage(cases)
    result = subprocess.run([binary, 'generated'], input='\n'.join(map(encode, cases)) + '\n',
                            stdout=subprocess.PIPE, text=True, check=True, timeout=600)
    lines = result.stdout.splitlines()
    counts = {'executions': 0, 'exact': 0, 'ratios': 0, 'invalid': 0, 'selection': 0, 'experiments': 0}
    for i, (line, case) in enumerate(zip(lines, cases, strict=True)):
        want = predict(case)
        fields = line.split()
        if isinstance(want[0], str):
            assert fields == want, (i, line, want)
            counts[want[0]] += 1
            continue
        counts['experiments'] += 1
        counts['executions'] += len(case[10])
        assert len(fields) == len(want), (i, len(fields), len(want), encode(case))
        for j, (got, value) in enumerate(zip(fields, want)):
            if isinstance(value, float):
                assert abs(float(got) - value) < 1e-12, ('ratio', i, j, got, value)
                counts['ratios'] += 1
            else:
                assert int(got) == value, ('exact', i, j, got, value, encode(case))
                counts['exact'] += 1
    assert counts['executions'] >= 1000, counts
    print('minute cost sensitivity oracle:', counts, 'zero mismatches')



def coverage(cases):
    """Classify actual simulated behavior so the matrix cannot silently narrow."""
    seen = set()
    for case in cases:
        want = predict(case)
        if isinstance(want[0], str):
            continue
        _, train, _, warm, short, lag, aware, width, *_ = case
        seen.update({('kind', case[0]), ('aware', aware), ('width', width), ('lag', lag > 0), ('warm', warm > 0),
                     ('baseline-nonfirst', case[11] > 1)})
        if any(point[1] for point in case[10]):
            seen.add('proportional')
        if any(point[2] for point in case[10]):
            seen.add('slippage')
        folds = plan(case[12], *case[0:3], case[4])
        fixed, rate, slip = case[10][case[11] - 1]
        for point in case[10]:
            book = Ledger(*point, width)
            for (_, first, end), winner in zip(folds, want[1:1 + len(folds)]):
                book.play(case[12][first:end], lag, rule(winner == 1, aware, case[8]))
            kinds = {e[2] for e in book.events}
            seen.update(('event', k) for k in kinds)
            if book.sells:
                seen.add('sale')
            if not book.buys and not book.sells:
                seen.add('zero-trade')
            if book.held or book.flat:
                seen.add('stale')
        if want[0] < len(case[12]) - train:
            seen.add('short-or-fixed')
    required = {('event', 0), ('event', 1), ('event', 2), 'sale', 'zero-trade', 'stale', 'proportional',
                'slippage', ('aware', 1), ('width', 2), ('lag', True), ('warm', True), ('baseline-nonfirst', True),
                ('kind', 0), ('kind', 1), ('kind', 2)}
    missing = required - seen
    assert not missing, missing


if __name__ == '__main__':
    main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 700)
