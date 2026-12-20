# SPDX-License-Identifier: Apache-2.0
"""Independent integer oracle for VALIDATION-012. No Ada output is used as input.

Each generated case is simulated here from first principles: chronological
plan, baseline training at the baseline costs, frozen winners, and one funded
minute ledger per scenario with exact half-even commissions, adverse
price-grid slippage, cash refusal, retirement at boundaries and EOF retention.

Two deterministic campaigns: v1 (seed 120012, 700 cases, unchanged) and the
supplemental v2 (seed 120013, 400 cases) combining account-aware strategies
with two traded instruments. Every value is compared; one ORACLE-RESULT JSON
line per campaign reports counts and the first mismatch (case, field,
expected, observed). Exit status 1 on any mismatch or under 1,000 executions.
"""
from fractions import Fraction
import json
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


# Supplemental campaign (generated-v2): account-aware strategies on two traded
# instruments, micro-dollar prices off the cent grid, competing purchases from
# one cash snapshot, accepted decisions per release, and unavailable returns
# after zero prior equity. The v1 model and campaign above are unchanged.
MICRO = 100           # USD ticks per micro-dollar


class Ledger2:
    """One funded account; both slots trade. Openings: gaps, sales, purchases."""

    def __init__(self, fixed, rate, slip):
        self.fixed, self.rate, self.slip = fixed * TICK, rate, slip
        self.cash = CAPITAL
        self.shares, self.basis, self.pending = [0, 0], [0, 0], [None, None]
        self.realized = self.fees = self.slips = self.buys = self.sells = self.deferrals = self.missing = 0
        self.held = self.flat = 0
        self.marks = [(0, 0), (0, 0)]
        self.rows, self.events, self.sessions = [], [], []
        self.prior, self.undefined_releases, self.undefined_sessions = CAPITAL, 0, 0
        self.n = self.competing = self.offgrid = 0

    def settle(self, seq, slot, price):
        target = self.pending[slot]
        buy = target > self.shares[slot]
        qty = abs(target - self.shares[slot])
        raw = price * MICRO
        exe = execution_price(raw, buy, self.slip)
        notional = exe * qty
        cost = fee(self.fixed, self.rate, notional)
        flow = (-notional if buy else notional) - cost
        if flow < -self.cash:
            self.deferrals += 1
            self.events.append((seq, slot + 1, 1, notional, 0))
            return False
        self.offgrid += exe % TICK != 0
        self.cash += flow
        self.fees += cost
        self.slips += abs(notional - raw * qty)
        if buy:
            self.basis[slot] += notional + cost
            self.buys += 1
        else:
            held = self.shares[slot]
            released = self.basis[slot] if qty == held else half_even(self.basis[slot] * qty, held)
            self.realized += flow - released
            self.basis[slot] -= released
            self.sells += 1
        self.shares[slot], self.pending[slot] = target, None
        self.events.append((seq, slot + 1, 2, notional, cost))
        return True

    def opening(self, seq, prices):
        for slot in (0, 1):
            if not prices[slot]:
                self.events.append((seq, slot + 1, 0, 0, 0))
                self.missing += 1
        for sale in (True, False):
            outcomes = []
            for slot in (0, 1):
                target = self.pending[slot]
                if prices[slot] and target is not None and (target < self.shares[slot]) == sale:
                    outcomes.append(self.settle(seq, slot, prices[slot]))
            # Two purchases competing for one balance, exactly one funded.
            self.competing += not sale and outcomes == [True, False]

    def release(self, prices, wants, active, threshold):
        self.n += 1
        for slot in (0, 1):
            if prices[slot]:
                self.marks[slot] = (prices[slot] * MICRO, self.n)
        for slot in (0, 1):
            if 0 < self.marks[slot][1] < self.n:
                if self.shares[slot]:
                    self.held += 1
                else:
                    self.flat += 1
        equity = self.cash + sum(self.marks[s][0] * self.shares[s] for s in (0, 1))
        self.undefined_releases += self.prior == 0
        self.prior = equity
        decisions = [-1, -1]
        if active:
            cash = self.cash          # one snapshot for both instruments
            for slot in (0, 1):
                want = wants[slot]
                if want >= 0 and prices[slot]:
                    target = want // 2 if cash < threshold * TICK and want > 0 else want
                    decisions[slot] = target
                    self.pending[slot] = target if target != self.shares[slot] else None
        self.rows.append((self.cash, sum(self.basis), equity, *decisions))
        return equity

    def play(self, days, lag, active, threshold):
        self.pending = [None, None]
        for day in days:
            start = self.n + 1
            agenda = sorted((60 * (i + phase) + phase * lag, phase, i) for i in range(len(day)) for phase in (0, 1))
            for _, phase, i in agenda:
                ta, tb, a, b = day[i]
                if phase == 0:
                    self.opening(start + i, (a, b))
                else:
                    equity = self.release((a, b), (ta, tb), active, threshold)
            self.undefined_sessions += (self.sessions[-1] if self.sessions else CAPITAL) == 0
            self.sessions.append(equity)
        return self.rows[-1][2] if self.rows else CAPITAL


