# SPDX-License-Identifier: Apache-2.0
"""Rebuild the VALIDATION-013 comparison identity for Case A3 from its definition.

Only opaque upstream digests are taken from the program output: the
VALIDATION-011 validation identity, the frozen schedule digest, the
underlying market-benchmark-comparison-minute-v1 identity, the passive
benchmark identity and the per-fold training, selection, parameter,
configuration and lifecycle digests. Every fold financial value is derived
here from the Case A3 fixture: ten shares active, five shares passive at $10,
zero costs, closes $11 at each fold's last minute and $12.10 on day 3.

The schedule digest and VALIDATION-011 identity are themselves checked
against the VALIDATION-012 reconstruction. Records are validated
structurally before any digest is compared. One IDENTITY-RESULT JSON line;
exit 0 match, 3 well-formed records with named disagreements, 4 malformed.
"""
import json
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_trace import digest, framed  # noqa: E402

UNIT = 10**8
MATCH_STATUS = 0
MISMATCH_STATUS = 3
MALFORMED_STATUS = 4
DIGEST = re.compile(r'[0-9a-f]{64}')
COMPONENTS = ['validation', 'schedule', 'comparison']
V11_ROLLING = '8d8ed29635093b4a0d31a22b57d2b8bb1dc5c7b265e7b431bfe0f9552239f38f'
V11_SCHEDULE = 'c2253f339eb47a3ebbf1e3f194be575788aab8d4ae3f6d5dd19f5d01e43025fb'


def money(ticks):
    sign = '-' if ticks < 0 else ''
    return f'{sign}{abs(ticks) // UNIT}.{abs(ticks) % UNIT:08}'


class Malformed(Exception):
    """The Case A3 identity records are not in the expected format."""


def parse(lines):
    heads = [line.split() for line in lines if line.startswith('identity-head')]
    folds = {}
    for line in lines:
        fields = line.split()
        if fields and fields[0] == 'identity-fold':
            if len(fields) != 7 or fields[1] not in ('1', '2') or fields[1] in folds:
                raise Malformed(f'identity-fold record {fields[:2]}')
            folds[fields[1]] = fields[2:]
    cases = [line.split() for line in lines if line.startswith('case-a ')]
    if len(heads) != 1 or len(heads[0]) != 5 or len(cases) != 1 or len(cases[0]) != 4 or sorted(folds) != ['1', '2']:
        raise Malformed('identity-head, case-a or fold records')
    values = heads[0][1:] + cases[0][1:] + [d for n in ('1', '2') for d in folds[n]]
    if not all(DIGEST.fullmatch(v) for v in values):
        raise Malformed('malformed digest')
    return heads[0][1:], cases[0][3], [folds['1'], folds['2']]


def side(entry, exit_, buys):
    """Framed side: equities and costs as money images, then six counts."""
    return [money(entry), money(exit_), money(exit_ - entry), money(0), money(0), buys, 0, 0, 0, 0, 0]


def reconstruct(head, observed, folds):
    validation, schedule, financial, benchmark = head
    differ = []
    if validation != V11_ROLLING:
        differ.append('validation')
    if schedule != V11_SCHEDULE:
        differ.append('schedule')
    data = framed('market-validation-minute-benchmark-comparison-v1', validation, schedule, financial, benchmark,
                  250, 2)
    # Active: 10 shares bought once at opening 2 of fold 1 (cash $0). The
    # minute-34 sale target is retired at the boundary (one cancellation),
    # and fold 2's repeated target equals the holding, so it never trades:
    # equity $110 then $121. Passive: five shares bought once at opening 2
    # of fold 1 and carried, $105 then $110.50. No fees, slippage, deferral,
    # missing opening or stale mark occurs in either ledger.
    active = [(10_000, 11_000), (11_000, 12_100)]
    passive = [(10_000, 10_500), (10_500, 11_050)]
    for n, (training, selection, parameter, configuration, lifecycle) in enumerate(folds, 1):
        (a0, a1), (p0, p1) = [[v * UNIT // 100 for v in pair] for pair in (active[n - 1], passive[n - 1])]
        first, last = 5 * n - 4, 5 * n
        data += framed(n, 1, training, selection, parameter, configuration, lifecycle, first, last,
                       f'2024-01-0{n + 1}', f'2024-01-0{n + 1}', 1,
                       *side(a0, a1, int(n == 1)), *side(p0, p1, int(n == 1)), money((a1 - a0) - (p1 - p0)),
                       int(n == 1), f'{int(n == 1)}{int(n == 1)}00')
    data += framed(0, 0, 1, 1)
    if digest(data) != observed:
        differ.append('comparison')
    return differ


def main(path):
    try:
        differ = reconstruct(*parse(Path(path).read_text().splitlines()))
    except Malformed as error:
        result, code = {'status': 'malformed', 'reason': str(error), 'checked': [], 'mismatches': []}, MALFORMED_STATUS
    else:
        result = {'status': 'mismatch' if differ else 'match', 'checked': COMPONENTS, 'mismatches': differ}
        code = MISMATCH_STATUS if differ else MATCH_STATUS
    print('IDENTITY-RESULT', json.dumps(result, sort_keys=True), flush=True)
    if code == MATCH_STATUS:
        print('identity reconstruction: validation, schedule and comparison match')
    return code


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
