# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the VALIDATION-012 mutation detection classifier.

Run: python3 -B validation/tests/test_minute_continuous_sensitivity_detection.py
"""
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_sensitivity_detection import (  # noqa: E402
    NotDetected, assertion, oracle_clean, oracle_detection)


def result(campaign='v1', executions=1574, mismatches=0, first=None, exact=124670):
    record = {'campaign': campaign, 'executions': executions, 'exact': exact, 'ratios': 3148,
              'invalid': 39, 'selection': 38, 'experiments': 623, 'mismatches': mismatches, 'first': first}
    return 'ORACLE-RESULT ' + json.dumps(record) + '\n'


DIFF = {'case': 1, 'field': 84, 'kind': 'exact', 'expected': 9343795537, 'observed': 9343795538}


class Classifier(unittest.TestCase):
    def test_perfect_output_is_not_detection(self):
        # Contains the key 'exact' (the old substring test) but every value matches.
        stdout = result()
        self.assertIn('exact', stdout)
        with self.assertRaisesRegex(NotDetected, 'all values match'):
            oracle_detection(0, stdout)
        with self.assertRaisesRegex(NotDetected, 'all values match'):
            oracle_detection(1, stdout)
        self.assertEqual(len(oracle_clean(0, stdout)), 1)

    def test_insufficient_coverage_is_not_detection(self):
        with self.assertRaisesRegex(NotDetected, 'insufficient executions: 680'):
            oracle_detection(1, result(executions=680, mismatches=18, first=DIFF))
        with self.assertRaises(NotDetected):
            oracle_clean(0, result(executions=680))

    def test_actual_discrepancy_is_detection(self):
        text = oracle_detection(1, result(mismatches=40, first=DIFF))
        self.assertIn('first case 1 field 84 expected 9343795537 observed 9343795538', text)

    def test_non_value_discrepancies_are_not_detection(self):
        for first in ({**DIFF, 'kind': 'shape', 'field': None}, {**DIFF, 'kind': 'ratio'},
                      {**DIFF, 'kind': 'format', 'observed': 'x'}, {**DIFF, 'observed': DIFF['expected']},
                      {**DIFF, 'case': None}):
            with self.assertRaises(NotDetected, msg=first):
                oracle_detection(1, result(mismatches=1, first=first))

    def test_malformed_or_missing_output_is_not_detection(self):
        for stdout in ('', 'Traceback (most recent call last):\n', 'ORACLE-RESULT {not json\n',
                       result(campaign='v2', mismatches=3, first=DIFF)):
            with self.assertRaises(NotDetected, msg=stdout):
                oracle_detection(1, stdout)

    def test_clean_exit_with_mismatches_is_rejected(self):
        with self.assertRaisesRegex(NotDetected, 'exited cleanly'):
            oracle_detection(0, result(mismatches=1, first=DIFF))

    def test_assertions_require_the_named_reason(self):
        self.assertEqual(assertion(1, 'raised ADA.ASSERTIONS.ASSERTION_ERROR : expensive fixed\n', 'expensive fixed'),
                         'expensive fixed')
        self.assertEqual(assertion(1, 'raised X : case c scenario 1\n', 'case c scenario'), 'case c scenario 1')
        for code, stderr in ((0, ''), (1, ''), (-9, 'Killed'), (1, 'raised X : expensive slippage\n'),
                             (1, 'raised X : other expensive fixed\n'), (1, 'gprbuild: *** compilation phase failed')):
            with self.assertRaises(NotDetected, msg=stderr):
                assertion(code, stderr, 'expensive fixed')


if __name__ == '__main__':
    unittest.main()
