# SPDX-License-Identifier: Apache-2.0
"""Detection classifier for the VALIDATION-012 mutation campaign.

A mutant counts as detected only through positive evidence of the named
reason:

- an exact assertion or failure message;
- a changed golden plus a structured identity result naming exactly the
  expected identity disagreements over well-formed records;
- an exact-value oracle discrepancy (case, field, expected and observed
  integers) in the intended campaign, within complete and valid evidence.

Oracle evidence is complete and valid only when the oracle exits with
exactly MISMATCH_STATUS and prints each full campaign record exactly once plus
one closing ORACLE-COMPLETE record, and every campaign has every output line,
zero evidence errors (malformed, missing, truncated, surplus, nonfinite or
out-of-domain values, process failures) and every expected execution
validated, at least the minimum. Invalid evidence anywhere rejects the run,
even after a genuine discrepancy. Timeouts, build failures, crashes, signals,
unexpected exit statuses, malformed reports, insufficient coverage and
unrelated failures are never classified as detection.
"""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_sensitivity_identity import (  # noqa: E402
    COMPONENTS, MATCH_STATUS, MISMATCH_STATUS as IDENTITY_MISMATCH)
from minute_continuous_sensitivity_oracle import (  # noqa: E402
    CLEAN_STATUS, MINIMUM_EXECUTIONS, MISMATCH_STATUS)

# The complete deterministic campaigns: name and generated case count.
FULL = {'v1': 700, 'v2': 400}
COUNTS = ('cases', 'lines', 'executions', 'expected_executions', 'exact', 'ratios', 'invalid', 'selection',
          'experiments', 'validated_experiments', 'mismatches', 'differing_cases', 'evidence_errors',
          'invalid_cases')
FINDING = ('case', 'field', 'kind', 'expected', 'observed')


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


def _integer(value):
    return type(value) is int


def _finding(value, name):
    if value is None:
        return
    if not isinstance(value, dict) or sorted(value) != sorted(FINDING) or not isinstance(value['kind'], str):
        raise NotDetected(f'malformed oracle output: {name} {value!r}')


def _record(text):
    """One ORACLE-RESULT record with every required field of the right type."""
    try:
        record = json.loads(text)
    except json.JSONDecodeError as error:
        raise NotDetected(f'malformed oracle output: {error}') from error
    if not isinstance(record, dict) or not isinstance(record.get('campaign'), str) or \
            record.get('status') not in ('clean', 'mismatch', 'invalid', 'insufficient') or \
            not all(_integer(record.get(key)) and record[key] >= 0 for key in COUNTS) or \
            not isinstance(record.get('evidence'), dict):
        raise NotDetected(f'malformed oracle output: {text[:200]}')
    for name in ('first', 'first_exact', 'first_error'):
        _finding(record.get(name, 'absent'), name)
    return record


def oracle_records(stdout, full=None):
    """Each full campaign record exactly once, then one ORACLE-COMPLETE record; else NotDetected."""
    full = FULL if full is None else full
    records, complete = {}, None
    for line in stdout.splitlines():
        if not line.startswith('ORACLE-'):
            continue
        if complete is not None:
            raise NotDetected('oracle output after the closing record')
        if line.startswith('ORACLE-RESULT '):
            record = _record(line[len('ORACLE-RESULT '):])
            if record['campaign'] in records:
                raise NotDetected(f"duplicate campaign {record['campaign']}")
            records[record['campaign']] = record
        elif line.startswith('ORACLE-COMPLETE '):
            try:
                complete = json.loads(line[len('ORACLE-COMPLETE '):])
            except json.JSONDecodeError as error:
                raise NotDetected(f'malformed oracle output: {error}') from error
        else:
            raise NotDetected(f'malformed oracle output: {line[:80]}')
    if not records:
        raise NotDetected('no oracle result')
    for name in full:
        if name not in records:
            raise NotDetected(f'campaign {name} absent')
    if set(records) != set(full):
        raise NotDetected(f'unexpected campaigns {sorted(set(records) - set(full))}')
    if not isinstance(complete, dict) or complete.get('campaigns') != list(full):
        raise NotDetected('incomplete oracle output: no closing record for every campaign')
    for name, cases in full.items():
        record = records[name]
        if record['cases'] != cases:
            raise NotDetected(f"campaign {name} incomplete: {record['cases']} cases, expected {cases}")
    return records, complete


def _valid(record):
    """Raise unless the campaign's evidence is complete and valid."""
    name = record['campaign']
    if record['evidence_errors'] or record['status'] == 'invalid' or record['first_error'] is not None:
        raise NotDetected(f"invalid evidence in {name}: {record['evidence_errors']} errors {record['evidence']}, "
                          f"first {record['first_error']}")
    if record['lines'] != record['cases']:
        raise NotDetected(f"incomplete output in {name}: {record['lines']} of {record['cases']} lines")
    if record['validated_experiments'] != record['experiments'] or \
            record['executions'] != record['expected_executions']:
        raise NotDetected(f"incomplete validation in {name}: {record['executions']} of "
                          f"{record['expected_executions']} executions validated")
    if record['executions'] < MINIMUM_EXECUTIONS or record['status'] == 'insufficient':
        raise NotDetected(f"insufficient executions: {record['executions']} in {name}")
    if (record['mismatches'] == 0) != (record['status'] == 'clean') or \
            (record['first'] is None) != (record['mismatches'] == 0):
        raise NotDetected(f'inconsistent oracle record: {record}')


