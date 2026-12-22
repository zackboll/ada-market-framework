# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the VALIDATION-014 oracle, identity and classifier.

The real oracle runs as a subprocess against a stand-in program that prints the
oracle's own prediction as the Ada program would, or a corruption of it. No
Ada build is needed. Only complete, valid, matching evidence may be certified,
and invalid evidence may never count as detection, even beside a discrepancy.

Run: python3 -B validation/tests/test_minute_statistics_detection.py
"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
import minute_statistics_identity as identity  # noqa: E402
import minute_statistics_oracle as oracle  # noqa: E402
from minute_statistics_detection import (  # noqa: E402
    ASSERTION, NotDetected, assertion, identity_clean, identity_detection, oracle_clean, oracle_detection)

CASES = oracle.campaign()
GOLDEN = (HERE / 'minute_statistics_golden.txt').read_text()
PARENT, ORIGIN = 'a' * 64, 'b' * 64


def number(value):
    return 'NA' if value is None else f'{oracle.decimal(value):.25E}'


def render_side(prior, equity, evidence):
    change = oracle.Fraction(equity - prior, prior) if prior else None
    return [prior, equity, number(change), evidence[2], *evidence]


def render(case, design, simulated, paired):
    """One predicted record in the program's own layout."""
    want = oracle.predict(case, design, simulated, paired)
    if isinstance(want, str):
        return [want]
    source = want['source'](PARENT, ORIGIN)
    lines = [['PAIRED' if paired else 'ACTIVE', PARENT, ORIGIN, PARENT, ORIGIN, source, want['alignment'],
              want['funding'], want['count'], oracle.RATE, *want['counts']]]
    for k, (first, last, day, label, available) in enumerate(want['sessions']):
        lines.append(['ROW', f'2024-01-{day:02}', available, label, k + 1, last, first, last,
                      *(x for side in want['both'] for x in render_side(*side[k]))])
    if want['experiment'] is None:
        return [' '.join(map(str, line)) for line in [*lines, ['UNDEFINED']]]
    historical, table, distributions = want['experiment']
    lines += [['RUN', want['index'], want['id'](source)], ['HIST', *map(number, historical)]]
    lines += [['PATH', *map(number, row)] for row in table] if design[7] else []
    lines += [['DIST', *counted, *map(number, values)] for counted, values in distributions]
    for k, op, bound in oracle.EVENTS:
        known = [row[k] for row in table if row[k] is not None]
        hits = sum(oracle.matching(op, oracle.decimal(v), oracle.decimal(bound)) for v in known)
        lines.append(['FREQ', hits, len(known), len(table) - len(known),
                      number(oracle.Fraction(hits, len(known)) if known else None)])
    return [' '.join(map(str, line)) for line in [*lines, ['END']]]


def predicted():
    lines = []
    for case, design in CASES:
        simulated = oracle.simulate(case)
        lines += [simulated] if isinstance(simulated, str) else [
            line for paired in (False, True) for line in render(case, design, simulated, paired)]
    return [*lines, 'COMPLETE']


def run_oracle(lines, status=0, total=oracle.GENERATED):
    with tempfile.TemporaryDirectory() as directory:
        data, stub = Path(directory) / 'out.txt', Path(directory) / 'stub'
        data.write_text(''.join(line + '\n' for line in lines))
        stub.write_text(f'#!/bin/sh\ncat > /dev/null\ncat {data}\nexit {status}\n')
        os.chmod(stub, 0o755)
        run = subprocess.run([sys.executable, '-B', HERE / 'minute_statistics_oracle.py', stub, str(total)],
                             capture_output=True, text=True, timeout=900)
    return run.returncode, run.stdout


def edit(lines, tag, field, change, skip=0):
    """Change one field of the first line with TAG (after SKIP such lines) whose field is a number."""
    for at, line in enumerate(lines):
        fields = line.split()
        if fields[0] == tag and fields[field] != 'NA':
            if skip == 0:
                fields[field] = change(fields[field])
                return lines[:at] + [' '.join(fields)] + lines[at + 1:]
            skip -= 1
    raise AssertionError(tag)


