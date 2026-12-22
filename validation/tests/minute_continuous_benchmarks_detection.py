# SPDX-License-Identifier: Apache-2.0
"""Detection classifier for the VALIDATION-013 mutation campaign.

A mutant is detected only by the program stopping with exactly the expected
GNAT exception and message; a changed golden plus a structured identity
result naming exactly the expected disagreements; or an exact-value oracle
discrepancy inside complete, valid evidence with every expected execution
validated (at least 1,000 per campaign). Signals, timeouts, build failures,
other exceptions, other messages, malformed or incomplete reports and
unrelated failures are never detections.

The oracle and identity report rules are VALIDATION-012's, unchanged, with
this task's campaigns and components. Assertions use the stricter rule below
instead of VALIDATION-012's, which checks neither the exception nor signals.
"""
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).parent))
import minute_continuous_sensitivity_detection as base  # noqa: E402
from minute_continuous_benchmarks_identity import COMPONENTS, MATCH_STATUS, MISMATCH_STATUS  # noqa: E402
from minute_continuous_benchmarks_oracle import FULL_CASES, FULL_V2, campaign_v2  # noqa: E402

FULL = {'v1': FULL_CASES, 'v2': len(campaign_v2(FULL_V2))}
NotDetected = base.NotDetected
message_of = base.message_of
# GNAT exits with 1 after reporting an unhandled exception.
FAILURE_STATUS = 1
RAISED = re.compile(r'\n?raised ([A-Z][A-Z0-9_.]*) : ([^\n]+)\n?')
ASSERTION = 'ADA.ASSERTIONS.ASSERTION_ERROR'
EXECUTION = 'MARKET.BACKTEST.EXECUTION_FAILURE'


def assertion(returncode, stderr, expected):
    """Require exactly EXPECTED, an (exception name, whole message) pair.

    Standard error must hold that single report and nothing else. No named
    message has a variable part, so messages are compared whole.
    """
    if returncode == 0:
        raise NotDetected('mutant passed every assertion')
    if type(returncode) is not int or returncode != FAILURE_STATUS:
        raise NotDetected(f'exit status {returncode!r}, expected {FAILURE_STATUS}')
    match = RAISED.fullmatch(stderr)
    if match is None:
        raise NotDetected('not one exception report: ' + repr(stderr[-200:]))
    if match.groups() != tuple(expected):
        raise NotDetected(f'unrelated failure: {match.groups()!r}, expected {tuple(expected)!r}')
    return ' : '.join(match.groups())


def oracle_records(stdout):
    return base.oracle_records(stdout, FULL)


def oracle_detection(returncode, stdout, campaign='v1'):
    return base.oracle_detection(returncode, stdout, campaign, FULL)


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
