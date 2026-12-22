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
    ASSERTION, EXECUTION, NotDetected, assertion, identity_clean, identity_detection, oracle_clean, oracle_detection)

ORACLE = HERE / 'minute_continuous_benchmarks_oracle.py'
IDENTITY = HERE / 'minute_continuous_benchmarks_identity.py'
GOLDEN = (HERE / 'minute_continuous_benchmarks_golden.txt').read_text()
CASES = oracle.campaign(oracle.FULL_CASES)
CASES_V2 = oracle.campaign_v2(oracle.FULL_V2)


def render(values):
    """One record as the Ada program prints it (ratios in exponent form)."""
    return ' '.join(f'{v:.17E}' if isinstance(v, float) else str(v) for v in values)


def predicted(cases=CASES):
    return [render(oracle.predict(case)) for case in cases]


CLEAN_V2 = predicted(CASES_V2)


def run_oracle(lines, status=0, total=oracle.FULL_CASES, v2=None):
    """Run the real oracle against a stand-in binary printing LINES, and V2 for the second campaign."""
    with tempfile.TemporaryDirectory() as directory:
        data = Path(directory) / 'out.txt'
        data.write_text(''.join(line + '\n' for line in lines))
        (Path(directory) / 'v2.txt').write_text(''.join(line + '\n' for line in (CLEAN_V2 if v2 is None else v2)))
        stub = Path(directory) / 'stub'
        stub.write_text(f'#!/bin/sh\ncat > /dev/null\nif [ "$1" = generated-v2 ]; then\n'
                        f'  cat {directory}/v2.txt\nelse\n  cat {data}\nfi\nexit {status}\n')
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
        code, stdout = run_oracle(self.lines[:200], total=200, v2=CLEAN_V2[:200] + CLEAN_V2[-18:])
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


    def reject(self, lines, v2=None):
        """Invalid evidence exits 4 and never detects, alone or beside a genuine discrepancy."""
        j = next(k for k in reversed(range(len(CASES))) if 'E' in lines[k])
        for genuine in (False, True):
            changed = list(lines)
            if genuine:
                changed[j] = bump_equity(changed[j])
            code, stdout = run_oracle(changed, v2=v2)
            self.assertEqual(code, oracle.INVALID_STATUS)
            for campaign in ('v1', 'v2'):
                with self.assertRaisesRegex(NotDetected, 'invalid evidence'):
                    oracle_detection(code, stdout, campaign)

    def test_impossible_count_reproducer(self):
        """The reviewed reproducer: 10**25 undefined releases in case 1."""
        i = first_ok()
        fields = self.lines[i].split()
        self.assertEqual((i, fields[13]), (1, '0'))
        fields[13] = str(10**25)
        self.reject(self.lines[:i] + [' '.join(fields)] + self.lines[i + 1:])

    def test_v2_invalid_or_missing_never_detects(self):
        fields = CLEAN_V2[0].split()
        fields[13] = str(10**25)
        self.reject(self.lines, [' '.join(fields), *CLEAN_V2[1:]])
        self.reject(self.lines, CLEAN_V2[:-1])
        self.reject(self.lines, [])

    def test_v2_discrepancy_is_detected_in_its_campaign(self):
        code, stdout = run_oracle(self.lines, v2=[bump_equity(CLEAN_V2[0]), *CLEAN_V2[1:]])
        self.assertEqual(code, oracle.MISMATCH_STATUS)
        self.assertIn('expected', oracle_detection(code, stdout, 'v2'))
        with self.assertRaises(NotDetected):
            oracle_detection(code, stdout, 'v1')


