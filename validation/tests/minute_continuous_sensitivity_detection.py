# SPDX-License-Identifier: Apache-2.0
"""Detection classifier for the VALIDATION-012 mutation campaign.

A mutant counts as detected only through positive evidence of the named
reason: an exact assertion or failure message, a golden plus independent
identity mismatch, or an actual oracle value discrepancy with a case, field,
expected and observed value over at least the minimum execution count.
Timeouts, build failures, crashes, malformed output, insufficient coverage
and unrelated failures are never classified as detection.
"""
import json

MINIMUM_EXECUTIONS = 1000


class NotDetected(Exception):
    """The run does not prove the named fault was detected."""


def message_of(stderr):
    """Exception message of a GNAT 'raised NAME : message' last line, or None."""
    lines = stderr.strip().splitlines()
    if not lines or not lines[-1].startswith('raised ') or ' : ' not in lines[-1]:
        return None
    return lines[-1].split(' : ', 1)[1]


def assertion(returncode, stderr, reason):
    """The program must stop with exactly the named message (or prefix ``reason ``)."""
    if returncode == 0:
        raise NotDetected('mutant passed every assertion')
    message = message_of(stderr)
    if message is None:
        raise NotDetected('no exception message: ' + stderr.strip()[-200:])
    if not (message == reason or message.startswith(reason + ' ') or message.startswith(reason + ':')):
        raise NotDetected(f'unrelated failure: {message!r}, expected {reason!r}')
    return message


def oracle_records(stdout):
    """Parse every ORACLE-RESULT line; malformed lines are rejected."""
    records = []
    for line in stdout.splitlines():
        if line.startswith('ORACLE-RESULT '):
            try:
                records.append(json.loads(line[len('ORACLE-RESULT '):]))
            except json.JSONDecodeError as error:
                raise NotDetected(f'malformed oracle output: {error}') from error
    if not records:
        raise NotDetected('no oracle result')
    return records


def oracle_detection(returncode, stdout, campaign='v1'):
    """Require an exact-value discrepancy over sufficient executions."""
    record = {r['campaign']: r for r in oracle_records(stdout)}.get(campaign)
    if record is None:
        raise NotDetected(f'campaign {campaign} absent')
    if record['executions'] < MINIMUM_EXECUTIONS:
        raise NotDetected(f"insufficient executions: {record['executions']}")
    first = record['first']
    if record['mismatches'] == 0 or first is None:
        raise NotDetected('all values match')
    if first['kind'] != 'exact' or first['case'] is None or first['field'] is None:
        raise NotDetected(f'not an exact-value discrepancy: {first}')
    if not isinstance(first['expected'], int) or not isinstance(first['observed'], int) \
            or first['expected'] == first['observed']:
        raise NotDetected(f'unidentified values: {first}')
    if returncode == 0:
        raise NotDetected('oracle exited cleanly despite mismatches')
    return (f"{record['mismatches']} mismatched values in {record.get('differing_cases', '?')} cases over "
            f"{record['executions']} executions; "
            f"first case {first['case']} field {first['field']} expected {first['expected']} "
            f"observed {first['observed']}")


def oracle_clean(returncode, stdout):
    """A clean control: every campaign matches with sufficient executions."""
    records = oracle_records(stdout)
    for record in records:
        if record['mismatches'] or record['executions'] < MINIMUM_EXECUTIONS:
            raise NotDetected(f'clean oracle failed: {record}')
    if returncode != 0:
        raise NotDetected('clean oracle exit status')
    return records
