# SPDX-License-Identifier: Apache-2.0
"""Detection classifier for the VALIDATION-015 mutation campaign.

Every count of a complete campaign is derived from the generator and the model, not from the
program. A mutant is detected only by the directed program stopping with exactly the declared GNAT
exception and message, or by an oracle report whose evidence is complete and valid and whose
discrepancies are exactly the declared fields. Build failures, signals, timeouts, tracebacks,
other messages and invalid, incomplete or miscounted evidence are never detections, also not
beside a genuine discrepancy. The assertion rule is VALIDATION-013's, unchanged.
"""
from collections import Counter
from functools import lru_cache
import json
import re
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_benchmarks_detection import ASSERTION, NotDetected, assertion  # noqa: E402,F401
from minute_stability_oracle import (  # noqa: E402
    ABSENT, CASES, RATIO, READS, REQUIRED, coordinates, cover, foresee, generate, model, size)

FAILURE = 'PROGRAM_ERROR'


FIELDS = {'cases', 'reports', 'selection failures', 'folds', 'transitions', 'identities', 'exact values', 'ratios',
          'evidence_errors', 'mismatches', 'kinds', 'first_error', 'first', 'behaviors', 'uncovered'}


def compared(case, folds):
    """Metric values compared exactly, and ratios compared for accuracy, in one report."""
    total, shape = size(case['grid']), case['grid']['shape']
    available = 0 if case['metric'] == ABSENT else sum(len(fold['rows']) for fold in folds)
    ratios = available if case['metric'] in RATIO else 0
    exact = total * len(folds) - ratios
    for fold in folds:
        if fold['order']:
            #  One held-out return, and one mean when an immediate neighbor is usable.
            center = coordinates(shape, fold['order'][0])
            near = [o for o in fold['order'] if sum(abs(a - b) for a, b in zip(coordinates(shape, o), center)) == 1]
            ratios += 1 + bool(near and case['metric'] != ABSENT)
    return exact, ratios


@lru_cache(maxsize=1)
def required():
    """Counts that a complete campaign must report, derived without the program."""
    cases = generate()
    folds = [model(case) for case in cases]
    done = [f for f in folds if f is not None]
    counts = [compared(case, f) for case, f in zip(cases, folds) if f is not None]
    return {'cases': CASES, 'reports': len(done), 'selection failures': len(folds) - len(done),
            'folds': sum(map(len, done)), 'transitions': sum(map(len, done)),
            'identities': sum(2 + len(f) for f in done), 'evidence_errors': 0,
            'exact values': sum(exact for exact, _ in counts), 'ratios': sum(ratios for _, ratios in counts)}


@lru_cache(maxsize=1)
def foreseen():
    """How many reports show each required behavior when the program is correct."""
    out = Counter()
    for case in generate():
        folds = model(case)
        if folds is not None:
            seen, want = foresee(case, folds)
            cover(case, dict(want, folds=[dict(f, values=s['values']) for f, s in zip(want['folds'], seen['folds'])]), out)
    return out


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
    if not isinstance(record, dict) or set(record) != FIELDS:
        raise NotDetected('malformed oracle output')
    wrong = {name: record.get(name) for name, count in required().items()
             if type(record.get(name)) is not int or record[name] != count}
    if wrong or record.get('uncovered') != [] or record.get('first_error') is not None:
        raise NotDetected(f"evidence {wrong} uncovered {record.get('uncovered')} first {record.get('first_error')}")
    behaviors = record.get('behaviors')
    if not isinstance(behaviors, dict) or set(behaviors) != set(REQUIRED) or \
            any(type(n) is not int or not 1 <= n <= record['reports'] for n in behaviors.values()):
        raise NotDetected(f'uncovered or malformed behaviors {behaviors!r}')
    kinds = record.get('kinds')
    if not isinstance(kinds, dict) or any(type(n) is not int or n < 1 for n in kinds.values()) \
            or type(record.get('mismatches')) is not int or sum(kinds.values()) != record['mismatches']:
        raise NotDetected(f'malformed discrepancies {kinds!r}')
    named = re.match(r'case [0-9]+ ([a-z_.]+): expected ', record['first']) if type(record['first']) is str else None
    if (status == 3) != bool(kinds) or (named is None if kinds else record['first'] is not None) or \
            named and named[1] not in kinds:
        raise NotDetected(f"status {status} with discrepancies {kinds!r}, first {record['first']!r}")
    #  A count can differ from the model's only if a reported discrepancy concerns a field it reads.
    fields = {kind.rpartition('.')[2] for kind in kinds}
    odd = {n: count for n, count in behaviors.items() if count != foreseen()[n] and not READS.get(n, set()) & fields}
    if odd:
        raise NotDetected(f'behavior counts {odd} without a discrepancy that explains them')
    return record


def oracle_clean(returncode, stdout):
    return report(returncode, stdout, 0)


def oracle_detection(returncode, stdout, kinds):
    record = report(returncode, stdout, 3)
    if set(record['kinds']) != set(kinds):
        raise NotDetected(f"discrepancies {sorted(record['kinds'])}, expected {sorted(kinds)}")
    return f"{record['mismatches']} discrepancies in {', '.join(sorted(kinds))}; first {record['first']}"
