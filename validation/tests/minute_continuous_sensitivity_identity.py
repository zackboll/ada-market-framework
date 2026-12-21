# SPDX-License-Identifier: Apache-2.0
"""Rebuild every VALIDATION-012 identity for Case A from its definition.

Only opaque upstream digests (VALIDATION-009 selection-v2, VALIDATION-011
traces, replay slices) are taken from the program output. Scenario policy,
scenario set, frozen schedule, per-scenario and experiment framings are all
reconstructed here, and the minute plan digest is rebuilt from geometry.

The Case A records are validated structurally before any digest is compared:
one 'case-a' line, scenario ordinals 1 to 3 and fold ordinals 1 and 2 exactly
once, each with its exact field count and lowercase SHA-256 digests. Every
identity is then compared and every disagreement reported, not only the
first. One IDENTITY-RESULT JSON line reports the outcome. Exit status: 0 all
identities match; 3 (MISMATCH_STATUS) the records are well formed and named
identities disagree; 4 (MALFORMED_STATUS) the records are malformed, so no
identity was compared. Any other status (an uncaught error exits 1) is a
failure of the reconstruction itself, never an identity result.
"""
import json
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_trace import digest, framed, replay  # noqa: E402

UNIT = 10**8
MATCH_STATUS = 0
MISMATCH_STATUS = 3
MALFORMED_STATUS = 4
DIGEST = re.compile(r'[0-9a-f]{64}')
# Every identity compared, in order. 'validation N' is scenario N's continuous
# identity; 'scenario N' its cost-scenario identity.
COMPONENTS = ['schedule', *(f'{kind} {n}' for n in (1, 2, 3) for kind in ('validation', 'scenario')), 'experiment']


def image(value):
    """Ada 'Image of a nonnegative integer keeps a leading space."""
    return f' {value}' if value >= 0 else str(value)


def money(ticks):
    return f'{ticks // UNIT}.{ticks % UNIT:08}'


def policy_id(fixed, rate, slip):
    return digest(framed('market-sensitivity-cost-v1', fixed, rate, slip))


def set_id(points, baseline):
    data = framed('market-sensitivity-scenario-set-v1', baseline, len(points))
    for point in points:
        data += framed(policy_id(*point), policy_id(*point))
    return digest(data)


def plan_id(kind):
    start = 6 if kind == 'ROLLING' else 1
    return digest(framed('market-validation-minute-plan-v1', kind, ' 1', ' 15', ' 1', ' 1', ' 1', ' 0', ' 0',
                         'REJECT', *(f' {x}' for x in [1, 1, 5, 6, 6, 10, start, start, 10, 11, 11, 15])))


class Malformed(Exception):
    """The Case A records are not in the expected format."""


def records(lines, tag, ordinals, digests):
    """Records tagged TAG, keyed by ordinal: each exactly once with DIGESTS digests."""
    found = {}
    for line in lines:
        fields = line.split()
        if not fields or fields[0] != tag:
            continue
        if len(fields) != 2 + digests:
            raise Malformed(f'{tag}: {len(fields)} fields, expected {2 + digests}')
        if fields[1] not in ordinals or fields[1] in found:
            raise Malformed(f'{tag}: unexpected or repeated ordinal {fields[1]!r}')
        if not all(DIGEST.fullmatch(f) for f in fields[2:]):
            raise Malformed(f'{tag} {fields[1]}: malformed digest')
        found[fields[1]] = fields[2:]
    if sorted(found) != sorted(ordinals):
        raise Malformed(f'{tag}: ordinals {sorted(found)}, expected {sorted(ordinals)}')
    return [found[n] for n in ordinals]


def parse(lines):
    """(head digests, scenario records, fold records) of a well-formed Case A output."""
    known = ('case-a', 'case-a-scenario', 'case-a-fold')
    for line in lines:
        tag = (line.split() or [''])[0]
        if tag.startswith('case-a') and tag not in known:
            raise Malformed(f'unknown Case A record {tag!r}')
    if not lines or (lines[0].split() or [''])[0] != 'case-a':
        raise Malformed('first line is not the case-a record')
    head = lines[0].split()
    if len(head) != 3 or not all(DIGEST.fullmatch(f) for f in head[1:]) or \
            sum((line.split() or [''])[0] == 'case-a' for line in lines) != 1:
        raise Malformed('case-a record')
    return head[1:], records(lines, 'case-a-scenario', ['1', '2', '3'], 3), records(lines, 'case-a-fold', ['1', '2'], 4)


def reconstruct(head, scenarios, folds):
    """Names of the identities that disagree with their reconstruction, in COMPONENTS order."""
    differ = []
    source = replay([1, 2, 3], True)
    plan = plan_id('ROLLING')
    # Frozen schedule: geometry and selection evidence, no financial outcome.
    data = framed('market-validation-minute-frozen-schedule-v1', source, plan, image(2))
    for n, (training, selection, parameter, configuration) in enumerate(folds, 1):
        first, last = (1, 5) if n == 1 else (6, 10)
        data += framed(image(n), image(first), image(first), image(last), image(last + 1), image(last + 1),
                       image(last + 5), training, selection, image(2), image(0), image(1), parameter, configuration)
    schedule = digest(data)
    if schedule != head[0]:
        differ.append('schedule')
    points = [(100_000_000, 0, 0), (0, 0, 0), (0, 0, 100)]
    baseline_validation = scenarios[1][2]
    experiment = framed('market-validation-minute-cost-sensitivity-v1', baseline_validation, schedule,
                        set_id(points, 2), image(3), image(2))
    for n, ((row_id, trace, validation), point) in enumerate(zip(scenarios, points), 1):
        # Each scenario's continuous identity binds source, plan and its own trace.
        if digest(framed('market-validation-minute-continuous-v1', source, plan, trace)) != validation:
            differ.append(f'validation {n}')
        fixed, rate, slip = point
        row = framed('market-validation-minute-cost-scenario-v1', baseline_validation, schedule, policy_id(*point),
                     money(100 * UNIT), ' 10.00000000', money(fixed), image(rate), image(slip),
                     'CASH_CONSTRAINED_NEXT_ELIGIBLE_MINUTE_OPEN', image(250), source, trace, validation)
        if digest(row) != row_id:
            differ.append(f'scenario {n}')
        # The experiment frames the reported rows, so a scenario disagreement
        # stays attributed to its scenario rather than cascading.
        experiment += framed(row_id)
    if digest(experiment) != head[1]:
        differ.append('experiment')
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
        print('identity reconstruction: schedule, 3 scenarios and experiment match')
    return code


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
