# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the VALIDATION-012 oracle and mutation detection classifier.

The end-to-end controls run the real oracle (comparison, reporting and exit
status) as a subprocess against a stand-in program that replays prepared
output. That output is the oracle's own prediction rendered in the Ada
format, a fault model of it, or a corruption of it; no Ada build is needed.

Run: python3 -B validation/tests/test_minute_continuous_sensitivity_detection.py
"""
from contextlib import contextmanager, redirect_stdout
import io
import json
import math
import os
from pathlib import Path
from random import Random
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
import minute_continuous_sensitivity_oracle as oracle  # noqa: E402
from minute_continuous_sensitivity_detection import (  # noqa: E402
    NotDetected, assertion, identity_clean, identity_detection, oracle_clean, oracle_detection)

ORACLE = HERE / 'minute_continuous_sensitivity_oracle.py'
IDENTITY = HERE / 'minute_continuous_sensitivity_identity.py'
GOLDEN = (HERE / 'minute_continuous_sensitivity_golden.txt').read_text()
MISMATCH, INVALID = oracle.MISMATCH_STATUS, oracle.INVALID_STATUS


def record(campaign='v1', executions=1574, mismatches=0, first=None, exact=124670, **extra):
    cases = {'v1': 700, 'v2': 400}.get(campaign, 700)
    data = {'campaign': campaign, 'cases': cases, 'lines': cases, 'executions': executions,
            'expected_executions': executions, 'exact': exact, 'ratios': 3148, 'invalid': 39, 'selection': 38,
            'experiments': 623, 'validated_experiments': 623, 'mismatches': mismatches,
            'differing_cases': 1 if mismatches else 0, 'first': first, 'first_exact': first,
            'evidence_errors': 0, 'evidence': {}, 'invalid_cases': 0, 'first_error': None,
            'status': 'mismatch' if mismatches else 'clean'}
    data.update(extra)
    return 'ORACLE-RESULT ' + json.dumps(data) + '\n'


def complete(status='clean', campaigns=('v1', 'v2')):
    code = {'clean': 0, 'mismatch': MISMATCH, 'invalid': INVALID}[status]
    return 'ORACLE-COMPLETE ' + json.dumps({'campaigns': list(campaigns), 'status': status, 'exit': code}) + '\n'


def result(campaign='v1', executions=1574, mismatches=0, first=None, exact=124670):
    """Full oracle stdout: the given campaign record, the other campaign clean, and the closing record."""
    given = record(campaign, executions, mismatches, first, exact)
    other = record('v2' if campaign == 'v1' else 'v1', exact=142163 if campaign == 'v1' else 124670)
    status = 'mismatch' if mismatches else 'clean'
    return (given + other if campaign == 'v1' else other + given) + complete(status)


DIFF = {'case': 1, 'field': 84, 'kind': 'exact', 'expected': 9343795537, 'observed': 9343795538}


def render(values):
    """One output line in the Ada format: integers, and ratios as 'Image of Long_Float."""
    return ' '.join(f'{v:.17E}' if type(v) is float else str(v) for v in values)


@contextmanager
def patched(owner, name, value):
    saved = getattr(owner, name)
    setattr(owner, name, value)
    try:
        yield
    finally:
        setattr(owner, name, saved)


def purchases_before_sales(self, seq, prices):
    """Fault model of the 'purchases before sales' mutant: purchases settle first."""
    for slot in (0, 1):
        if not prices[slot]:
            self.events.append((seq, slot + 1, 0, 0, 0))
            self.missing += 1
    for sale in (False, True):
        for slot in (0, 1):
            target = self.pending[slot]
            if prices[slot] and target is not None and (target < self.shares[slot]) == sale:
                self.settle(seq, slot, prices[slot])


def truncated_fee(fixed, rate, notional):
    """Fault model of the 'proportional fee truncated' mutant."""
    return fixed + notional * rate // oracle.BPS


STAND_IN = '''#!/bin/sh
# Replays $dir/MODE.out; then optional MODE.signal (kill itself) or MODE.status.
cat > /dev/null
dir=$(dirname "$0")
[ -f "$dir/$1.out" ] && cat "$dir/$1.out"
[ -f "$dir/$1.signal" ] && kill -s "$(cat "$dir/$1.signal")" $$
[ -f "$dir/$1.status" ] && exit "$(cat "$dir/$1.status")"
exit 0
'''


