# SPDX-License-Identifier: Apache-2.0
"""Detection classifier for the VALIDATION-014 mutation campaign.

A mutant is detected only by the program stopping with exactly the expected GNAT
exception and message; by a changed golden plus an identity reconstruction
naming exactly the expected disagreements; or by an oracle discrepancy of the
expected kind inside complete, valid evidence. The assertion and record rules
are VALIDATION-013's and VALIDATION-012's, unchanged, with this task's campaign and
components. Build failures, signals, timeouts, tracebacks, other messages and
malformed or incomplete evidence are never detections.
"""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
import minute_continuous_sensitivity_detection as base  # noqa: E402
from minute_continuous_benchmarks_detection import ASSERTION, NotDetected, assertion  # noqa: E402,F401
from minute_statistics_identity import COMPONENTS, MATCH_STATUS, MISMATCH_STATUS  # noqa: E402
from minute_statistics_oracle import FULL  # noqa: E402

KINDS = ('exact', 'ratio', 'digest', 'outcome')


def oracle_clean(returncode, stdout):
    return base.oracle_clean(returncode, stdout, FULL)


def oracle_detection(returncode, stdout, kind='exact'):
    """Require a discrepancy of KIND while every record is valid and every simulation credited."""
    if kind not in KINDS:
        raise ValueError(kind)
    if kind == 'exact':
        return base.oracle_detection(returncode, stdout, 'v1', FULL)
    records, complete = base.oracle_records(stdout, FULL)
    record = records['v1']
    base._valid(record)
    kinds = record.get('kinds')
    if not isinstance(kinds, dict) or any(k not in KINDS or type(n) is not int or n < 1 for k, n in kinds.items()) \
            or sum(kinds.values()) != record['mismatches']:
        raise NotDetected(f'malformed discrepancy kinds: {kinds!r}')
    if not kinds.get(kind):
        raise NotDetected(f'no {kind} discrepancy: {kinds}')
    if complete.get('status') != 'mismatch' or complete.get('exit') != base.MISMATCH_STATUS:
        raise NotDetected(f'inconsistent closing record: {complete}')
    base._process(returncode, base.MISMATCH_STATUS)
    first = record['first']
    return (f"{kinds} in {record['differing_cases']} cases over {record['executions']} validated executions; first "
            f"case {first['case']} {first['kind']} expected {first['expected']} observed {first['observed']}")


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
