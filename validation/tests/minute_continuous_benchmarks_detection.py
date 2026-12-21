# SPDX-License-Identifier: Apache-2.0
"""Detection classifier for the VALIDATION-013 mutation campaign.

Reuses the VALIDATION-012 rules unchanged: a mutant is detected only by an
exact named assertion or failure message; a changed golden plus a
structured identity result naming exactly the expected disagreements; or an
exact-value oracle discrepancy inside complete, valid evidence with every
expected execution validated (at least 1,000). Timeouts, build failures,
crashes, malformed or incomplete reports and unrelated failures are never
detections. Only the campaign map and the identity components differ.
"""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
import minute_continuous_sensitivity_detection as base  # noqa: E402
from minute_continuous_benchmarks_identity import COMPONENTS, MATCH_STATUS, MISMATCH_STATUS  # noqa: E402
from minute_continuous_benchmarks_oracle import FULL_CASES  # noqa: E402

FULL = {'v1': FULL_CASES}
NotDetected = base.NotDetected
assertion = base.assertion
message_of = base.message_of


def oracle_records(stdout):
    return base.oracle_records(stdout, FULL)


def oracle_detection(returncode, stdout):
    return base.oracle_detection(returncode, stdout, 'v1', FULL)


def oracle_clean(returncode, stdout):
    return base.oracle_clean(returncode, stdout, FULL)


def identity_result(returncode, stdout, stderr):
    """Like VALIDATION-012, against this task's identity components."""
    saved = base.COMPONENTS
    base.COMPONENTS = COMPONENTS
    try:
        return base.identity_result(returncode, stdout, stderr)
    finally:
        base.COMPONENTS = saved


def identity_detection(returncode, stdout, stderr, expected):
    result = identity_result(returncode, stdout, stderr)
    if result['status'] != 'mismatch' or returncode != MISMATCH_STATUS:
        raise NotDetected(f"identity reconstruction {result['status']} with exit status {returncode}")
    if result['mismatches'] != list(expected):
        raise NotDetected(f"identity mismatches {result['mismatches']}, expected {list(expected)}")
    return 'identity mismatch: ' + ', '.join(result['mismatches'])


def identity_clean(returncode, stdout, stderr):
    result = identity_result(returncode, stdout, stderr)
    if result['status'] != 'match' or result['mismatches'] or returncode != MATCH_STATUS:
        raise NotDetected(f'clean identity failed: {result}')
    return result