def run_oracle(v1=None, v2=None, total=700, extra=400, signal=None, status=None):
    """Run the real oracle against replayed output; (exit status, stdout).

    V1 and V2 are lists of output lines (None: the program prints nothing).
    SIGNAL and STATUS map a mode to a signal name or exit status.
    """
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        program = work / 'program'
        program.write_text(STAND_IN)
        program.chmod(0o755)
        for mode, lines in (('generated', v1), ('generated-v2', v2)):
            if lines is not None:
                (work / f'{mode}.out').write_text(''.join(line + '\n' for line in lines))
        for suffix, settings in (('signal', signal), ('status', status)):
            for mode, value in (settings or {}).items():
                (work / f'{mode}.{suffix}').write_text(str(value))
        run = subprocess.run([sys.executable, '-B', str(ORACLE), str(program), str(total), str(extra)],
                             capture_output=True, text=True, timeout=300)
        return run.returncode, run.stdout


def records(stdout):
    return {r['campaign']: r for r in (json.loads(line.split(' ', 1)[1]) for line in stdout.splitlines()
                                       if line.startswith('ORACLE-RESULT '))}


def rejected(test, function, *args, pattern=None):
    """Assert the classifier rejects the evidence; return its reason."""
    with test.assertRaises(NotDetected) as caught:
        function(*args)
    if pattern:
        test.assertRegex(str(caught.exception), pattern)
    return str(caught.exception)


class Classifier(unittest.TestCase):
    """The seven R1 classifier controls, over complete oracle reports."""

    def test_perfect_output_is_not_detection(self):
        # Contains the key 'exact' (the old substring test) but every value matches.
        stdout = result()
        self.assertIn('exact', stdout)
        rejected(self, oracle_detection, 0, stdout, pattern='all values match')
        rejected(self, oracle_detection, MISMATCH, stdout, pattern='all values match')
        self.assertEqual(len(oracle_clean(0, stdout)), 2)

    def test_insufficient_coverage_is_not_detection(self):
        rejected(self, oracle_detection, MISMATCH, result(executions=680, mismatches=18, first=DIFF),
                 pattern='insufficient executions: 680')
        rejected(self, oracle_clean, 0, result(executions=680))

    def test_actual_discrepancy_is_detection(self):
        text = oracle_detection(MISMATCH, result(mismatches=40, first=DIFF))
        self.assertIn('first case 1 field 84 expected 9343795537 observed 9343795538', text)

    def test_non_value_discrepancies_are_not_detection(self):
        for first in ({**DIFF, 'kind': 'shape', 'field': None}, {**DIFF, 'kind': 'ratio'},
                      {**DIFF, 'kind': 'format', 'observed': 'x'}, {**DIFF, 'observed': DIFF['expected']},
                      {**DIFF, 'case': None}):
            rejected(self, oracle_detection, MISMATCH, result(mismatches=1, first=first))

    def test_malformed_or_missing_output_is_not_detection(self):
        for stdout in ('', 'Traceback (most recent call last):\n', 'ORACLE-RESULT {not json\n',
                       record('v2', mismatches=3, first=DIFF) + complete('mismatch', ('v2',)),
                       result(campaign='v2', mismatches=3, first=DIFF)):
            rejected(self, oracle_detection, MISMATCH, stdout)

    def test_clean_exit_with_mismatches_is_rejected(self):
        rejected(self, oracle_detection, 0, result(mismatches=1, first=DIFF), pattern='exited cleanly')

    def test_assertions_require_the_named_reason(self):
        self.assertEqual(assertion(1, 'raised ADA.ASSERTIONS.ASSERTION_ERROR : expensive fixed\n', 'expensive fixed'),
                         'expensive fixed')
        self.assertEqual(assertion(1, 'raised X : case c scenario 1\n', 'case c scenario'), 'case c scenario 1')
        for code, stderr in ((0, ''), (1, ''), (-9, 'Killed'), (1, 'raised X : expensive slippage\n'),
                             (1, 'raised X : other expensive fixed\n'), (1, 'gprbuild: *** compilation phase failed')):
            rejected(self, assertion, code, stderr, 'expensive fixed')


