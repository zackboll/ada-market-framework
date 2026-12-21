# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the VALIDATION-013 oracle, identity and classifier.

The end-to-end controls run the real oracle as a subprocess against a
stand-in program that prints the oracle's own prediction (rendered as the
Ada program prints it), a fault model of it, or a corruption of it. No Ada
build is needed. The oracle must certify only complete, valid, matching
evidence; the classifier must never count invalid evidence as detection.

Run: python3 -B validation/tests/test_minute_continuous_benchmarks_detection.py
"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
import minute_continuous_benchmarks_oracle as oracle  # noqa: E402
from minute_continuous_benchmarks_detection import (  # noqa: E402
    NotDetected, identity_clean, identity_detection, oracle_clean, oracle_detection)

ORACLE = HERE / 'minute_continuous_benchmarks_oracle.py'
IDENTITY = HERE / 'minute_continuous_benchmarks_identity.py'
GOLDEN = (HERE / 'minute_continuous_benchmarks_golden.txt').read_text()
CASES = oracle.campaign(oracle.FULL_CASES)


def render(values):
    """One record as the Ada program prints it (ratios in exponent form)."""
    return ' '.join(f'{v:.17E}' if isinstance(v, float) else str(v) for v in values)


def predicted():
    return [render(oracle.predict(case)) for case in CASES]


def run_oracle(lines, status=0, total=oracle.FULL_CASES):
    """Run the real oracle against a stand-in binary printing LINES."""
    with tempfile.TemporaryDirectory() as directory:
        data = Path(directory) / 'out.txt'
        data.write_text(''.join(line + '\n' for line in lines))
        stub = Path(directory) / 'stub'
        stub.write_text(f'#!/bin/sh\ncat > /dev/null\ncat {data}\nexit {status}\n')
        os.chmod(stub, 0o755)
        run = subprocess.run([sys.executable, '-B', ORACLE, stub, str(total)], capture_output=True, text=True,
                             timeout=600)
    return run.returncode, run.stdout


def first_ok():
    return next(i for i, case in enumerate(CASES) if not isinstance(oracle.predict(case)[0], str))


def bump_equity(line):
    """Add one tick to the active final equity, the field after the fold winners."""
    fields = line.split()
    k = 1 + int(fields[0])
    fields[k] = str(int(fields[k]) + 1)
    return ' '.join(fields)


class EndToEnd(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lines = predicted()

    def test_clean(self):
        records = oracle_clean(*run_oracle(self.lines))
        self.assertGreaterEqual(records[0]['executions'], oracle.MINIMUM_EXECUTIONS)

    def test_value_change_is_exact_discrepancy(self):
        lines = list(self.lines)
        i = first_ok()
        lines[i] = bump_equity(lines[i])
        self.assertIn('expected', oracle_detection(*run_oracle(lines)))
        with self.assertRaises(NotDetected):
            oracle_clean(*run_oracle(lines))

    def test_invalid_evidence_never_detects(self):
        i = first_ok()

        def changed(lines, value):
            return lines[:i] + [value] + lines[i + 1:]
        corruptions = {
            'truncated': lambda ls: changed(ls, ' '.join(ls[i].split()[:-2])),
            'surplus field': lambda ls: changed(ls, ls[i] + ' 7'),
            'missing line': lambda ls: ls[:-1],
            'surplus line': lambda ls: ls + ['clock'],
            'malformed': lambda ls: changed(ls, ' '.join(['x' if k == 3 else f for k, f in enumerate(ls[i].split())])),
            'nonfinite': lambda ls: changed(ls, ' '.join('NaN' if 'E' in f else f for f in ls[i].split())),
            'empty': lambda ls: [],
        }
        for name, corrupt in corruptions.items():
            with self.subTest(name):
                lines = corrupt(list(self.lines))
                # A genuine difference elsewhere must not rescue invalid evidence.
                if len(lines) > i + 3 and name != 'empty':
                    j = next(k for k in range(i + 1, len(lines)) if not isinstance(oracle.predict(CASES[k])[0], str))
                    lines[j] = bump_equity(lines[j])
                code, stdout = run_oracle(lines)
                self.assertEqual(code, oracle.INVALID_STATUS, name)
                with self.assertRaises(NotDetected):
                    oracle_detection(code, stdout)

    def test_process_failures_never_detect(self):
        for status in (1, 2, 139):
            with self.subTest(status):
                code, stdout = run_oracle(self.lines, status)
                self.assertEqual(code, oracle.INVALID_STATUS)
                with self.assertRaises(NotDetected):
                    oracle_detection(code, stdout)

    def test_insufficient_executions(self):
        code, stdout = run_oracle(self.lines[:200], total=200)
        self.assertEqual(code, oracle.INVALID_STATUS)
        with self.assertRaises(NotDetected):
            oracle_clean(code, stdout)

    def test_outcome_mismatch_is_not_exact(self):
        lines = list(self.lines)
        i = next(k for k, case in enumerate(CASES) if oracle.predict(case) == ['clock'])
        lines[i] = 'selection'
        code, stdout = run_oracle(lines)
        self.assertEqual(code, oracle.MISMATCH_STATUS)
        with self.assertRaises(NotDetected):
            oracle_detection(code, stdout)

    def test_fault_model_detected(self):
        """A passive valuation off by one tick is an exact discrepancy."""
        saved = oracle.Passive.release

        def leaky(book, seq, prices):
            saved(book, seq, prices)
            if seq > 0:
                book.rows[-1] = (book.rows[-1][0] + 1, *book.rows[-1][1:])
        oracle.Passive.release = leaky
        try:
            lines = predicted()
        finally:
            oracle.Passive.release = saved
        self.assertIn('expected', oracle_detection(*run_oracle(lines)))


class Identity(unittest.TestCase):
    def run_identity(self, text):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'out.txt'
            path.write_text(text)
            run = subprocess.run([sys.executable, '-B', IDENTITY, path], capture_output=True, text=True, timeout=60)
        return run.returncode, run.stdout, run.stderr

    def test_clean(self):
        identity_clean(*self.run_identity(GOLDEN))

    def test_comparison_disagreement(self):
        head = GOLDEN.splitlines()[0].split()
        changed = GOLDEN.replace(head[3], 'f' * 64, 1)
        self.assertIn('comparison', identity_detection(*self.run_identity(changed), ['comparison']))
        with self.assertRaises(NotDetected):
            identity_detection(*self.run_identity(changed), ['schedule'])

    def test_malformed_never_detects(self):
        for text in ('', GOLDEN.replace('identity-fold 2', 'identity-fold 3'),
                     GOLDEN.replace('identity-head', 'identity-head extra'),
                     GOLDEN + GOLDEN.splitlines()[2] + '\n'):
            with self.subTest(text[:20]):
                with self.assertRaises(NotDetected):
                    identity_detection(*self.run_identity(text), ['comparison'])


if __name__ == '__main__':
    unittest.main()