class EndToEnd(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lines = predicted()

    def rejected(self, lines, status=0, total=oracle.GENERATED):
        code, stdout = run_oracle(lines, status, total)
        self.assertEqual(code, oracle.INVALID_STATUS, stdout[:400])
        for kind in ('exact', 'ratio', 'digest', 'outcome'):
            with self.assertRaises(NotDetected):
                oracle_detection(code, stdout, kind)
        with self.assertRaises(NotDetected):
            oracle_clean(code, stdout)
        return stdout

    def test_clean_prediction_is_certified(self):
        records = oracle_clean(*run_oracle(self.lines))
        self.assertGreaterEqual(records[0]['executions'], oracle.MINIMUM_EXECUTIONS)

    def test_possible_wrong_values_are_discrepancies(self):
        def bump(text):
            return str(int(text) + 1)
        changes = {'endpoint equity': ('exact', edit(self.lines, 'ROW', 9, bump)),
                   'source identity': ('digest', edit(self.lines, 'ACTIVE', 5, lambda _: 'c' * 64)),
                   'index identity': ('digest', edit(self.lines, 'RUN', 1, lambda _: 'c' * 64)),
                   'historical return': ('ratio', edit(self.lines, 'HIST', 2, lambda _: '0.123')),
                   'replicate metric': ('ratio', edit(self.lines, 'PATH', 1, lambda _: '9.5')),
                   'availability': ('exact', edit(self.lines, 'HIST', 1, lambda _: 'NA'))}
        for name, (kind, lines) in changes.items():
            with self.subTest(name):
                code, stdout = run_oracle(lines)
                self.assertEqual(code, 3, stdout[:400])
                oracle_detection(code, stdout, kind)
                with self.assertRaises(NotDetected):
                    oracle_clean(code, stdout)
                if kind != 'exact':
                    with self.assertRaises(NotDetected):
                        oracle_detection(code, stdout, 'outcome')

    def test_invalid_evidence_never_detects(self):
        lines = self.lines
        late = 40                                 # a record well after the first discrepancy
        corruptions = {
            'missing end': lines[:-1], 'surplus line': [*lines, 'COMPLETE'], 'empty': [],
            'truncated run': lines[:len(lines) // 2], 'missing row': [x for n, x in enumerate(lines) if n != 1],
            'nonfinite': edit(lines, 'HIST', 1, lambda _: '+Inf*******', late),
            'malformed ratio': edit(lines, 'HIST', 1, lambda _: '1.2.3', late),
            'malformed digest': edit(lines, 'ACTIVE', 5, lambda x: x[:-1] + 'Z', late),
            'truncated digest': edit(lines, 'RUN', 1, lambda x: x[:-1], late),
            'negative wealth': edit(lines, 'HIST', 1, lambda _: '-0.5', late),
            'fractional ruin': edit(lines, 'HIST', 9, lambda _: '0.5', late),
            'drawdown above one': edit(lines, 'HIST', 7, lambda _: '1.5', late),
            'impossible endpoint': edit(lines, 'ROW', 5, lambda x: str(int(x) + 1), late),
            'impossible clock': edit(lines, 'ROW', 2, lambda x: x.replace('T14', 'T15'), late),
            'impossible day': edit(lines, 'ROW', 1, lambda _: '2024-02-01', late),
            'negative equity': edit(lines, 'ROW', 9, lambda _: '-1', late),
            'equity beyond its type': edit(lines, 'ROW', 9, lambda _: str(10**37), late),
            'too many replicates': edit(lines, 'DIST', 2, lambda _: '9999', late),
            'counts that do not add up': edit(lines, 'FREQ', 3, lambda x: str(int(x) + 1), late),
            'stale without a release': edit(lines, 'ROW', 13, lambda _: '9', late)}
        genuine = edit(lines, 'ROW', 9, lambda x: str(int(x) + 1))
        for name, bad in corruptions.items():
            with self.subTest(name):
                self.rejected(bad)
        for name in ('nonfinite', 'impossible endpoint', 'missing end', 'counts that do not add up'):
            with self.subTest('beside a genuine discrepancy: ' + name):
                bad = corruptions[name]
                at = next(n for n, (a, b) in enumerate(zip(lines, genuine)) if a != b)
                self.rejected(bad[:at] + [genuine[at]] + bad[at + 1:])

    def test_process_failures_and_short_campaigns(self):
        for status in (1, 2, 139):
            with self.subTest(status):
                self.rejected(self.lines, status)
        self.rejected(self.lines, total=100)


class Identity(unittest.TestCase):
    def run_identity(self, text):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'out'
            path.write_text(text)
            run = subprocess.run([sys.executable, '-B', HERE / 'minute_statistics_identity.py', path],
                                 capture_output=True, text=True, timeout=60)
        return run.returncode, run.stdout, run.stderr

    def test_golden_matches(self):
        identity_clean(*self.run_identity(GOLDEN))

    def test_one_changed_digest_is_named(self):
        lines = GOLDEN.split('\n')
        fields = lines[3].split(' ')
        fields[4] = 'c' * 64
        result = self.run_identity('\n'.join([*lines[:3], ' '.join(fields), *lines[4:]]))
        identity_detection(*result, lambda name: name == 'case-a3 source')
        for wrong in (lambda name: name == 'case-a source', lambda name: False):
            with self.assertRaises(NotDetected):
                identity_detection(*result, wrong)

    def test_malformed_records_are_not_detections(self):
        for text in ('', GOLDEN[:-1], GOLDEN + 'x\n', GOLDEN.replace('case-b', 'case-x'),
                     GOLDEN.replace(' undefined', '', 1), GOLDEN.replace('sampling ok', 'sampling OK')):
            result = self.run_identity(text)
            self.assertEqual(result[0], identity.MALFORMED_STATUS)
            with self.assertRaises(NotDetected):
                identity_detection(*result, lambda name: True)


class Assertion(unittest.TestCase):
    def test_only_the_exact_report_counts(self):
        reason = (ASSERTION, 'session equity a')
        good = f'\nraised {ASSERTION} : session equity a\n'
        assertion(1, good, reason)
        for code, text in ((0, good), (-11, good), (2, good), ('timeout', good), (1, ''), (1, good + 'Traceback\n'),
                           (1, good.replace('equity a', 'equity a1')),
                           (1, good.replace(ASSERTION, 'STORAGE_ERROR'))):
            with self.subTest(code=code, text=text), self.assertRaises(NotDetected):
                assertion(code, text, reason)


if __name__ == '__main__':
    unittest.main()