class Reports(unittest.TestCase):
    """Report-level controls: incomplete, duplicate or terminated oracle output."""

    def test_duplicate_or_missing_campaign_records(self):
        v1, v2 = record(mismatches=40, first=DIFF), record('v2', exact=142163)
        for stdout in (v1 + v1 + v2 + complete('mismatch'), v1 + v2 + v2 + complete('mismatch'),
                       v1 + complete('mismatch', ('v1',)), v1 + v2 + record('v3') + complete('mismatch'),
                       v1 + v2, v1 + v2 + complete('mismatch') + complete('mismatch'),
                       v1 + v2 + complete('mismatch') + v1):
            rejected(self, oracle_detection, MISMATCH, stdout)
        self.assertIn('duplicate campaign v1', rejected(self, oracle_detection, MISMATCH, v1 + v1 + v2 + complete()))

    def test_incomplete_campaign_records(self):
        for change in ({'cases': 300, 'lines': 300}, {'lines': 699}, {'validated_experiments': 622},
                       {'expected_executions': 1577}, {'evidence_errors': 1, 'evidence': {'malformed': 1}},
                       {'status': 'invalid'}, {'first_error': {**DIFF, 'kind': 'nonfinite'}}, {'executions': '1574'},
                       {'exact': -1}, {'first_exact': 'case 1'}):
            data = json.loads(record(mismatches=40, first=DIFF)[len('ORACLE-RESULT '):])
            data.update(change)
            stdout = 'ORACLE-RESULT ' + json.dumps(data) + '\n' + record('v2', exact=142163) + complete('mismatch')
            rejected(self, oracle_detection, MISMATCH, stdout)

    def test_process_failures_after_valid_records(self):
        stdout = result(mismatches=40, first=DIFF)
        first_only = stdout.splitlines(True)[0]
        self.assertIn('first case 1 field 84', oracle_detection(MISMATCH, stdout))
        rejected(self, oracle_detection, -9, first_only, pattern='campaign v2 absent')
        rejected(self, oracle_detection, -9, stdout, pattern='signal 9')
        for code in (0, 1, 2, INVALID, -15, 'timeout'):
            rejected(self, oracle_detection, code, stdout)
        for code in (MISMATCH, 1, -9, 'timeout'):
            rejected(self, oracle_clean, code, result())


class Comparison(unittest.TestCase):
    """The real comparison and reporting functions on one valid record."""

    @classmethod
    def setUpClass(cls):
        rng = Random(120012)
        cls.cases = [oracle.generate(rng, i) for i in range(2)]
        cls.want = oracle.predict(cls.cases[1])
        cls.ratios = [j for j, v in enumerate(cls.want) if type(v) is float]

    def compare(self, values=None, line=None, predictor=oracle.predict):
        lines = [render(oracle.predict(self.cases[0])), line if line is not None else render(values)]
        with redirect_stdout(io.StringIO()):
            counts, mismatches, errors = oracle.compare(lines, self.cases, predictor)
            status = oracle.report('v1', self.cases, lines, counts, mismatches, errors)['status']
        return counts, mismatches, errors, status

    def test_finite_tolerance_preserved(self):
        j = self.ratios[0]
        near, far = list(self.want), list(self.want)
        near[j] += 5e-13
        far[j] += 2e-12
        counts, mismatches, errors, _ = self.compare(near)
        self.assertEqual((mismatches, errors, counts['ratios']), ([], [], len(self.ratios)))
        _, mismatches, errors, status = self.compare(far)
        self.assertEqual(([m[1:3] for m in mismatches], errors, status), ([(j, 'ratio')], [], 'insufficient'))

    def test_observed_nonfinite_values_are_invalid(self):
        for token in ('nan', 'NaN', '-nan', 'inf', '+inf', '-inf', 'Infinity', '+Inf*******', '-Inf*******', '1e999'):
            fields = render(self.want).split()
            fields[self.ratios[0]] = token
            counts, mismatches, errors, status = self.compare(line=' '.join(fields))
            self.assertEqual([e[1:3] for e in errors], [(self.ratios[0], 'nonfinite')], token)
            self.assertEqual((mismatches, counts['executions'], counts['ratios'], status), ([], 0, 0, 'invalid'))

    def test_expected_nonfinite_values_are_invalid(self):
        for value in (math.nan, math.inf, -math.inf):
            def predictor(case, value=value):
                return [value if type(v) is float else v for v in oracle.predict(case)]
            counts, mismatches, errors, status = self.compare(self.want, predictor=predictor)
            self.assertEqual({e[2] for e in errors}, {'expected-nonfinite'})
            self.assertEqual(len([e for e in errors if e[0] == 1]), len(self.ratios))
            self.assertEqual((mismatches, counts['executions'], status), ([], 0, 'invalid'))

    def test_unparsable_values_are_invalid(self):
        for j, token in ((self.ratios[0], '0.1x'), (self.ratios[0], ''), (5, '1.5'), (5, '12a'), (5, '--1')):
            fields = render(self.want).split()
            fields[j] = token
            counts, mismatches, errors, status = self.compare(line=' '.join(f for f in fields if f))
            self.assertTrue(errors, (j, token))
            self.assertEqual((counts['executions'], status), (0, 'invalid'))


