#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0

"""Test-only integer oracle for the independent public example consumer."""

import re
import subprocess
import sys


OUTPUT = subprocess.check_output([sys.argv[1]])
assert subprocess.check_output([sys.argv[1]]) == OUTPUT, 'repeat process trace differs'
assert OUTPUT.endswith(b'\n'), 'example has no console terminator'
TRACE = OUTPUT[:-1]
START = re.match(rb'(\d+):market-backtest-v1(\d+):([0-9a-f]{64})', TRACE)
assert START and START[1] == b'18' and START[2] == b'64', 'invalid replay digest header'

SCALE = 10**8
CEILING = 150 * SCALE
TARGET = 100 * SCALE + 12345678
DATES = ('2024-01-02', '2024-01-03', '2024-01-04', '2024-01-05',
         '2024-01-08', '2024-01-09', '2024-01-10', '2024-01-11')
CLOSES = ((90, 110), (100, 100), (120, 101), (None, 102),
          (None, 103), (105, None), (85, 90), (130, 120))
SYMBOLS = ('EXAMPLEA', 'EXAMPLEZ')


def dec(ticks):
    return f'{ticks // SCALE}.{ticks % SCALE:08d}'


def fields(*values):
    return b''.join(f'{len(str(value))}:{value}'.encode('ascii') for value in values)


def origin(index, target):
    return fields(0) if index is None else fields(index + 1, DATES[index] + 'T21:15:00Z', dec(target))


expected = bytearray(fields('market-backtest-v1', START[3].decode(), 'next-session-open', 1, dec(CEILING), 2))
for symbol in SYMBOLS:
    expected.extend(fields('synthetic', symbol, 'synthetic', 'raw', '1Day', 'USD', '2024-01-01', dec(0)))
expected.extend(fields(len(DATES)))

holdings = [0, 0]
last_proposal = [None, None]
history = [[], []]
for index, (date, closes) in enumerate(zip(DATES, CLOSES, strict=True)):
    open_at = date + 'T14:30:00Z'
    expected.extend(fields('opening', index + 1, date, open_at, date + 'T05:00:00Z'))
    for slot, close in enumerate(closes):
        decision_at, target = last_proposal[slot] or (None, holdings[slot])
        before = holdings[slot]
        pending = decision_at is not None and target != before
        if pending:
            assert DATES[decision_at] + 'T21:15:00Z' < open_at
        if close is None:
            expected.extend(fields('missing', slot + 1))
            expected.extend(origin(decision_at if pending else None, target))
        elif pending:
            opening_ticks = (close + 3) * SCALE + 12345678
            expected.extend(fields('fill', slot + 1))
            expected.extend(origin(decision_at, target))
            expected.extend(fields('buy' if target > before else 'sell', dec(abs(target - before)),
                                   dec(opening_ticks), dec(before), dec(target)))
            holdings[slot] = target

    warmup = index < 2
    expected.extend(fields('release', date + 'T21:15:00Z', 'warm-up' if warmup else 'evaluation'))
    for slot, close in enumerate(closes):
        if close is not None:
            history[slot].append(close)
        if not warmup and close is not None and len(history[slot]) >= 3:
            target = TARGET if close * 3 > sum(history[slot][-3:]) else 0
            last_proposal[slot] = index, target
            expected.extend(fields(dec(target)))
        else:
            expected.extend(fields(''))

expected.extend(fields('final', 2, 6))
for balance, proposal in zip(holdings, last_proposal, strict=True):
    index, target = proposal
    expected.extend(fields(dec(balance)))
    expected.extend(origin(index, target))
    expected.extend(origin(index if target != balance else None, target))

if expected != TRACE:
    diff = next((i for i, (a, b) in enumerate(zip(expected, TRACE)) if a != b), min(len(expected), len(TRACE)))
    raise SystemExit(f'trace differs at byte {diff}: expected {expected[diff:diff+80]!r}, got {TRACE[diff:diff+80]!r}')
print('PASS: independent integer and chronology oracle for complete example trace')