def _process(returncode, wanted):
    if returncode == wanted:
        return
    if returncode == 'timeout':
        raise NotDetected('oracle timeout')
    if returncode == CLEAN_STATUS:
        raise NotDetected('oracle exited cleanly despite its reported result')
    if isinstance(returncode, int) and returncode < 0:
        raise NotDetected(f'oracle terminated by signal {-returncode}')
    raise NotDetected(f'unexpected oracle exit status {returncode}, expected {wanted}')


def oracle_detection(returncode, stdout, campaign='v1', full=None):
    """Require an exact-value discrepancy in CAMPAIGN within complete, valid evidence."""
    records, complete = oracle_records(stdout, full)
    for record in records.values():
        _valid(record)
    record = records[campaign]
    first = record['first_exact']
    if record['mismatches'] == 0 or first is None:
        raise NotDetected(f'no exact-value discrepancy in {campaign}' +
                          (': all values match' if record['mismatches'] == 0 else ''))
    if first['kind'] != 'exact' or not _integer(first['case']) or not _integer(first['field']):
        raise NotDetected(f'not an exact-value discrepancy: {first}')
    if not _integer(first['expected']) or not _integer(first['observed']) or first['expected'] == first['observed']:
        raise NotDetected(f'unidentified values: {first}')
    if complete.get('status') != 'mismatch' or complete.get('exit') != MISMATCH_STATUS:
        raise NotDetected(f'inconsistent closing record: {complete}')
    _process(returncode, MISMATCH_STATUS)
    other = ', '.join(f"{r['campaign']} {r['mismatches']} in {r['differing_cases']} cases"
                      for name, r in records.items() if name != campaign)
    return (f"{record['mismatches']} mismatched values in {record['differing_cases']} cases over "
            f"{record['executions']} validated executions; "
            f"first case {first['case']} field {first['field']} expected {first['expected']} "
            f"observed {first['observed']}; other campaigns: {other}")


def oracle_clean(returncode, stdout, full=None):
    """A clean control: every full campaign present once, valid and matching."""
    records, complete = oracle_records(stdout, full)
    for record in records.values():
        _valid(record)
        if record['mismatches'] or record['status'] != 'clean':
            raise NotDetected(f'clean oracle failed: {record}')
    if complete.get('status') != 'clean' or complete.get('exit') != CLEAN_STATUS:
        raise NotDetected(f'inconsistent closing record: {complete}')
    _process(returncode, CLEAN_STATUS)
    return list(records.values())


def identity_result(returncode, stdout, stderr):
    """The single structured IDENTITY-RESULT record of a reconstruction that ran to completion."""
    if returncode == 'timeout':
        raise NotDetected('identity reconstruction timeout')
    if stderr.strip():
        raise NotDetected('identity reconstruction failed: ' + stderr.strip().splitlines()[-1][:200])
    lines = [line for line in stdout.splitlines() if line.startswith('IDENTITY-RESULT')]
    if len(lines) != 1:
        raise NotDetected(f'{len(lines)} identity results')
    try:
        result = json.loads(lines[0][len('IDENTITY-RESULT'):])
    except json.JSONDecodeError as error:
        raise NotDetected(f'malformed identity result: {error}') from error
    if not isinstance(result, dict):
        raise NotDetected('malformed identity result')
    if result.get('status') == 'malformed':
        raise NotDetected(f"malformed identity records: {result.get('reason')}")
    if result.get('checked') != COMPONENTS or not isinstance(result.get('mismatches'), list):
        raise NotDetected(f'incomplete identity result: {result}')
    return result


def identity_detection(returncode, stdout, stderr, expected):
    """Require exactly the EXPECTED identity disagreements over well-formed records."""
    result = identity_result(returncode, stdout, stderr)
    if result['status'] != 'mismatch' or returncode != IDENTITY_MISMATCH:
        raise NotDetected(f"identity reconstruction {result['status']} with exit status {returncode}")
    if result['mismatches'] != list(expected):
        raise NotDetected(f"identity mismatches {result['mismatches']}, expected {list(expected)}")
    return 'identity mismatch: ' + ', '.join(result['mismatches'])


def identity_clean(returncode, stdout, stderr):
    """A clean control: every identity reconstructed and matched."""
    result = identity_result(returncode, stdout, stderr)
    if result['status'] != 'match' or result['mismatches'] or returncode != MATCH_STATUS:
        raise NotDetected(f'clean identity failed: {result}')
    return result