class Campaigns(unittest.TestCase):
    """End-to-end controls: the real oracle over the complete deterministic campaigns."""

    @classmethod
    def setUpClass(cls):
        rng = Random(120012)
        cls.v1_cases = [oracle.generate(rng, i) for i in range(700)]
        cls.v2_cases = oracle.campaign_v2(400)
        cls.v1 = [render(oracle.predict(c)) for c in cls.v1_cases]
        cls.v2 = [render(oracle.predict_v2(c)) for c in cls.v2_cases]
        with patched(oracle, 'fee', truncated_fee):
            cls.fee_v1 = [render(oracle.predict(c)) for c in cls.v1_cases]
        with patched(oracle.Ledger2, 'opening', purchases_before_sales):
            cls.order_v2 = [render(oracle.predict_v2(c)) for c in cls.v2_cases]

    def detected(self, code, stdout, campaign):
        return oracle_detection(code, stdout, campaign)

    def test_perfectly_matching_output(self):
        code, stdout = run_oracle(self.v1, self.v2)
        self.assertEqual(code, oracle.CLEAN_STATUS)
        found = records(stdout)
        self.assertEqual([(r['executions'], r['exact'], r['ratios'], r['mismatches'], r['evidence_errors'])
                          for r in found.values()], [(1574, 124670, 3148, 0, 0), (1120, 142163, 2240, 0, 0)])
        self.assertEqual(len(oracle_clean(code, stdout)), 2)
        for campaign in ('v1', 'v2'):
            rejected(self, oracle_detection, code, stdout, campaign, pattern='all values match')

    def test_expected_nonfinite_ratios_complete_campaigns(self):
        # The independent review's reproducer: every expected ratio is NaN.
        for value in (math.nan, math.inf, -math.inf):
            def nonfinite(predictor):
                return lambda case: [value if type(v) is float else v for v in predictor(case)]
            with tempfile.TemporaryDirectory() as directory, \
                    patched(oracle, 'predict', nonfinite(oracle.predict)), \
                    patched(oracle, 'predict_v2', nonfinite(oracle.predict_v2)):
                program = Path(directory) / 'program'
                program.write_text(STAND_IN)
                program.chmod(0o755)
                (Path(directory) / 'generated.out').write_text('\n'.join(self.v1) + '\n')
                (Path(directory) / 'generated-v2.out').write_text('\n'.join(self.v2) + '\n')
                out = io.StringIO()
                with redirect_stdout(out):
                    code = oracle.main(str(program), 700, 400)
            stdout = out.getvalue()
            found = records(stdout)
            self.assertEqual(code, INVALID, value)
            self.assertEqual([(r['evidence'], r['executions'], r['ratios'], r['mismatches']) for r in found.values()],
                             [({'expected-nonfinite': 3148}, 0, 0, 0), ({'expected-nonfinite': 2240}, 0, 0, 0)])
            rejected(self, oracle_clean, 0, stdout, pattern='invalid evidence in v1')

    def test_observed_nonfinite_ratios_complete_campaigns(self):
        for token in ('NaN', 'inf', '-inf'):
            def corrupt(lines):
                return [' '.join(token if 'E' in f else f for f in line.split()) for line in lines]
            code, stdout = run_oracle(corrupt(self.v1), corrupt(self.v2))
            found = records(stdout)
            self.assertEqual(code, INVALID, token)
            self.assertEqual([(r['evidence'], r['executions'], r['mismatches']) for r in found.values()],
                             [({'nonfinite': 3148}, 0, 0), ({'nonfinite': 2240}, 0, 0)], token)
            rejected(self, oracle_clean, code, stdout)
            rejected(self, oracle_clean, 0, stdout, pattern='invalid evidence')

    def test_insufficient_executions(self):
        code, stdout = run_oracle(self.v1[:300], None, total=300, extra=0)
        self.assertEqual((code, records(stdout)['v1']['executions'], records(stdout)['v1']['status']),
                         (INVALID, 680, 'insufficient'))
        rejected(self, oracle_clean, code, stdout, pattern='campaign v2 absent')
        rejected(self, oracle_clean, code, stdout, {'v1': 300}, pattern='insufficient executions: 680')
        fee = self.fee_v1[:300]
        code, stdout = run_oracle(fee, None, total=300, extra=0)
        rejected(self, oracle_detection, code, stdout, 'v1', {'v1': 300}, pattern='insufficient executions: 680')

    def test_genuine_v1_discrepancy_is_detected(self):
        code, stdout = run_oracle(self.fee_v1, self.v2)
        self.assertEqual(code, MISMATCH)
        text = self.detected(code, stdout, 'v1')
        self.assertIn('1547 mismatched values in 40 cases over 1574 validated executions', text)
        self.assertIn('first case 1 field 84 expected 9343795537 observed 9343795538', text)
        rejected(self, oracle_detection, code, stdout, 'v2', pattern='no exact-value discrepancy in v2')

    def test_discrepancy_followed_by_malformed_experiments(self):
        # The independent review's reproducer: one genuine discrepancy, every
        # other experiment malformed, outcomes and a clean v2 preserved.
        lines = list(self.v1)
        fields = lines[1].split()
        self.assertEqual(fields[84], '9343795537')
        fields[84] = '9343795538'
        lines[1] = ' '.join(fields)
        lines = [line if i == 1 or line in ('invalid', 'selection') else 'malformed experiment row'
                 for i, line in enumerate(lines)]
        code, stdout = run_oracle(lines, self.v2)
        v1 = records(stdout)['v1']
        self.assertEqual(code, INVALID)
        self.assertEqual((v1['executions'], v1['expected_executions'], v1['validated_experiments'], v1['mismatches'],
                          v1['evidence']), (3, 1574, 1, 1, {'malformed': 622}))
        self.assertEqual(v1['first_exact'], DIFF)
        rejected(self, oracle_detection, code, stdout, 'v1', pattern='invalid evidence in v1')
        rejected(self, oracle_detection, MISMATCH, stdout, 'v1', pattern='invalid evidence in v1')

    def test_valid_v1_mismatch_with_missing_or_failed_v2(self):
        variants = {'no v2 output': dict(v2=None), 'v2 truncated': dict(v2=self.v2[:200]),
                    'v2 exit status': dict(v2=self.v2, status={'generated-v2': 1}),
                    'v2 killed': dict(v2=self.v2, signal={'generated-v2': 'KILL'}),
                    'v2 surplus line': dict(v2=self.v2 + ['invalid'])}
        for name, change in variants.items():
            code, stdout = run_oracle(self.fee_v1, **change)
            self.assertEqual(code, INVALID, name)
            self.assertEqual(records(stdout)['v1']['status'], 'mismatch', name)
            reason = rejected(self, oracle_detection, code, stdout, 'v1')
            self.assertIn('v2', reason, name)
            rejected(self, oracle_detection, MISMATCH, stdout, 'v1', pattern='invalid evidence in v2')

    def test_duplicate_and_terminated_reports(self):
        code, stdout = run_oracle(self.fee_v1, self.v2)
        head = stdout.splitlines(True)
        result_lines = [line for line in head if line.startswith('ORACLE-RESULT')]
        rejected(self, oracle_detection, code, stdout + stdout, 'v1')
        rejected(self, oracle_detection, code, result_lines[0] + stdout, 'v1', pattern='duplicate campaign v1')
        # The oracle terminated after printing a valid-looking v1 record.
        for prefix in (result_lines[0], ''.join(result_lines)):
            for status in (-9, -15, 1, MISMATCH):
                rejected(self, oracle_detection, status, prefix, 'v1')
        rejected(self, oracle_detection, -9, stdout, 'v1', pattern='signal 9')
        # The program under test terminated after printing a complete, valid campaign.
        code, stdout = run_oracle(self.fee_v1, self.v2, signal={'generated': 'KILL'})
        self.assertEqual((code, records(stdout)['v1']['evidence']), (INVALID, {'process': 1}))
        rejected(self, oracle_detection, code, stdout, 'v1', pattern='invalid evidence in v1')

    def test_missing_and_extra_numeric_fields(self):
        # The first valid experiment with opening events that the fee fault leaves unchanged.
        def events(i):
            segments = oracle.layout(oracle.Reader(oracle.predict(self.v1_cases[i]), observed=False),
                                     self.v1_cases[i], False)
            return segments[2][0], segments[3]
        i = next(i for i, (clean, faulty) in enumerate(zip(self.v1, self.fee_v1))
                 if clean == faulty and clean not in ('invalid', 'selection') and events(i)[0][1])
        event_count, first_event = events(i)
        variants = {'missing middle field': (lambda f: f.pop(20), 'truncated'),
                    'missing final field': (lambda f: f.pop(), 'truncated'),
                    'extra final field': (lambda f: f.append('0'), 'surplus'),
                    # Misaligns every later field: whichever check fails first, never a discrepancy.
                    'extra middle field': (lambda f: f.insert(20, '0'), None),
                    'count as text': (lambda f: f.__setitem__(0, 'two'), 'malformed'),
                    'ratio in an integer field': (lambda f: f.__setitem__(5, '1.0E+00'), 'malformed'),
                    'event count too large': (lambda f: f.__setitem__(event_count[0], '999'), 'domain'),
                    'disposition out of domain': (lambda f: f.__setitem__(first_event[2][0], '3'), 'domain')}
        for name, (change, kind) in variants.items():
            lines = list(self.fee_v1)
            fields = lines[i].split()
            change(fields)
            lines[i] = ' '.join(fields)
            code, stdout = run_oracle(lines, self.v2)
            v1 = records(stdout)['v1']
            self.assertEqual(code, INVALID, name)
            # The record is excluded; the 40 genuine discrepancies elsewhere remain.
            self.assertEqual((v1['invalid_cases'], v1['executions'], v1['mismatches']),
                             (1, 1574 - len(self.v1_cases[i][10]), 1547), name)
            self.assertTrue(set(v1['evidence']) <= {'truncated', 'surplus', 'malformed', 'domain', 'schema'}, name)
            if kind:
                self.assertIn(kind, v1['evidence'], name)
            rejected(self, oracle_detection, code, stdout, 'v1', pattern='invalid evidence in v1')
            rejected(self, oracle_detection, MISMATCH, stdout, 'v1', pattern='invalid evidence in v1')

    def test_variable_length_event_counts(self):
        # Purchases before sales changes the declared opening-event counts of
        # v2 cases 61 and 237; both records stay structurally complete.
        def counts(line, case):
            fields, out = line.split(), []
            folds, rows = int(fields[0]), oracle.releases(case)
            at = 1 + folds
            for _ in case[10]:
                at += 15 + rows * (3 + case[7])
                out.append(int(fields[at]))
                at += 1 + 5 * out[-1] + folds + 2 + 2 + folds
            self.assertEqual(at, len(fields))
            return out
        for case, clean, faulty in ((61, [14, 14, 14, 14], [13, 13, 14, 14]),
                                    (237, [12, 12, 13, 18], [12, 12, 14, 18])):
            self.assertEqual(counts(self.v2[case], self.v2_cases[case]), clean)
            self.assertEqual(counts(self.order_v2[case], self.v2_cases[case]), faulty)
            self.assertNotEqual(len(self.v2[case].split()), len(self.order_v2[case].split()))
        code, stdout = run_oracle(self.v1, self.order_v2)
        v2 = records(stdout)['v2']
        self.assertEqual((code, v2['evidence_errors'], v2['executions'], v2['differing_cases']),
                         (MISMATCH, 0, 1120, 36))
        text = self.detected(code, stdout, 'v2')
        self.assertIn('in 36 cases over 1120 validated executions', text)
        self.assertIn('first case 2 field 151 expected 1 observed 2', text)
        rejected(self, oracle_detection, code, stdout, 'v1', pattern='no exact-value discrepancy in v1')
        # Truncating the changed record, or declaring a count its events do not
        # follow, is invalid evidence rather than a financial discrepancy.
        for name, change in (('truncated', lambda f: f[:-1]), ('extended', lambda f: f + ['0'] * 5)):
            lines = list(self.order_v2)
            lines[61] = ' '.join(change(lines[61].split()))
            code, stdout = run_oracle(self.v1, lines)
            self.assertEqual((code, records(stdout)['v2']['invalid_cases']), (INVALID, 1), name)
            rejected(self, oracle_detection, code, stdout, 'v2', pattern='invalid evidence in v2')


