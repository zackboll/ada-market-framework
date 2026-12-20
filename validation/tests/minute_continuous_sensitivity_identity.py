# SPDX-License-Identifier: Apache-2.0
"""Rebuild every VALIDATION-012 identity for Case A from its definition.

Only opaque upstream digests (VALIDATION-009 selection-v2, VALIDATION-011
traces, replay slices) are taken from the program output. Scenario policy,
scenario set, frozen schedule, per-scenario and experiment framings are all
reconstructed here, and the minute plan digest is rebuilt from geometry.
"""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_trace import digest, framed, replay  # noqa: E402

UNIT = 10**8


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


def main(path):
    lines = Path(path).read_text().splitlines()
    head = lines[0].split()
    scenarios = [line.split() for line in lines if line.startswith('case-a-scenario')]
    folds = [line.split() for line in lines if line.startswith('case-a-fold')]
    assert head[0] == 'case-a' and len(scenarios) == 3 and len(folds) == 2
    source = replay([1, 2, 3], True)
    plan = plan_id('ROLLING')
    # Frozen schedule: geometry and selection evidence, no financial outcome.
    data = framed('market-validation-minute-frozen-schedule-v1', source, plan, image(2))
    for n, (_, _, training, selection, parameter, configuration) in enumerate(folds, 1):
        first, last = (1, 5) if n == 1 else (6, 10)
        data += framed(image(n), image(first), image(first), image(last), image(last + 1), image(last + 1),
                       image(last + 5), training, selection, image(2), image(0), image(1), parameter, configuration)
    schedule = digest(data)
    assert schedule == head[1], 'frozen schedule identity'
    points = [(100_000_000, 0, 0), (0, 0, 0), (0, 0, 100)]
    baseline_validation = scenarios[1][4]
    experiment = framed('market-validation-minute-cost-sensitivity-v1', baseline_validation, schedule,
                        set_id(points, 2), image(3), image(2))
    for (_, ordinal, row_id, trace, validation), point in zip(scenarios, points):
        # Each scenario's continuous identity binds source, plan and its own trace.
        assert digest(framed('market-validation-minute-continuous-v1', source, plan, trace)) == validation
        fixed, rate, slip = point
        row = framed('market-validation-minute-cost-scenario-v1', baseline_validation, schedule, policy_id(*point),
                     money(100 * UNIT), ' 10.00000000', money(fixed), image(rate), image(slip),
                     'CASH_CONSTRAINED_NEXT_ELIGIBLE_MINUTE_OPEN', image(250), source, trace, validation)
        assert digest(row) == row_id, ('scenario identity', ordinal)
        experiment += framed(row_id)
    assert digest(experiment) == head[2], 'experiment identity'
    print('identity reconstruction: schedule, 3 scenarios and experiment match')


if __name__ == '__main__':
    main(sys.argv[1])
