# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the VALIDATION-013 oracle, identity and classifier.

The end-to-end controls run the real oracle as a subprocess against a
stand-in program that prints the oracle's own prediction (rendered as the
Ada program prints it), a fault model of it, or a corruption of it. No Ada
build is needed. The oracle must certify only complete, valid, matching
evidence; the classifier must never count invalid evidence as detection.

Run: python3 -B validation/tests/test_minute_continuous_benchmarks_detection.py
"""
from fractions import Fraction
import json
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

    def reject_field(self, campaign, case, field, old, new):
        """One impossible field: exit 4, no credit for its record and no use of the campaign.

        Repeated beside a genuine discrepancy in another record of the same campaign.
        """
        clean = {'v1': self.lines, 'v2': CLEAN_V2}[campaign]
        for genuine in (False, True):
            with self.subTest(campaign=campaign, case=case, field=field, new=new, genuine=genuine):
                lines = list(clean)
                fields = lines[case].split()
                self.assertEqual(fields[field], str(old))
                fields[field] = str(new)
                lines[case] = ' '.join(fields)
                if genuine:
                    other = next(k for k in range(case - 1, -1, -1) if 'E' in lines[k]) if campaign == 'v2' else \
                        next(k for k in range(case + 1, len(lines)) if 'E' in lines[k])
                    lines[other] = bump_equity(lines[other])
                code, stdout = run_oracle(lines if campaign == 'v1' else self.lines,
                                          v2=lines if campaign == 'v2' else None)
                self.assertEqual(code, oracle.INVALID_STATUS)
                record = next(r for r in map(json.loads, (line.split(' ', 1)[1] for line in stdout.splitlines()
                                                          if line.startswith('ORACLE-RESULT')))
                              if r['campaign'] == campaign)
                self.assertEqual(record['executions'], record['expected_executions'] - 1)
                self.assertEqual((record['invalid_cases'], record['mismatches']), (1, int(genuine)))
                self.assertEqual((record['first_error']['case'], record['first_error']['field']), (case, field))
                for name in ('v1', 'v2'):
                    with self.assertRaisesRegex(NotDetected, 'invalid evidence'):
                        oracle_detection(code, stdout, name)
                with self.assertRaisesRegex(NotDetected, 'invalid evidence'):
                    oracle_clean(code, stdout)

    def test_monetary_reproducers(self):
        """Whole-run excess is a Money.Amount; a fold excess is printed as a Long_Long_Integer."""
        for value in (10**37, -10**37):
            self.reject_field('v1', 1, 6, 3764432500, value)
        for value in (2**63, -2**63 - 1):
            self.reject_field('v2', 1302, 127, 100, value)

    def test_geometry_reproducers(self):
        """Case 1302 has sessions ending at 5 and 10, one in each fold."""
        self.assertEqual(oracle.geometry(CASES_V2[1302]), ([5, 10], [(1, 5, 1), (6, 10, 1)]))
        self.reject_field('v2', 1302, 100, 1, 2)
        self.reject_field('v2', 1302, 96, 5, 6)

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
            'excess within Exact_Change but above Amount': [(f + 3, 10**38 - 1)],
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

    def test_printed_type_boundaries(self):
        """The last value of each printed type is a possible wrong value; the next one is not."""
        f, body, amount, int64 = self.folds, self.body, 10**37 - 1, 2**63 - 1
        side, ceiling = self.fold + 3, 1000 * 10**8
        limits = {
            'active final equity': (f + 1, 0, amount), 'passive final equity': (f + 2, 0, amount),
            'whole-run excess': (f + 3, -amount, amount),
            'target quantity': (f + 35, 0, ceiling), 'fill quantity': (f + 39, 1, ceiling),
            'execution price': (f + 40, 1, 10**18 - 1), 'fill notional': (f + 41, 0, amount),
            'fill commission': (f + 42, 0, amount), 'fill slippage': (f + 43, 0, amount),
            'cash': (body + 2, 0, amount), 'commissions': (body + 3, 0, amount), 'slippage': (body + 4, 0, amount),
            'release equity': (self.pairs, 0, amount), 'active entry equity': (side, 0, amount),
            'active profit': (side + 2, -amount, amount), 'active commissions': (side + 3, 0, amount),
            'passive profit': (side + 15, -amount, amount), 'passive slippage': (side + 17, 0, amount),
            'fold excess': (side + 26, -int64 - 1, int64),
            'deferrals': (body + 7, 0, self.rows), 'cancellations': (side + 29, 0, self.case[7]),
        }
        for name, (at, low, high) in limits.items():
            for value, wanted in ((low - 1, 'invalid'), (low, 'possible'), (high, 'possible'), (high + 1, 'invalid')):
                with self.subTest(name, value=value):
                    if wanted == 'possible':
                        wanted = 'clean' if self.values[at] == value else 'mismatch'
                    self.assertEqual(self.outcome((at, value)), wanted)


class Geometry(unittest.TestCase):
    """Session endpoints and folds must be the admitted partition, even when they agree with each other."""

    outcome = Domains.outcome

    def setUp(self):
        # Two folds of two sessions, so sessions can move, merge or split inside and across folds.
        for self.case in CASES_V2:
            self.ends, self.folds = oracle.geometry(self.case)
            if [fold[2] for fold in self.folds] == [2, 2]:
                break
        else:
            self.fail('no suitable record')
        self.values = oracle.predict(self.case)
        simulated = oracle.simulate(self.case)
        tail = 4 + self.case[7]
        self.first, self.second = len(self.values) - tail - 74, len(self.values) - tail - 37
        self.at = self.first - 4
        self.assertEqual(self.values[self.at:self.first], self.ends)
        self.assertEqual([tuple(self.values[k:k + 3]) for k in (self.first, self.second)], self.folds)
        self.assertEqual((simulated[5], [part[:3] for part in simulated[3]]), (self.ends, self.folds))

    def test_partition(self):
        a, b, c, d = self.ends
        at, first, second = self.at, self.first, self.second
        self.assertEqual(self.outcome(), 'clean')
        moved = {
            'endpoint moved within its fold': [(at, a + 1)],
            'endpoint moved into the next fold': [(at + 1, b + 1)],
            'endpoints equal': [(at + 1, a)], 'endpoints reversed': [(at, b), (at + 1, a)],
            'final endpoint short': [(at + 3, d - 1)], 'final endpoint beyond': [(at + 3, d + 1)],
            'fold session omitted': [(first + 2, 1)], 'fold session added': [(second + 2, 3)],
            'sessions exchanged, sum kept': [(first + 2, 1), (second + 2, 3)],
            'fold end short': [(first + 1, b - 1)], 'final fold end short': [(second + 1, d - 1)],
            'fold boundary inside a session': [(first + 1, b - 1), (second, b)],
            'fold gap': [(second, b + 2)], 'fold overlap': [(second, b)],
            # Consistent with its own endpoints, but not the admitted plan.
            'session moved to the other fold': [(first + 1, c), (first + 2, 3), (second, c + 1), (second + 2, 1)],
            'boundary moved with its endpoint': [(at + 1, b + 1), (first + 1, b + 1), (second, b + 2)],
        }
        for name, changes in moved.items():
            with self.subTest(name):
                self.assertEqual(self.outcome(*changes), 'invalid')
        # A genuine wrong value in the same record counts only while the partition is intact.
        equity = (3, self.values[3] + 1)
        self.assertEqual(self.outcome(equity), 'mismatch')
        self.assertEqual(self.outcome(equity, (first + 2, 1)), 'invalid')

    def test_drawdown_location_is_a_session_endpoint(self):
        """The session clock can place a trough only at a session's last evaluation."""
        trough = self.values[0] + 31
        inside = next(k for k in range(1, self.ends[-1]) if k not in self.ends)
        located = [(trough - 2, 0.5), (trough - 3, 1), (trough - 1, 0), (trough + 1, 0)]
        self.assertEqual(self.outcome(*located, (trough, self.ends[0])), 'mismatch')
        self.assertEqual(self.outcome(*located, (trough, inside)), 'invalid')


