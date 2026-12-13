#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Independent Decimal settlement oracle for the entire public example trace."""

from datetime import date
from decimal import Decimal as D, ROUND_CEILING, ROUND_FLOOR, ROUND_HALF_EVEN, localcontext
from fractions import Fraction
import hashlib
import math
import statistics
import subprocess
import sys


Q = D('0.00000001')
ZERO = D(0)
DAYS = tuple(f'2024-01-{d:02}' for d in (2, 3, 4, 5, 8, 9, 10, 11))
SYMBOLS = ('TESTA', 'TESTB', 'TESTC')
OPEN = ((10, 20, 40), (10, 20, 40), (10, 20, 40), (13, 20, 40), (0, 22, 0),
        (13, 21, 35), (12, 0, 30), (0, 0, 0))
CLOSE = ((11, 21, 41), (11, 21, 41), (12, 20, 39), (12, 21, 38), (0, 24, 0),
         (14, 18, 36), (11, 0, 31), (0, 0, 0))
DECISIONS = {2: ('5.5', '2.5', '3'), 3: ('0', '2.5', None), 4: (None, '1.125', '1'),
             6: ('1.5', None, None), 7: (None, None, '7.125')}
CAPITAL = D(85)
FIXED = D('0.75')
RATE = D('0.0037')
SLIP = D('0.0023')


def grid(x, rounding=ROUND_HALF_EVEN):
    return D(x).quantize(Q, rounding=rounding)


def exact(x):
    return format(grid(x), 'f')


def wire(fields):
    return b''.join(f'{len(s)}:{s}'.encode('ascii') for s in map(str, fields))


def key_fields(symbol):
    return ['synthetic', symbol, 'synthetic', 'raw', '1Day', 'USD', '2024-01-01']


def release(day):
    return day + 'T21:10:00Z'


def opening(day):
    return day + 'T14:30:00Z'


def label(day):
    return day + 'T05:00:00Z'


def replay_digest():
    fields = ['market-replay-v1', DAYS[0], DAYS[1], DAYS[-1], DAYS[-1] + 'T23:59:59Z', 'allow-missing',
              'invented-portfolio-v1', 'UTC', DAYS[0], DAYS[-1], '', len(DAYS)]
    for day in DAYS:
        fields.extend((day, label(day), release(day)))
    fields.append(len(SYMBOLS))
    for symbol in SYMBOLS:
        fields.extend(key_fields(symbol))
    fields.append(len(DAYS))
    for day, opens, closes in zip(DAYS, OPEN, CLOSE, strict=True):
        for symbol, op, close in zip(SYMBOLS, opens, closes, strict=True):
            fields.append(','.join([symbol, label(day), *map(exact, (op, max(op, close), min(op, close), close, 0)),
                                    'synthetic', 'synthetic', 'raw']) if op else '')
    return hashlib.sha256(wire(fields)).hexdigest()