def simulate_v2(case):
    """Return (winners, results) or a string outcome; results hold one book per scenario."""
    (kind, train, test, warm, short, lag, _, _, threshold, minimum, scenarios, base, days) = case
    if warm > train:
        return 'invalid'
    folds = plan(days, kind, train, test, short)
    if folds is None:
        return 'invalid'
    winners = []
    for left, first, _ in folds:
        profits = [Ledger2(*scenarios[base - 1]).play(days[left:first], lag, c == 1, threshold) - CAPITAL
                   for c in (1, 2)]
        eligible = [c for c in (1, 2) if profits[c - 1] >= minimum * UNIT]
        if not eligible:
            return 'selection'
        winners.append(max(eligible, key=lambda c: (profits[c - 1], -c)))
    results = []
    for point in scenarios:
        book = Ledger2(*point)
        cancelled, available = [], []
        for n, ((_, first, end), winner) in enumerate(zip(folds, winners), 1):
            available.append(int((book.rows[-1][2] if book.rows else CAPITAL) != 0))
            book.play(days[first:end], lag, winner == 1, threshold)
            cancelled.append(sum(p is not None for p in book.pending) if n < len(folds) else 0)
        results.append((book, cancelled, available))
    return winners, results


def predict_v2(case):
    simulated = simulate_v2(case)
    if isinstance(simulated, str):
        return [simulated]
    winners, results = simulated
    out = [len(winners), *winners]
    reference = results[case[11] - 1][0].rows[-1][2]
    for book, cancelled, available in results:
        equity = book.rows[-1][2]
        out += [equity, book.cash, sum(book.basis), book.realized, book.fees, book.slips,
                book.buys, book.sells, book.deferrals, book.missing, sum(cancelled),
                sum(p is not None for p in book.pending), book.held, book.flat, equity - reference]
        out += [v for row in book.rows for v in row]
        out.append(len(book.events))
        out += [v for event in book.events for v in event]
        out += cancelled
        out += [drawdown(row[2] for row in book.rows), drawdown(book.sessions)]
        out += [book.undefined_releases, book.undefined_sessions, *available]
    return out


def generate_v2(rng, i):
    test = rng.randint(1, 2)
    count = rng.randint(2, 4)
    scenarios = [(0, 0, 0)]
    while len(scenarios) < count:
        point = (rng.choice([0, 1, 25, 600, 9500]), rng.choice([0, 3, 50]), rng.choice([0, 7, 100, 333]))
        if point not in scenarios:
            scenarios.append(point)
    rng.shuffle(scenarios)
    days = []
    for _ in range(6):
        day = []
        for _ in range(rng.randint(2, 6)):
            ta = rng.choice([-1, -1, 0, 2, 4, 6])
            tb = rng.choice([-1, -1, 0, 1, 3, 5])
            a = rng.choice([0, 9_999_999, 10_000_001, 12_345_678, 7_654_321])
            b = rng.choice([0, 9_876_543, 11_111_111, 15_000_007])
            day.append((ta, tb, a, b))
        days.append(day)
    train = rng.randint(1, 3)
    base = rng.randint(1, count)
    threshold = rng.choice([3000, 6000, 9000, 20000])
    if i % 5 == 0:
        # Exact zero equity. Baseline $10 fixed fee. Training days buy 10 A at
        # $9 and sell at $12 (+$10 net), so the active candidate wins. The
        # first live day buys 10 at $9 + $10 = $100 (all cash) and sells at
        # $1 - $10 = $0: equity is exactly zero, so every later release,
        # session and fold return is unavailable.
        # Six minutes: with or without lag both orders settle at the intended price.
        def day(exit_price):
            return [(10, -1, 9_000_000, 5_000_000), (-1, -1, 9_000_000, 5_000_000), (0, -1, 9_000_000, 5_000_000),
                    *[(-1, -1, exit_price, 5_000_000)] * 3]
        good, bad = day(12_000_000), day(1_000_000)
        days = [good] * train + [bad] * (6 - train)
        scenarios[base - 1] = (1000, 0, 0)
        if len(set(scenarios)) < len(scenarios):
            scenarios = [(1000, 0, 0) if j == base - 1 else (0, 0, j) for j in range(count)]
        threshold = 3000
    return (i % 3, train, test, rng.choice([0, 0, 1]), rng.randrange(3), rng.choice([0, 60]),
            1, 2, threshold, -100, scenarios, base, days)


def campaign_v2(total):
    rng = Random(120013)
    return [generate_v2(rng, i) for i in range(total)]


def encode_v2(case):
    (kind, train, test, warm, short, lag, aware, width, threshold, minimum, scenarios, base, days) = case
    fields = [kind, train, test, warm, short, lag, aware, width, threshold, minimum, len(days), len(scenarios), base]
    for point in scenarios:
        fields += point
    for day in days:
        fields.append(len(day))
        for row in day:
            fields += row
    return ' '.join(map(str, fields))


