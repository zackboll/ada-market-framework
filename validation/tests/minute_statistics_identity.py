# SPDX-License-Identifier: Apache-2.0
"""Rebuild every VALIDATION-014 identity in the directed output from its definition.

Only the opaque parent and origin digests are taken from the program: the
ledger trace and validation identity of a standalone source, the financial
and enclosing comparison identities of a paired one. The program asserts that
these equal the parents' own values. Case A's origin is also checked against
VALIDATION-011's published identity. Session equities, clocks, costs, sampled
indexes and the experiment design are derived here from the fixtures.

The whole output must match the expected records line by line before any digest
is compared. One IDENTITY-RESULT JSON line; exit 0 match, 3 well-formed
records with named disagreements, 4 malformed.
"""
from hashlib import sha256
import json
from pathlib import Path
import re
import sys

UNIT = 10**8
MATCH_STATUS, MISMATCH_STATUS, MALFORMED_STATUS = 0, 3, 4
V11_ROLLING = '8d8ed29635093b4a0d31a22b57d2b8bb1dc5c7b265e7b431bfe0f9552239f38f'
MODEL = 'CASH_CONSTRAINED_NEXT_ELIGIBLE_MINUTE_OPEN'
EVENTS = [('NEGATIVE_RETURN', 0), ('RUINED', 0), ('DRAWDOWN_ABOVE', 1700), ('WEALTH_BELOW', 8700),
          ('NEGATIVE_EXCESS', 0), ('RELATIVE_BELOW_ONE', 0), ('NEGATIVE_ACTIVE', 0), ('NEGATIVE_ALPHA', 0)]
PERCENTILES = [0, 250, 5000, 9500, 10000]
CONFIDENCE = 9499
WORD = 2**64


def frame(*fields):
    """SHA-256 of decimal byte length, colon and bytes of every field."""
    return sha256(''.join(f'{len(field)}:{field}' for field in fields).encode('ascii')).hexdigest()


def image(value):
    """Ada 'Image of a nonnegative integer."""
    return f' {value}'


def money(ticks):
    return f'{ticks // UNIT}.{ticks % UNIT:08}'


def stream(state):
    """SplitMix64 words from a counter equal to the seed."""
    while True:
        state = (state + 0x9E3779B97F4A7C15) % WORD
        z = (state ^ (state >> 30)) * 0xBF58476D1CE4E5B9 % WORD
        z = (z ^ (z >> 27)) * 0x94D049BB133111EB % WORD
        yield z ^ (z >> 31)


def draw(words, bound):
    """Zero-based index; words below 2**64 mod bound are rejected."""
    return next(word % bound for word in words if word >= WORD % bound)


def sampled(seed, count, horizon, replicates, block):
    """One-based ordinal paths; each replicate has its own stream."""
    root, paths = stream(seed), []
    for _ in range(replicates):
        words, path = stream(next(root)), []
        while len(path) < horizon:
            start = draw(words, count)
            path += [(start + k) % count + 1 for k in range(block)]
        paths.append(tuple(path[:horizon]))
    return paths


def index_id(paths):
    return sha256(b''.join(i.to_bytes(2, 'big') for path in paths for i in path)).hexdigest()


def alignment_id(costs, clock, rate=250):
    """COSTS is (fixed ticks, rate bps, slippage bps); CLOCK lists (day, label, available) per evaluation."""
    fixed, proportional, slip = costs
    return frame('market-comparison-contract-minute-v1', MODEL, image(slip), image(fixed), image(proportional),
                 image(rate), image(len(clock)), image(len({day for day, _, _ in clock})),
                 *(field for row in clock for field in row))


def source_id(parent, origin, funding, capital, rows, policy='REJECT_STALE', rate=250):
    """ROWS are (sequence, day, available, equity, stale[, benchmark equity, stale]) per session."""
    paired = len(rows[0]) == 7
    fields = ['market-bootstrap-source-v1', parent, origin, funding, image(rate), policy,
              'TRUE' if paired else 'FALSE', image(len(rows)), money(capital), money(capital if paired else 0)]
    for ordinal, (sequence, day, available, equity, stale, *other) in enumerate(rows, 1):
        fields += [image(ordinal), image(sequence), day, available, money(equity), image(stale)]
        if paired:
            fields += [money(other[0]), image(other[1])]
    return frame(*fields)


def experiment_id(source, index, method, seed, block, replicates, horizon, policy, coverage, retain, confidence,
                  events=EVENTS):
    fields = ['market-bootstrap-v1', 'splitmix64-reject-low-v1', source, method, image(seed), image(block),
              image(replicates), image(horizon), image(250), policy, image(coverage), 'TRUE' if retain else 'FALSE',
              image(len(confidence)), *map(image, confidence), image(len(PERCENTILES)), *map(image, PERCENTILES),
              image(len(events))]
    for kind, threshold in events:
        fields += [kind, image(threshold)]
    return frame(*fields, index)


def regular():
    """Five minutes on days 2 and 3, each available when the next one opens."""
    return [(f'2024-01-0{d}', f'2024-01-0{d}T14:{i}:00Z', f'2024-01-0{d}T14:{i + 1}:00Z')
            for d in (2, 3) for i in range(30, 35)]


def overnight():
    """14:30, 14:31, then 23:58 to 00:01 of the next UTC date, all one trading day."""
    out = []
    for d in (2, 3):
        day, after = f'2024-01-0{d}', f'2024-01-0{d + 1}'
        for label, available in ((day + 'T14:30', day + 'T14:31'), (day + 'T14:31', day + 'T14:32'),
                                 (day + 'T23:58', day + 'T23:59'), (day + 'T23:59', after + 'T00:00'),
                                 (after + 'T00:00', after + 'T00:01'), (after + 'T00:01', after + 'T00:02')):
            out.append((day, label + ':00Z', available + ':00Z'))
    return out


