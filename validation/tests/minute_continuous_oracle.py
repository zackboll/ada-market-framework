# SPDX-License-Identifier: Apache-2.0
"""Independent integer ledger. No market files or Ada-generated inputs."""
from collections import Counter
from fractions import Fraction
from itertools import accumulate
from pathlib import Path
from random import Random
import subprocess
import sys

from minute_continuous_trace import check_trace

UNIT = 10**8
CAPITAL = 100 * UNIT


def drawdown(curve):
    peak = CAPITAL
    loss = Fraction(0)
    for equity in curve:
        peak = max(peak, equity)
        loss = max(loss, Fraction(peak - equity, peak))
    return float(loss)


class Book:
    def __init__(self, fee, slip):
        self.cash = self.equity = CAPITAL
        self.fee = fee * 10**6
        self.slip = slip
        self.basis = self.realized = self.shares = self.mark = self.origin = 0
        self.fees = self.slippage = self.bought = self.sold = 0
        self.events, self.rows, self.closes = [], [], []

    def opening(self, seq, price):
        if not price:
            disposition = 0
        elif not self.pending:
            return
        else:
            change = self.target - self.shares
            raw = price * UNIT * abs(change)
            amount = raw * (10000 + (self.slip if change > 0 else -self.slip)) // 10000
            cash = self.cash - self.fee + (-amount if change > 0 else amount)
            if cash < 0:
                disposition = 1
                self.refused = True
            else:
                disposition = 2
                if change > 0:
                    self.bought += amount
                    self.basis += amount + self.fee
                else:
                    self.sold += amount
                    released = round(Fraction(self.basis * -change, self.shares))
                    self.basis -= released
                    self.realized += amount - self.fee - released
                self.cash = cash
                self.shares = self.target
                self.fees += self.fee
                self.slippage += abs(raw - amount)
                self.refused = False
        self.events.append((seq, disposition, self.shares, self.pending))
        if disposition == 2:
            self.pending = 0

    def play(self, days, fold, lag, winner):
        self.pending = 0
        self.refused = False
        for day in days:
            # Queue opening events before releases at equal timestamps.
            agenda = sorted((60 * (i + phase) + phase * lag, phase, i)
                            for i in range(len(day)) for phase in (0, 1))
            start = len(self.rows) + 1
            for _, phase, i in agenda:
                price, target = day[i]
                seq = start + i
                if phase == 0:
                    self.opening(seq, price)
                    continue
                if price:
                    self.mark, self.origin = price * UNIT, seq
                    if winner == 1 and target >= 0:
                        self.target = target
                        self.pending = seq if target != self.shares else 0
                        self.refused = False
                unrealized = self.mark * self.shares - self.basis
                self.equity = self.cash + self.mark * self.shares
                assert self.equity == CAPITAL + self.realized + unrealized
                self.rows.append((fold, self.cash, self.basis, self.realized, unrealized, self.equity,
                                  self.fees, self.slippage, self.bought, self.sold, self.origin))
            self.closes.append(self.equity)
        return self.equity - CAPITAL


def predict(days, kind, train, test, step, warm, short, lag, fee, slip, minimum):
    if warm > train or (kind and step != test):
        return ['invalid']
    offsets = list(accumulate(map(len, days), initial=0))
    plan = []
    for first in range(train, len(days), test):
        end = min(first + test, len(days))
        if end - first < test:
            if short == 2:
                return ['invalid']
            if short == 0:
                break
        plan.append((first - train if kind == 1 else 0, first, end))
        if not kind:
            break
    if not plan:
        return ['invalid']
    book = Book(fee, slip)
    changes = cancelled = previous = 0
    folds = []
    for n, (left, first, end) in enumerate(plan, 1):
        profit = Book(fee, slip).play(days[left:first], 1, lag, 1)
        # Candidate two holds only cash. An exact tie selects ordinal one.
        winner = 1 if profit >= 0 else 2
        if max(0, profit) < minimum * UNIT:
            return ['selection']
        changes += previous not in (0, winner)
        previous = winner
        entry = book.equity
        book.play(days[first:end], n, lag, winner)
        cancelled += int(n < len(plan) and book.pending != 0)
        folds.extend([offsets[left] + 1, offsets[first], offsets[first-warm] + 1,
                      offsets[first] + 1, offsets[end], winner, book.shares, max(profit, 0),
                      book.equity - entry, book.pending, int(book.refused)])
    return [len(plan), changes, cancelled, book.equity - CAPITAL, *folds,
            *(v for row in book.rows for v in row), len(book.events),
            *(v for row in book.events for v in row),
            drawdown(row[5] for row in book.rows), drawdown(book.closes)]


def main(binary):
    rng = Random(110011)
    lines, expected = [], []
    for i in range(1400):
        test = rng.randint(1, 2)
        args = [i % 3, rng.randint(1, 3), test, test + int(i % 19 == 0), rng.choice([0, 1, 1, 2]),
                rng.randrange(3), rng.choice([0, 1, 60, 120]), rng.choice([0, 25, 100]),
                rng.choice([0, 25, 100]), 1000 if i % 17 == 0 else -100]
        days = [[(rng.choice([0, 5, 8, 10, 13, 18]), rng.choice([-1, -1, 0, 2, 4, 8, 10]))
                 for _ in range(rng.randint(3, 8))] for _ in range(6)]
        if i % 13 == 0:
            days[3] = [(0, -1)] * 4
        expected.append(predict(days, *args))
        for day in days:
            args.append(len(day))
            args.extend(x for pair in day for x in pair)
        lines.append(' '.join(map(str, args)))
    result = subprocess.run([binary, "trace"], input='\n'.join(lines) + '\n', stdout=subprocess.PIPE,
                            text=True, check=True, timeout=180)
    actual = result.stdout.splitlines()
    for index in (0, 2):
        check_trace(actual[index], *actual[index+1].split())
    actual = [actual[1], actual[3], *actual[4:]]
    golden = Path(__file__).with_name('minute_continuous_golden.txt').read_text().splitlines()
    assert actual[:4] == golden, 'continuous trace identity'
    counts = Counter()
    for i, (line, want) in enumerate(zip(actual[4:], expected, strict=True)):
        fields = line.split()
        if isinstance(want[0], str):
            assert fields == want, (i, line, want)
            counts[want[0]] += 1
            continue
        counts['valid'] += 1
        for j, (got, value) in enumerate(zip(fields, want, strict=True)):
            if isinstance(value, float):
                assert abs(float(got) - value) < 1e-12, ('drawdown', i, j, got, value)
                counts['ratios'] += 1
            else:
                assert int(got) == value, ('ledger', i, j, got, value, lines[i])
                counts['exact'] += 1
    print('continuous oracle:', dict(counts), 'zero mismatches')


if __name__ == '__main__':
    main(sys.argv[1])