class Domains(unittest.TestCase):
    """Each structural rule alone, on one real record; possible wrong values stay discrepancies."""

    def setUp(self):
        # Two folds, a fill, a drawdown and separated wins, found by content.
        for self.case in CASES_V2:
            values = oracle.predict(self.case)
            f = values[0]
            if f == 2 and values[f + 33] == 1 and values[f + 36] == 1 and values[f + 19] and \
                    values[f + 11] > values[f + 14] > 0:
                break
        else:
            self.fail('no suitable record')
        self.values, self.folds = values, f
        simulated = oracle.simulate(self.case)
        self.rows, self.sessions = len(simulated[2].rows), len(simulated[5])
        # Offsets after the optional decision (2) and fill (7) payloads.
        self.body = f + 44
        self.pairs = self.body + 10
        self.fold = self.pairs + 4 * self.rows + self.sessions

    def outcome(self, *changes):
        values = list(self.values)
        for at, value in changes:
            values[at] = value
        counts, mismatches, errors, _ = oracle.compare([render(values)], [self.case])
        self.assertEqual(counts['executions'], 0 if errors else 1)
        self.assertFalse(errors and mismatches)
        return 'invalid' if errors else 'mismatch' if mismatches else 'clean'

    def test_offsets(self):
        self.assertEqual(self.outcome(), 'clean')
        self.assertEqual(self.values[self.folds + 9], self.rows)
        self.assertEqual(self.values[self.folds + 21], self.sessions)
        self.assertEqual(self.values[self.body + 9], 1)
        self.assertEqual(self.values[self.pairs + 4 * self.rows + self.sessions - 1], self.rows)
        self.assertEqual(self.values[self.fold], 1)

    def test_impossible(self):
        f, v, rows = self.folds, self.values, self.rows
        view, end = f + 9, len(v)
        width = self.case[7]
        notes = end - width - 4
        impossible = {
            'undefined above count': [(view + 1, rows + 1)], 'negative wins': [(view + 2, -1)],
            'wins, losses and ties above defined': [(view + 4, v[view + 4] + 1)],
            'winning streak above wins': [(view + 5, v[view + 2] + 1)],
            'losing streak above losses': [(view + 6, v[view + 3] + 1)],
            'availability flag': [(view + 7, 2)], 'drawdown above one': [(view + 8, 1.5)],
            'trough beyond evaluations': [(view + 10, rows + 1)], 'peak after trough': [(view + 9, v[view + 10])],
            'recovery before trough': [(view + 11, v[view + 10])],
            'negative equity': [(f + 1, -1)], 'equity above Amount': [(f + 1, 10**37)],
            'excess above Exact_Change': [(f + 3, 10**38)],
            'decision flag': [(f + 33, 2)], 'decision before evaluation': [(f + 34, 0)],
            'fill beyond evaluations': [(f + 37, 10**6)], 'origin not before fill': [(f + 38, v[f + 37])],
            'zero fill quantity': [(f + 39, 0)], 'quantity above ceiling': [(f + 39, 10**12)],
            'price above Price': [(f + 40, 10**18)], 'passive sale': [(self.body + 6, 1)],
            'two passive buys': [(self.body + 5, 2)], 'fill without a buy': [(self.body + 5, 0)],
            'no passive run': [(self.body + 9, 0)], 'two passive runs': [(self.body + 9, 2)],
            'missing above slots': [(self.body + 8, 10**6)],
            'stale held above one': [(self.pairs + 2, 2)], 'stale above width': [(self.pairs + 3, 3)],
            'session end beyond evaluations': [(self.pairs + 4 * rows, rows + 1)],
            'fold gap': [(self.fold, 2)], 'fold range reversed': [(self.fold + 1, 0)],
            'fold sessions': [(self.fold + 2, self.sessions + 1)], 'fold cancellations': [(notes - 5, width + 1)],
            'pending flag': [(notes - 1, 2)], 'warm-up releases': [(notes, 10**6)],
            'decision fold beyond folds': [(notes + 2, f + 1)], 'decision without a fold': [(notes + 2, 0)],
            'acquisition without a fold': [(notes + 3, 0)], 'active fills above openings': [(end - 1, rows + 1)],
        }
        for name, changes in impossible.items():
            with self.subTest(name):
                self.assertEqual(self.outcome(*changes), 'invalid')

    def test_possible_wrong_values_stay_discrepancies(self):
        f, v = self.folds, self.values
        view = f + 9
        for name, changes in {
                'equity': [(f + 1, v[f + 1] + 1)], 'excess': [(f + 3, v[f + 3] - 1)],
                'cash': [(self.body + 2, v[self.body + 2] + 1)],
                'commission': [(f + 42, v[f + 42] + 1)], 'quantity': [(f + 39, v[f + 39] - 1)],
                'winner': [(1, 3 - v[1])], 'win counted as a tie': [(view + 2, v[view + 2] - 1),
                                                                  (view + 4, v[view + 4] + 1)],
                'pending flag': [(len(v) - self.case[7] - 5, 1 - v[len(v) - self.case[7] - 5])]}.items():
            with self.subTest(name):
                self.assertEqual(self.outcome(*changes), 'mismatch')