class Identity(unittest.TestCase):
    """The identity reconstruction and its structured classification."""

    def rebuild(self, text):
        with tempfile.NamedTemporaryFile('w', suffix='.out') as output:
            output.write(text)
            output.flush()
            run = subprocess.run([sys.executable, '-B', str(IDENTITY), output.name], capture_output=True, text=True,
                                 timeout=60)
        return run.returncode, run.stdout, run.stderr

    def golden_with(self, line, change):
        lines = GOLDEN.splitlines()
        lines[line] = change(lines[line])
        return '\n'.join(lines) + '\n'

    def test_clean_golden(self):
        self.assertEqual(identity_clean(*self.rebuild(GOLDEN))['mismatches'], [])
        rejected(self, identity_detection, *self.rebuild(GOLDEN), ['experiment'])

    def test_specific_identity_disagreements(self):
        other = 'f' * 64
        experiment = self.rebuild(self.golden_with(0, lambda line: line[:-64] + other))
        self.assertIn('experiment', identity_detection(*experiment, ['experiment']))
        rejected(self, identity_detection, *experiment, ['scenario 1', 'scenario 2', 'scenario 3'])
        # A reported scenario identity also changes the framed experiment identity.
        scenario = self.rebuild(self.golden_with(1, lambda line: line.replace(line.split()[2], other)))
        self.assertEqual(scenario[0], 3)
        self.assertIn('"mismatches": ["scenario 1", "experiment"]', scenario[1])
        for expected in (['experiment'], ['scenario 1', 'scenario 2', 'scenario 3']):
            rejected(self, identity_detection, *scenario, expected)

    def test_malformed_identity_output(self):
        malformed = {'extra field': self.golden_with(1, lambda line: line + ' deadbeef'),
                     'missing field': self.golden_with(1, lambda line: line.rsplit(' ', 1)[0]),
                     'missing record': self.golden_with(5, lambda line: 'removed'),
                     'duplicate record': GOLDEN + GOLDEN.splitlines()[1] + '\n',
                     'bad digest': self.golden_with(0, lambda line: line[:-1] + 'G'),
                     'empty': ''}
        for name, text in malformed.items():
            run = self.rebuild(text)
            self.assertEqual(run[0], 4, name)
            rejected(self, identity_detection, *run, ['experiment'], pattern='malformed identity records')
            rejected(self, identity_clean, *run)

    def test_traceback_mentioning_identity_is_not_detection(self):
        # The R1 classifier accepted any failure whose stderr contained 'identity',
        # including a traceback through minute_continuous_sensitivity_identity.py.
        traceback = ('Traceback (most recent call last):\n'
                     '  File "validation/tests/minute_continuous_sensitivity_identity.py", line 64, in main\n'
                     '    for (_, ordinal, row_id, trace, validation), point in zip(scenarios, points):\n'
                     'ValueError: too many values to unpack (expected 5)\n')
        for stderr in (traceback, traceback.replace('ValueError: too many values to unpack (expected 5)',
                                                    'IndexError: list index out of range'),
                       traceback.replace('ValueError: too many values to unpack (expected 5)',
                                         "AssertionError: ('scenario identity', '1')"),
                       "ModuleNotFoundError: No module named 'minute_continuous_trace'\n",
                       "FileNotFoundError: [Errno 2] No such file or directory: 'build/mutant.out'\n"):
            self.assertIn('identity', traceback)
            for code in (1, 3, 4):
                rejected(self, identity_detection, code, '', stderr, ['experiment'])
        valid = self.rebuild(self.golden_with(0, lambda line: line[:-64] + 'f' * 64))
        for code, stdout, stderr in ((valid[0], valid[1], traceback), ('timeout', '', ''), (-9, valid[1], ''),
                                     (1, valid[1], ''), (3, 'IDENTITY-RESULT {not json\n', ''),
                                     (3, valid[1] + valid[1], ''), (3, '', '')):
            rejected(self, identity_detection, code, stdout, stderr, ['experiment'])


if __name__ == '__main__':
    unittest.main()
