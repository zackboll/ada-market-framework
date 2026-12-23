# SPDX-License-Identifier: Apache-2.0
"""Detection classifier for the VALIDATION-015 mutation campaign.

A mutant is detected only by the directed program stopping with exactly the declared GNAT
exception and message, or by an oracle report whose evidence is complete and valid and whose
discrepancies are exactly the declared fields. Build failures, signals, timeouts, tracebacks,
other messages and invalid, incomplete or miscounted evidence are never detections, also not
beside a genuine discrepancy. The assertion rule is VALIDATION-013's, unchanged.
"""
from functools import lru_cache
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_benchmarks_detection import ASSERTION, NotDetected, assertion  # noqa: E402,F401
from minute_stability_oracle import CASES, REQUIRED, generate, model  # noqa: E402

FAILURE = 'PROGRAM_ERROR'


@lru_cache(maxsize=1)
def required():
    """Counts that a complete campaign must report, derived without the program."""
    folds = [model(case) for case in generate()]
    done = [f for f in folds if f is not None]
    return {'cases': CASES, 'reports': len(done), 'selection failures': len(folds) - len(done),
            'folds': sum(map(len, done)), 'transitions': sum(map(len, done)),
            'identities': sum(2 + len(f) for f in done), 'evidence_errors': 0}


def report(returncode, stdout, status):
    """The single complete record of a run that must have ended with STATUS."""
    if type(returncode) is not int or returncode != status:
        raise NotDetected(f'oracle exit status {returncode!r}, expected {status}: {stdout[-300:]!r}')
    lines = stdout.splitlines()
    if len(lines) != 2 or lines[1] != f'ORACLE-COMPLETE {status}':
        raise NotDetected(f'incomplete oracle output: {lines[-1:]!r}')
    try:
        record = json.loads(lines[0])
    except json.JSONDecodeError as error:
        raise NotDetected(f'malformed oracle output: {error}') from error
    if not isinstance(record, dict):
        raise NotDetected('malformed oracle output')
    wrong = {name: record.get(name) for name, count in required().items()
             if type(record.get(name)) is not int or record[name] != count}
    if wrong or record.get('uncovered') != [] or record.get('first_error') is not None:
        raise NotDetected(f"evidence {wrong} uncovered {record.get('uncovered')} first {record.get('first_error')}")
    behaviors = record.get('behaviors')
    if not isinstance(behaviors, dict) or any(not behaviors.get(name) for name in REQUIRED):
        raise NotDetected('uncovered behavior')
    kinds = record.get('kinds')
    if not isinstance(kinds, dict) or any(type(n) is not int or n < 1 for n in kinds.values()) \
            or type(record.get('mismatches')) is not int or sum(kinds.values()) != record['mismatches']:
        raise NotDetected(f'malformed discrepancies {kinds!r}')
    return record


def oracle_clean(returncode, stdout):
    record = report(returncode, stdout, 0)
    if record['mismatches']:
        raise NotDetected(f"clean oracle failed: {record['first']}")
    return record


def oracle_detection(returncode, stdout, kinds):
    record = report(returncode, stdout, 3)
    if set(record['kinds']) != set(kinds):
        raise NotDetected(f"discrepancies {sorted(record['kinds'])}, expected {sorted(kinds)}")
    return f"{record['mismatches']} discrepancies in {', '.join(sorted(kinds))}; first {record['first']}"