def cents(*values):
    return [value * UNIT // 100 for value in values]


FREE = (0, 0, 0)
DOLLARS = 100 * UNIT
# name: (funding ticks, strategy endpoints, benchmark endpoints or None, costs, clock)
CASES = {
    'case-a': (DOLLARS, cents(11000, 12100), None, FREE, regular),
    'case-a1': (DOLLARS, cents(11000, 12100), cents(10000, 10000), FREE, regular),
    'case-a2': (DOLLARS, cents(11000, 12100), cents(11000, 12100), FREE, regular),
    'case-a3': (DOLLARS, cents(11000, 12100), cents(10500, 11050), FREE, regular),
    'case-c-fixed': (DOLLARS, cents(11000, 12100), cents(10000, 11000), FREE, regular),
    'case-c-sized': (DOLLARS, cents(11000, 12100), cents(10000, 11000), FREE, regular),
    'overnight': (DOLLARS, cents(11000, 12100), cents(10500, 11050), FREE, overnight),
    'zero-RECOVERS': (100, [100, 100], [0, 100], FREE, regular),
    'zero-TERMINAL': (100, [100, 100], [0, 0], FREE, regular),
    'zero-INTERIOR': (100, [100, 100], [100, 100], FREE, regular),
    'zero-FINAL_ONLY': (100, [100, 100], [100, 0], FREE, regular),
    'case-b': (DOLLARS, cents(13060, 9936), cents(13060, 9460), (UNIT, 0, 100), regular),
}
# Four shares bought at $10 (or $10.10) on day 2 and marked at $18: $132,
# $130.60 and $126 after costs; at $95 a purchase is never affordable.
for n, (fee, slip, first, active, passive) in enumerate(
        [(0, 0, 13200, 9900, 9600), (1, 100, 13060, 9936, 9460), (6, 0, 12600, 9000, 9000),
         (95, 0, 10000, 10000, 10000)], 1):
    CASES[f'case-d-active {n}'] = (DOLLARS, cents(first, active), None, (fee * UNIT, 0, slip), regular)
    CASES[f'case-d-paired {n}'] = (DOLLARS, cents(first, active), cents(first, passive), (fee * UNIT, 0, slip),
                                   regular)
ORDER = ['case-a', 'case-a1', 'case-a2', 'case-a3', 'sampling ok', 'boundaries ok', 'case-c-fixed', 'case-c-sized', 'admission ok',
         'plans ok', 'staleness ok', 'overnight', 'zero-RECOVERS', 'zero-TERMINAL', 'zero-INTERIOR',
         'zero-FINAL_ONLY', 'extremes ok', 'case-b',
         *(f'case-d-{side} {n}' for n in range(1, 5) for side in ('active', 'paired')),
         'minute statistics: all checks passed']
UNDEFINED = {'zero-RECOVERS', 'zero-TERMINAL'}
PARTS = ('alignment', 'source', 'index', 'experiment')
COMPONENTS = ['case-a validation'] + [
    f'{name} {part}' for name in ORDER if name in CASES
    for part in (PARTS[:2] if name in UNDEFINED else PARTS)]
HEX = '([0-9a-f]{64})'


class Malformed(Exception):
    """The program output is not the expected sequence of records."""


def parse(text):
    lines = text.split('\n')
    if lines.pop() != '' or len(lines) != len(ORDER):
        raise Malformed(f'{len(lines)} complete lines, expected {len(ORDER)}')
    found = {}
    for at, (name, line) in enumerate(zip(ORDER, lines), 1):
        pattern = re.escape(name)
        if name in CASES:
            pattern += f' {HEX}' * 4 + (' undefined' if name in UNDEFINED else f' {HEX}' * 2)
        match = re.fullmatch(pattern, line)
        if match is None:
            raise Malformed(f'line {at}: {line[:40]!r}')
        if name in CASES:
            found[name] = match.groups()
    return found


def expected(name, parent, origin):
    capital, active, passive, costs, schedule = CASES[name]
    clock = schedule()
    ends = [i for i, row in enumerate(clock, 1) if i == len(clock) or clock[i][0] != row[0]]
    rows = [(end, clock[end - 1][0], clock[end - 1][2], active[k], 0, *((passive[k], 0) if passive else ()))
            for k, end in enumerate(ends)]
    source = source_id(parent, origin, clock[0][1], capital, rows)
    out = [alignment_id(costs, clock), source]
    if name not in UNDEFINED:
        index = index_id(sampled(140014, 2, 2, 16, 1))
        out += [index, experiment_id(source, index, 'INDEPENDENT', 140014, 1, 16, 2, 'REJECT_STALE', 0, True,
                                     [CONFIDENCE])]
    return out


def reconstruct(found):
    differ = [] if found['case-a'][1] == V11_ROLLING else ['case-a validation']
    for name, (parent, origin, *digests) in found.items():
        differ += [f'{name} {part}' for part, got, want in zip(PARTS, digests, expected(name, parent, origin))
                   if got != want]
    return differ


def main(path):
    try:
        differ = reconstruct(parse(Path(path).read_text()))
    except Malformed as error:
        result, code = {'status': 'malformed', 'reason': str(error), 'checked': [], 'mismatches': []}, MALFORMED_STATUS
    else:
        result = {'status': 'mismatch' if differ else 'match', 'checked': COMPONENTS, 'mismatches': differ}
        code = MISMATCH_STATUS if differ else MATCH_STATUS
    print('IDENTITY-RESULT', json.dumps(result, sort_keys=True), flush=True)
    return code


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
