# SPDX-License-Identifier: Apache-2.0
"""Detection classifier for the VALIDATION-014 mutation campaign.

A mutant is detected only by the program stopping with exactly the expected GNAT
exception and message; by a changed golden plus an identity reconstruction
naming exactly the expected disagreements; or by an oracle discrepancy of the
expected kind inside complete, valid evidence. Event faults must produce exactly
the named accounting discrepancies. No report counts unless its sampling and event
classifications equal what the admitted plans require, for the campaign and for the
supplemental fixtures, which are validated and reported apart. The assertion and
record rules are VALIDATION-013's and VALIDATION-012's, unchanged, with this task's
campaign and components. Build failures, signals, timeouts, tracebacks, other messages and
malformed or incomplete evidence are never detections.
"""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
import minute_continuous_sensitivity_detection as base  # noqa: E402
from minute_continuous_benchmarks_detection import ASSERTION, NotDetected, assertion  # noqa: E402,F401
from minute_statistics_identity import COMPONENTS, MATCH_STATUS, MISMATCH_STATUS  # noqa: E402
from minute_statistics_oracle import (  # noqa: E402
    EVENT_FIELDS, EVENT_KINDS, EVENTS, FULL, NEAR_ONE, SUPPLEMENTAL, SUPPLEMENTAL_REPLICATES, predict_supplemental, sampling)

KINDS = ('exact', 'ratio', 'digest', 'outcome', 'retention', 'quantile', *EVENT_KINDS)


def reconciled(record, required):
    """Raise unless RECORD has exactly the REQUIRED counts and verified every classification."""
    wrong = {name: record.get(name) for name, count in required.items()
             if type(record.get(name)) is not int or record[name] != count}
    if wrong:
        raise NotDetected(f'sampling evidence {wrong}, required {({name: required[name] for name in wrong})}')
    near, differ = record.get('borderline_classifications'), record.get('disagreements')
    if type(near) is not int or type(differ) is not int or not 0 <= near <= required['classifications'] or \
            not 0 <= differ <= required['classifications']:
        raise NotDetected(f'borderline classifications {near}, disagreements {differ}')
    return record


def classified(record):
    """Raise unless the campaign sampled what its plans admit and verified every event classification."""
    want = sampling()
    reconciled(record, {**want, 'replicates compared': want['replicates'],
                        'verified_classifications': want['classifications'], 'unchecked_classifications': 0})
    #  Every printed frequency compares all fields, except a fraction without a denominator.
    printed, fields = len(EVENTS) * (want['bootstraps'] + want['twins']), record.get('event_fields')
    if type(fields) is not int or not (len(EVENT_FIELDS) - 1) * printed <= fields <= len(EVENT_FIELDS) * printed:
        raise NotDetected(f'event fields {fields} for {printed} frequencies')
    return record


def discrepancies(record):
    kinds = record.get('kinds')
    if not isinstance(kinds, dict) or any(k not in KINDS or type(n) is not int or n < 1 for k, n in kinds.items()) \
            or sum(kinds.values()) != record['mismatches']:
        raise NotDetected(f'malformed discrepancy kinds: {kinds!r}')
    return kinds


def supplemental(stdout):
    """The one SUPPLEMENTAL-RESULT record, complete and valid; else NotDetected."""
    lines = [line for line in stdout.splitlines() if line.startswith('SUPPLEMENTAL-')]
    if len(lines) != 1 or not lines[0].startswith('SUPPLEMENTAL-RESULT '):
        raise NotDetected(f'{len(lines)} supplemental records')
    try:
        record = json.loads(lines[0][len('SUPPLEMENTAL-RESULT '):])
    except json.JSONDecodeError as error:
        raise NotDetected(f'malformed supplemental record: {error}') from error
    if not isinstance(record, dict) or record.get('evidence_errors') != 0 or record.get('evidence') != {} or \
            record.get('first_error', '') is not None or record.get('status') not in ('clean', 'mismatch'):
        raise NotDetected(f'invalid supplemental evidence: {str(record)[:300]}')
    near = sum(row[12] == NEAR_ONE for fixture in SUPPLEMENTAL for row in predict_supplemental(fixture)['experiment'][1])
    total = SUPPLEMENTAL_REPLICATES * len(EVENTS)
    reconciled(record, {'fixtures': len(SUPPLEMENTAL), 'validated': len(SUPPLEMENTAL), 'near_one': near,
                        'replicates': SUPPLEMENTAL_REPLICATES, 'replicates compared': SUPPLEMENTAL_REPLICATES,
                        'classifications': total, 'verified_classifications': total, 'unchecked_classifications': 0})
    found = record.get('mismatches')
    if type(found) is not int or (found == 0) != (record['status'] == 'clean') or \
            (found == 0) != (record.get('first', '') is None):
        raise NotDetected(f'inconsistent supplemental record: {str(record)[:300]}')
    discrepancies(record)
    return record