class ZeroPassive(unittest.TestCase):
    """The reviewed cases against literal values derived by hand, not by the model.

    100 ticks buy ten share quanta at $10. At $0.000001 they are worth
    100 * 10 / 10**8 ticks, which rounds to zero; at $10 they are worth 100.
    """

    HIGH, LOW = (-1, 1000, 0, 10_000_000), (-1, 1000, 0, 1)

    def check(self, second, third, path, undefined, terminal, folds, session_drawdown):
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
        self.assertEqual(values[30], session_drawdown)              # its availability
        # Per fold: passive entry, exit, profit, return flag; excess profit, excess return flag.
        for at, wanted in zip((-78, -41), folds):     # 37 fields each, then 4 diagnostics
            fold = values[at:][:37]
            self.assertEqual((fold[3], fold[4], fold[14]), (100, 100, 1))
            self.assertEqual((*fold[16:19], fold[27], fold[29], fold[30]), wanted)
        return values

    def test_recovers(self):
        self.check([self.HIGH] * 3 + [self.LOW] * 2, [self.HIGH] * 5, [100, 100, 100, 0, 0, 100, 100, 100, 100, 100],
                   (2, 1), [100, 0, 0.0, 1, 1.0, 1, 0.0], [(100, 0, -100, 1, 100, 1), (0, 100, 100, 0, -100, 0)], 0)

    def test_terminal(self):
        self.check([self.HIGH] * 3 + [self.LOW] * 2, [self.LOW] * 5, [100, 100, 100, 0, 0, 0, 0, 0, 0, 0],
                   (6, 1), [0, 100, 1.0, 0, 0.0, 0, 0.0], [(100, 0, -100, 1, 100, 1), (0, 0, 0, 0, 0, 0)], 0)

    def test_interior(self):
        self.check([self.HIGH] * 3 + [self.LOW, self.HIGH], [self.HIGH] * 5,
                   [100, 100, 100, 0, 100, 100, 100, 100, 100, 100],
                   (1, 0), [100, 0, 0.0, 1, 1.0, 1, 0.0], [(100, 100, 0, 1, 0, 1), (100, 100, 0, 1, 0, 1)], 1)

    def test_final_observation(self):
        """Zero first reached at evaluation 10: no return has a zero denominator, but the wealth curve ends open."""
        path = [100] * 9 + [0]
        values = self.check([self.HIGH] * 5, [self.HIGH] * 4 + [self.LOW], path, (0, 0),
                            [0, 100, 1.0, 0, 0.0, 0, 0.0], [(100, 100, 0, 1, 0, 1), (100, 0, -100, 1, 100, 1)], 0)
        # Count, undefined, wins, losses, ties, streaks, drawdown flag and value, locations.
        self.assertEqual(values[11:23], [10, 0, 1, 0, 9, 1, 0, 0, 0.0, 0, 0, 0])
        self.assertEqual(values[23:35], [2, 0, 1, 0, 1, 1, 0, 0, 0.0, 0, 0, 0])
        # Moments, which the record does not carry, in exact fractions; the Ada
        # driver asserts these literals on the real execution. The active path is flat.
        for points, moment in ((range(1, 11), Fraction(1, 10)), ((5, 10), Fraction(1, 2))):
            prior, returns = Fraction(100), []
            for point in points:
                passive = Fraction(path[point - 1])
                returns.append(0 - (passive / prior - 1))
                prior = passive
            mean = sum(returns) / len(returns)
            variance = sum((r - mean) ** 2 for r in returns) / (len(returns) - 1)
            self.assertEqual((mean, variance, mean ** 2 / variance), (moment, moment, moment))