def encoder(mode):
    return encode_v2 if mode == 'generated-v2' else encode


def coverage_v2(cases):
    seen = set()
    for case in cases:
        simulated = simulate_v2(case)
        if isinstance(simulated, str):
            continue
        seen.update({('kind', case[0]), ('warm', case[3] > 0), ('lag', case[5] > 0)})
        for book, _, available in simulated[1]:
            seen.update(('event', e[2]) for e in book.events)
            if book.competing:
                seen.add('competing')
            if book.offgrid:
                seen.add('off-grid-slippage')
            if book.undefined_releases:
                seen.add('undefined-release')
            if 0 in available:
                seen.add('undefined-fold')
            if any(e[1] == 2 and e[2] == 2 for e in book.events) and any(e[1] == 1 and e[2] == 2 for e in book.events):
                seen.add('both-traded')
        rows = [tuple(r[3:] for r in b.rows) for b, _, _ in simulated[1]]
        if len(set(rows)) > 1:
            seen.add('decisions-differ')
    required = {'competing', 'off-grid-slippage', 'undefined-release', 'undefined-fold', 'both-traded',
                'decisions-differ', ('event', 0), ('event', 1), ('event', 2), ('kind', 0), ('kind', 1), ('kind', 2),
                ('warm', True), ('lag', True)}
    missing = required - seen
    assert not missing, missing


MINIMUM_EXECUTIONS = 1000


def compare(lines, cases, predictor):
    """Compare every case; never stop at the first difference.

    Returns counts and a list of mismatches (campaign-relative case, field,
    kind, expected, observed). Structural differences (line count, field
    count, unparsable values) are reported as kind 'shape' or 'format'.
    """
    counts = {'executions': 0, 'exact': 0, 'ratios': 0, 'invalid': 0, 'selection': 0, 'experiments': 0}
    mismatches = []
    if len(lines) != len(cases):
        mismatches.append((None, None, 'shape', len(cases), len(lines)))
    for i, (line, case) in enumerate(zip(lines, cases)):
        want = predictor(case)
        fields = line.split()
        if isinstance(want[0], str):
            if fields != want:
                mismatches.append((i, 0, 'shape', ' '.join(want), line))
            else:
                counts[want[0]] += 1
            continue
        counts['experiments'] += 1
        counts['executions'] += len(case[10])
        if len(fields) != len(want):
            mismatches.append((i, None, 'shape', len(want), len(fields)))
            continue
        for j, (got, value) in enumerate(zip(fields, want)):
            try:
                if isinstance(value, float):
                    counts['ratios'] += 1
                    if abs(float(got) - value) >= 1e-12:
                        mismatches.append((i, j, 'ratio', value, got))
                else:
                    counts['exact'] += 1
                    if int(got) != value:
                        mismatches.append((i, j, 'exact', value, int(got)))
            except ValueError:
                mismatches.append((i, j, 'format', value, got))
    return counts, mismatches


def run_campaign(binary, mode, cases, predictor):
    result = subprocess.run([binary, mode], input='\n'.join(map(encoder(mode), cases)) + '\n',
                            stdout=subprocess.PIPE, text=True, check=True, timeout=600)
    return compare(result.stdout.splitlines(), cases, predictor)


def report(campaign, counts, mismatches):
    """One machine-readable line; the mutation harness parses it."""
    first = mismatches[0] if mismatches else None
    record = {'campaign': campaign, **counts, 'mismatches': len(mismatches),
              'differing_cases': len({m[0] for m in mismatches}),
              'first': None if first is None else dict(zip(('case', 'field', 'kind', 'expected', 'observed'),
                                                          map(lambda v: v if isinstance(v, (int, type(None))) else
                                                              str(v), first)))}
    print('ORACLE-RESULT', json.dumps(record, sort_keys=True), flush=True)
    return not mismatches and counts['executions'] >= MINIMUM_EXECUTIONS


def main(binary, total, extra):
    rng = Random(120012)
    cases = [generate(rng, i) for i in range(total)]
    coverage(cases)
    counts, mismatches = run_campaign(binary, 'generated', cases, predict)
    clean = report('v1', counts, mismatches)
    print('minute cost sensitivity oracle:', counts, f'{len(mismatches)} mismatches')
    if extra:
        cases2 = campaign_v2(extra)
        coverage_v2(cases2)
        counts2, mismatches2 = run_campaign(binary, 'generated-v2', cases2, predict_v2)
        clean = report('v2', counts2, mismatches2) and clean
        print('minute cost sensitivity oracle v2:', counts2, f'{len(mismatches2)} mismatches')
    return 0 if clean else 1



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
    # Usage: oracle.py BINARY [V1_CASES [V2_CASES]]; V2_CASES=0 skips the supplement.
    sys.exit(main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 700,
                  int(sys.argv[3]) if len(sys.argv) > 3 else 400))