class ZeroPassive(unittest.TestCase):
    """The reviewed cases against literal values derived by hand, not by the model.

    100 ticks buy ten share quanta at $10. At $0.000001 they are worth
    100 * 10 / 10**8 ticks, which rounds to zero; at $10 they are worth 100.
    """

    HIGH, LOW = (-1, 1000, 0, 10_000_000), (-1, 1000, 0, 1)

    def check(self, second, third, path, undefined, terminal, folds):
        case = (1, 1, 1, 0, 0, 0, 0, 1, 0, 0, (0, 0, 0), (2, 10000), 0, 0, [[self.HIGH] * 5, second, third], 1)
        simulated = oracle.simulate(case)
        self.assertEqual([row[0] for row in simulated[4].rows], path)
        # Sequence, origin, quantity, price, notional, commission, slippage.
        self.assertEqual(simulated[4].fill, (3, 1, 10, 10**9, 100, 0, 0))
        self.assertEqual((simulated[4].cash, simulated[4].buys), (0, 1))
        values = oracle.predict(case)
        self.assertEqual(values[:4], [2, 1, 1, 100])
        self.assertEqual(values[4:11], terminal)
        self.assertEqual((values[12], values[24]), undefined)      # release, session
        self.assertEqual(values[18], 0)                             # release drawdown unavailable
        self.assertEqual(values[30], int(undefined[1] == 0))        # session drawdown
        # Per fold: passive entry, exit, profit, return flag; excess profit, excess return flag.
        for at, wanted in zip((-78, -41), folds):     # 37 fields each, then 4 diagnostics
            fold = values[at:][:37]
            self.assertEqual((fold[3], fold[4], fold[14]), (100, 100, 1))
            self.assertEqual((*fold[16:19], fold[27], fold[29], fold[30]), wanted)

    def test_recovers(self):
        self.check([self.HIGH] * 3 + [self.LOW] * 2, [self.HIGH] * 5, [100, 100, 100, 0, 0, 100, 100, 100, 100, 100],
                   (2, 1), [100, 0, 0.0, 1, 1.0, 1, 0.0], [(100, 0, -100, 1, 100, 1), (0, 100, 100, 0, -100, 0)])

    def test_terminal(self):
        self.check([self.HIGH] * 3 + [self.LOW] * 2, [self.LOW] * 5, [100, 100, 100, 0, 0, 0, 0, 0, 0, 0],
                   (6, 1), [0, 100, 1.0, 0, 0.0, 0, 0.0], [(100, 0, -100, 1, 100, 1), (0, 0, 0, 0, 0, 0)])

    def test_interior(self):
        self.check([self.HIGH] * 3 + [self.LOW, self.HIGH], [self.HIGH] * 5,
                   [100, 100, 100, 0, 100, 100, 100, 100, 100, 100],
                   (1, 0), [100, 0, 0.0, 1, 1.0, 1, 0.0], [(100, 100, 0, 1, 0, 1), (100, 100, 0, 1, 0, 1)])