class Boundary(unittest.TestCase):
    """Deferral coverage read from the record, against the order of events in the ledger model."""

    LATE_ONLY = [205, 634, 697, 788, 986, 998, 1157, 1255]

    def test_counts(self):
        _, _, _, facts = oracle.compare(CLEAN_V2, CASES_V2)
        wanted = {key: [] for key in oracle.BOUNDARY}
        for i, case in enumerate(CASES_V2):
            _, _, _, parts, passive, _, _ = oracle.simulate(case)
            if not passive.desired or not passive.desired[1]:
                continue
            exits = [last for _, last, *_ in parts[:-1]]
            decided, filled = passive.desired[0], passive.fill[0] if passive.fill else None
            crossed = [e for e in exits if decided <= e and (filled is None or filled > e)]
            refusals = [event[0] for event in passive.events if event[1] == 1]
            if crossed:
                wanted['carried'].append(i)
            if crossed and filled and refusals:
                wanted['deferred-late'].append(i)
                # Refused before the last boundary crossed, or first refused after it.
                wanted['deferred-before' if refusals[0] <= crossed[-1] else 'deferred-after'].append(i)
        self.assertEqual({key: [i for i, fact in enumerate(facts) if fact[key]] for key in oracle.BOUNDARY}, wanted)
        self.assertEqual([len(wanted[key]) for key in oracle.BOUNDARY], [158, 56, 48, 8])
        self.assertEqual(wanted['deferred-after'], self.LATE_ONLY)

    def test_case_205(self):
        """Decided at 1, boundary after 3, refused at 4, bought at 5: no deferral preceded the boundary."""
        case = CASES_V2[205]
        self.assertEqual(oracle.geometry(case)[1][0][1], 3)
        passive = oracle.simulate(case)[4]
        self.assertEqual((passive.desired[0], passive.fill[0]), (1, 5))
        self.assertEqual([event[0] for event in passive.events if event[1] == 1], [4])
        _, _, errors, facts = oracle.compare([CLEAN_V2[205]], [case])
        self.assertEqual(errors, [])
        cells = oracle.matrix([case], facts)
        self.assertEqual([cells[name] for name in oracle.BOUNDARY.values()], [1, 1, 0, 1])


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