def simulate():
    fields = ['market-portfolio-v1', replay_digest(), 'cash-constrained-next-open', 1, 'weighted-average-usd', 1,
              exact(CAPITAL), exact(10), exact(FIXED), 37, 23, 252, len(SYMBOLS)]
    for symbol in SYMBOLS:
        fields.extend(key_fields(symbol))
    fields.append(len(DAYS))

    # Reconstruct balances from a journal accumulated from successful trades;
    # no Ada helper, serialized ledger value or derived report is input here.
    journal = []
    targets = {}
    marks = {}
    curve = []
    stale_days = missing = deferred = intentions = 0

    def position(slot):
        trades = [row for row in journal if row[0] == slot]
        return tuple(sum((row[i] for row in trades), ZERO) for i in (1, 5, 6))

    def cash():
        return CAPITAL - sum((row[2] + row[3] for row in journal), ZERO)

    def balances():
        shares_basis_gain = [position(s) for s in range(3)]
        basis = sum(p[1] for p in shares_basis_gain)
        gain = sum(p[2] for p in shares_basis_gain)
        value = sum(grid(p[0] * marks.get(s, (0, ZERO))[1]) for s, p in enumerate(shares_basis_gain))
        fees = sum(r[3] for r in journal)
        slip = sum(r[4] for r in journal)
        buys = sum(r[2] for r in journal if r[1] > 0)
        sells = -sum(r[2] for r in journal if r[1] < 0)
        assert cash() >= 0 and cash() + value == CAPITAL + gain + value - basis
        return tuple(map(exact, (cash(), basis, gain, value - basis, value, cash() + value, fees, slip, buys, sells)))

    for seq, (day, opens, closes) in enumerate(zip(DAYS, OPEN, CLOSE, strict=True), 1):
        fields.extend(('opening', seq, day, opening(day), label(day)))
        attempts = []
        for slot, op in enumerate(opens):
            held, _, _ = position(slot)
            origin, target = targets.get(slot, (0, held))
            if not op:
                fields.extend(('missing', slot + 1, origin if target != held else 0))
                missing += 1
            elif target != held:
                attempts.append((target > held, slot, target, origin))
        for buy, slot, target, origin in sorted(attempts):
            held, basis, _ = position(slot)
            qty = abs(target - held)
            op = D(opens[slot])
            adjusted = grid(op * (1 + SLIP) if buy else op * (1 - SLIP), ROUND_CEILING if buy else ROUND_FLOOR)
            notional = grid(qty * adjusted)
            fee = FIXED + grid(notional * RATE)
            signed = notional if buy else -notional
            released = gain = slip = ZERO
            after = held
            if cash() < signed + fee:
                deferred += 1
                outcome = 'insufficient-cash'
            else:
                slip = abs(notional - grid(qty * op))
                released = ZERO if buy else grid(basis * qty / held)
                gain = ZERO if buy else notional - fee - released
                journal.append((slot, target - held, signed, fee, slip,
                                notional + fee if buy else -released, gain))
                after = target
                outcome = 'fill'
            fields.extend((outcome, slot + 1, origin, 'buy' if buy else 'sell',
                           *map(exact, (qty, held, after, op, adjusted, notional, fee, cash(), position(slot)[1],
                                        released, gain, slip))))

        for slot, close in enumerate(closes):
            if close:
                marks[slot] = (seq, D(close))
        fields.extend(('release', release(day), 'warm-up' if seq == 1 else 'evaluation'))
        if seq > 1:
            stale = sum(position(s)[0] > 0 and marks[s][0] != seq for s in range(3))
            stale_days += bool(stale)
            marked = balances()
            curve.append(D(marked[5]))
            fields.extend((*marked, stale))
            for slot in range(3):
                mark_seq, mark = marks.get(slot, (0, ZERO))
                fields.append(mark_seq)
                if mark_seq:
                    fields.append(exact(mark))
        for slot, decision in enumerate(DECISIONS.get(seq, (None,) * 3)):
            fields.append('' if decision is None else exact(decision))
            if decision is not None:
                assert opens[slot]
                targets[slot] = (seq, D(decision))
                intentions += 1

    final = balances()
    unresolved = sum(position(s)[0] != target for s, (_, target) in targets.items())
    buys = sum(row[1] > 0 for row in journal)
    sells = len(journal) - buys
    net_profit = exact(curve[-1] - CAPITAL)
    fields.extend(('final', *final, intentions, buys, sells, exact(D(final[8]) + D(final[9])),
                   deferred, missing, unresolved, net_profit, 0, stale_days))
    for slot in range(3):
        held, basis, gain = position(slot)
        mark_seq, mark = marks[slot]
        value = grid(held * mark)
        origin, target = targets.get(slot, (0, held))
        fields.extend((*map(exact, (held, basis, gain, value, value - basis)), mark_seq, exact(mark),
                       origin, origin if target != held else 0))

    # Brute-force all ordered peak/trough pairs with exact rational ordering.
    equity = [CAPITAL, *curve]
    times = [opening(DAYS[1]), *map(release, DAYS[1:])]
    drawdown, trough, peak = max((Fraction(equity[p] - equity[t]) / Fraction(equity[p]), -t, -p)
                                 for t in range(1, len(equity)) for p in range(t))
    returns = [float(b / a - 1) for a, b in zip(equity, equity[1:])]
    sigma = statistics.stdev(returns)
    years = (date.fromisoformat(DAYS[-1]) - date.fromisoformat(DAYS[1])).days / 365
    report = dict(starting_usd=exact(CAPITAL), cash_usd=final[0], invested_usd=final[4], equity_usd=final[5],
                  net_profit_usd=net_profit, commission_usd=final[6], slippage_usd=final[7], buys=str(buys),
                  sells=str(sells), cash_deferrals=str(deferred), missing_openings=str(missing),
                  unresolved_targets=str(unresolved), stale_valuations=str(stale_days), peak=times[-peak],
                  trough=times[-trough], max_drawdown=float(drawdown), total_return=float(curve[-1] / CAPITAL - 1),
                  annualized_volatility=sigma * math.sqrt(252), sharpe=statistics.mean(returns) / sigma * math.sqrt(252),
                  cagr=math.expm1(math.log(float(curve[-1] / CAPITAL)) / years))
    return wire(fields), report


def money_oracle(test):
    actual = subprocess.check_output([test, '--money'], text=True).split()
    limit = D('9999999999.99999999')
    amount = D('99999999999999999999999999999.99999999')
    assert actual == list(map(exact, (limit**2, Q**2, 3 * Q / 2, 5 * Q / 2, amount * (limit - Q) / limit,
                                      4 * Q, 4 * Q, 2 * Q, Q))), actual


if __name__ == '__main__':
    example, test = sys.argv[1:]
    with localcontext() as ctx:
        ctx.prec = 90
        money_oracle(test)
        expected, report = simulate()
    actual = subprocess.check_output([example, '--trace']).removesuffix(b'\n')
    if actual != expected:
        offset = next((i for i, (a, b) in enumerate(zip(actual, expected)) if a != b), min(len(actual), len(expected)))
        raise AssertionError(f'financial trace mismatch at byte {offset}: {actual[offset:offset+80]!r} != '
                             f'{expected[offset:offset+80]!r}')
    assert subprocess.check_output([example, '--trace']) == actual + b'\n'
    actual_report = dict(line.split() for line in subprocess.check_output([example], text=True).splitlines())
    assert actual_report.keys() == report.keys()
    for name, value in report.items():
        observed = actual_report[name]
        assert (math.isclose(float(observed), value, rel_tol=2e-12, abs_tol=2e-12) if isinstance(value, float)
                else observed == value), (name, observed, value)
    print(f'portfolio oracle: matched money vectors, full {len(actual)}-byte trace and performance report')