class Assertions(unittest.TestCase):
    REPORT = f'\nraised {ASSERTION} : a1 folds\n'

    def test_exact_failure(self):
        self.assertIn('a1 folds', assertion(1, self.REPORT, (ASSERTION, 'a1 folds')))
        name = f'raised {EXECUTION} : minute_benchmark_event_order\n'
        assertion(1, name, (EXECUTION, 'minute_benchmark_event_order'))

    def test_reviewed_reproducers(self):
        for code, stderr in ((-9, 'raised PROGRAM_ERROR : training fold 1'),
                             (1, 'raised STORAGE_ERROR : training fold 1: unrelated allocation failure')):
            for name in ('PROGRAM_ERROR', 'STORAGE_ERROR'):
                with self.assertRaises(NotDetected):
                    assertion(code, stderr, (name, 'training fold 1'))

    def test_rejections(self):
        report, wanted = self.REPORT, (ASSERTION, 'a1 folds')
        for code in (0, 2, 3, 4, -6, -9, -11, 137, 139, 'timeout', None, True):
            with self.subTest(code), self.assertRaises(NotDetected):
                assertion(code, report, wanted)
        for stderr in ('', 'a1 folds', report.replace('a1 folds', 'a1 folds 2'), report.replace('a1 folds', 'a1 folds:'),
                       report.replace('a1 folds', 'the a1 folds'), report.replace(ASSERTION, 'PROGRAM_ERROR'),
                       report.replace(ASSERTION, 'OTHER.' + ASSERTION), report + 'Killed\n', 'warning\n' + report,
                       report + report):
            with self.subTest(stderr), self.assertRaises(NotDetected):
                assertion(1, stderr, wanted)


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

    def test_records_are_exact(self):
        """Any malformed record exits 4, alone or beside a genuinely changed comparison digest."""
        lines = GOLDEN.splitlines()
        digest = lines[0].split()[3]
        corrupt = {
            'reviewed head tag': GOLDEN.replace('identity-head', 'identity-head-INVALID'),
            'case tag': GOLDEN.replace('case-a ', 'case-a-INVALID '),
            'fold tag': GOLDEN.replace('identity-fold 1', 'identity-fold-INVALID 1'),
            'fold ordinal': GOLDEN.replace('identity-fold 1', 'identity-fold 01'),
            'scenario ordinal': GOLDEN.replace('case-d 4', 'case-d 5'),
            'missing field': GOLDEN.replace(lines[2], lines[2].rsplit(' ', 1)[0]),
            'extra field': GOLDEN.replace(lines[2], lines[2] + ' ' + digest),
            'uppercase digest': GOLDEN.replace(lines[7], lines[7][:7] + lines[7][7:].upper()),
            'short digest': GOLDEN.replace(lines[7], lines[7][:-1]),
            'missing record': GOLDEN.replace(lines[7] + '\n', ''),
            'repeated record': GOLDEN.replace(lines[1] + '\n', (lines[1] + '\n') * 2),
            'reordered records': '\n'.join([lines[1], lines[0], *lines[2:]]) + '\n',
            'unknown record': GOLDEN + 'identity-tail\n',
            'unfinished line': GOLDEN[:-1],
            'truncated run': '\n'.join(lines[:4]) + '\n',
        }
        for name, text in corrupt.items():
            self.assertNotEqual(text, GOLDEN, name)
            for changed in (text, text.replace(digest, 'f' * 64, 1)):
                with self.subTest(name):
                    code, stdout, stderr = self.run_identity(changed)
                    self.assertEqual(code, 4)
                    with self.assertRaisesRegex(NotDetected, 'malformed identity records'):
                        identity_detection(code, stdout, stderr, ['comparison'])
                    with self.assertRaises(NotDetected):
                        identity_clean(code, stdout, stderr)


if __name__ == '__main__':
    unittest.main()