def oracle_clean(returncode, stdout):
    extra = supplemental(stdout)
    if extra['status'] != 'clean':
        raise NotDetected(f"supplemental discrepancies {extra['kinds']}")
    return [classified(record) for record in base.oracle_clean(returncode, stdout, FULL)]


def oracle_detection(returncode, stdout, kind='exact', apart=None):
    """Require a discrepancy of KIND while every record is valid and every simulation credited.

    A set of kinds must equal the kinds reported by the campaign and the supplemental
    fixtures together, with nothing else beside them. APART, if given, must equal the
    kinds of the supplemental fixtures alone.
    """
    exactly = kind if isinstance(kind, (set, frozenset)) else None
    if not (exactly or {kind}) <= set(KINDS):
        raise ValueError(kind)
    records, complete = base.oracle_records(stdout, FULL)
    record, extra = classified(records['v1']), supplemental(stdout)
    if kind == 'exact':
        return base.oracle_detection(returncode, stdout, 'v1', FULL)
    base._valid(record)
    kinds, others = discrepancies(record), discrepancies(extra)
    if exactly is not None and set(kinds) | set(others) != exactly:
        raise NotDetected(f'discrepancies {sorted({*kinds, *others})}, expected {sorted(exactly)}')
    if exactly is None and not kinds.get(kind):
        raise NotDetected(f'no {kind} discrepancy: {kinds}')
    if apart is not None and set(others) != set(apart):
        raise NotDetected(f'supplemental discrepancies {sorted(others)}, expected {sorted(apart)}')
    if complete.get('status') != 'mismatch' or complete.get('exit') != base.MISMATCH_STATUS:
        raise NotDetected(f'inconsistent closing record: {complete}')
    base._process(returncode, base.MISMATCH_STATUS)
    first = record['first'] or extra['first']
    return (f"{kinds} in {record['differing_cases']} cases over {record['executions']} validated executions; first "
            f"{'case' if record['first'] else 'fixture'} {first['case']} {first['kind']} expected {first['expected']} "
            f"observed {first['observed']}; supplemental {others}")


def identity_result(returncode, stdout, stderr):
    saved, base.COMPONENTS = base.COMPONENTS, COMPONENTS
    try:
        return base.identity_result(returncode, stdout, stderr)
    finally:
        base.COMPONENTS = saved


def identity_clean(returncode, stdout, stderr):
    result = identity_result(returncode, stdout, stderr)
    if result['status'] != 'match' or result['mismatches'] or returncode != MATCH_STATUS:
        raise NotDetected(f'clean identity failed: {result}')
    return result


def identity_detection(returncode, stdout, stderr, expected):
    """Require exactly the components for which EXPECTED holds, and at least one."""
    result = identity_result(returncode, stdout, stderr)
    if result['status'] != 'mismatch' or returncode != MISMATCH_STATUS:
        raise NotDetected(f"identity reconstruction {result['status']} with exit status {returncode}")
    wanted = [name for name in COMPONENTS if expected(name)]
    if not wanted or result['mismatches'] != wanted:
        raise NotDetected(f"identity mismatches {result['mismatches']}, expected {wanted}")
    return f'{len(wanted)} identity mismatches: {wanted[0]} .. {wanted[-1]}'
