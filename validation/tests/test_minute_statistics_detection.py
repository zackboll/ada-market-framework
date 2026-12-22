# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the VALIDATION-014 oracle, identity and classifier.

The real oracle judges a stand-in program's output: the oracle's own prediction in
the Ada program's layout, or a corruption of it. Most runs call the oracle's judge in
this process, where a record whose lines are identical to one already judged clean
reuses that result. Process tests run the oracle as a command, without any reuse, and
must report exactly the same. No Ada build is needed. Only complete, valid, matching evidence may be certified,
and invalid evidence may never count as detection, even beside a discrepancy.

Run: python3 -B validation/tests/test_minute_statistics_detection.py
"""
from contextlib import contextmanager, redirect_stdout
from io import StringIO
import json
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
    """The program's lossless spelling of the nearest Performance.Ratio."""
    if value is None:
        return 'NA'
    mantissa, exponent = oracle.parts(oracle.Fraction(value))
    return f'{mantissa}p{exponent:+}'


def near(value):
    return number(oracle.Fraction(value))


BELOW_ONE = f'{2**64 - 1}p-64'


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
    lines += [['RUN', want['index'], want['id'](source)], *report(want, design[7])]
    if not design[7]:
        lines += [['TWIN', want['index'], want['id'](source, True)], *report(want, True)]
    return [' '.join(map(str, line)) for line in [*lines, ['END']]]


def report(want, retain):
    historical, table, distributions = want['experiment']
    lines = [['HIST', *map(number, historical)]]
    lines += [['PATH', *map(number, row)] for row in table] if retain else []
    lines += [['DIST', *counted, *map(number, values)] for counted, values in distributions]
    for (k, op, _), bound in zip(oracle.EVENTS, oracle.NATIVE):
        known = [oracle.native(row[k]) for row in table if row[k] is not None]
        hits = sum(oracle.matching(op, v, bound) for v in known)
        lines.append(['FREQ', hits, len(known), len(table) - len(known),
                      number(oracle.Fraction(hits, len(known)) if known else None)])
    return lines


def predicted():
    lines = []
    for case, design in CASES:
        simulated = oracle.simulate(case)
        lines += [simulated] if isinstance(simulated, str) else [
            line for paired in (False, True) for line in render(case, design, simulated, paired)]
    return [*lines, 'COMPLETE']


@contextmanager
def unchanged_records_once():
    """Reuse work that cannot differ between runs: predictions, and records with identical lines."""
    names = ('simulate', 'predict', 'read', 'compare_record')
    simulate, predict, read, compare_record = originals = [getattr(oracle, name) for name in names]
    #  CASES keeps every case alive, so its identity is a stable key.
    known = {id(case) for case, _ in CASES}
    simulations, predictions, records, clean = {}, {}, {}, {}

    def simulate_once(case):
        assert id(case) in known
        if id(case) not in simulations:
            simulations[id(case)] = simulate(case)
        return simulations[id(case)]

    def predict_once(case, design, simulated, paired):
        key = id(case), paired
        if key not in predictions:
            predictions[key] = predict(case, design, simulated, paired)
        return predictions[key]

    def read_once(reader, case, design, paired):
        key, start = (id(case), paired), reader.at
        lines, got = records.get(key, (None, None))
        if lines is not None and reader.lines[start:start + len(lines)] == lines:
            reader.at += len(lines)
            return got
        got = read(reader, case, design, paired)
        records.setdefault(key, (reader.lines[start:reader.at], got))
        return got

    def compare_once(tally, want, got, design):
        if id(got) in clean:
            answer, fields, counts, _ = clean[id(got)]
            tally.field += fields
            tally.counts.update(counts)
            return answer
        fields, counts, found = tally.field, tally.counts.copy(), len(tally.found)
        answer = compare_record(tally, want, got, design)
        if len(tally.found) == found and isinstance(got, dict):
            #  Keeping GOT alive keeps its identity unique.
            clean[id(got)] = answer, tally.field - fields, tally.counts - counts, got
        return answer
    for name, function in zip(names, (simulate_once, predict_once, read_once, compare_once)):
        setattr(oracle, name, function)
    try:
        yield
    finally:
        for name, function in zip(names, originals):
            setattr(oracle, name, function)


def run_oracle(lines):
    """(exit status, standard output) of the judge on LINES from a program that exited cleanly."""
    out = StringIO()
    with redirect_stdout(out):
        code = oracle.judge(0, ''.join(line + '\n' for line in lines), CASES)
    return code, out.getvalue()


def run_command(lines, status=0, total=oracle.GENERATED):
    """The same through the oracle's command line and a stub program."""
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
        cls.enterClassContext(unchanged_records_once())
        cls.lines = predicted()

    def rejected(self, lines, command=None):
        code, stdout = run_oracle(lines) if command is None else run_command(lines, **command)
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
                   'historical return': ('ratio', edit(self.lines, 'HIST', 2, lambda _: near('0.123'))),
                   'replicate metric': ('ratio', edit(self.lines, 'PATH', 1, lambda _: near('9.5'))),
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
        first_path = next(n for n, x in enumerate(lines) if x.startswith('PATH'))
        corruptions = {
            'missing end': lines[:-1], 'surplus line': [*lines, 'COMPLETE'], 'empty': [],
            'truncated run': lines[:len(lines) // 2], 'missing row': [x for n, x in enumerate(lines) if n != 1],
            'nonfinite': edit(lines, 'HIST', 1, lambda _: '+Inf*******', late),
            'malformed ratio': edit(lines, 'HIST', 1, lambda _: '1.2.3', late),
            'nonfinite replicate': edit(lines, 'PATH', 13, lambda _: '+Inf*******', late),
            'not a number replicate': edit(lines, 'PATH', 13, lambda _: 'NaN********', late),
            'rounded decimal replicate': edit(lines, 'PATH', 13, lambda _: '1.00000000000000000E+00', late),
            'short mantissa': edit(lines, 'PATH', 13, lambda _: '1p+0', late),
            'exponent beyond the type': edit(lines, 'PATH', 13, lambda _: f'{2**63}p+99999', late),
            'missing replicate': [x for n, x in enumerate(lines) if n != first_path],
            'malformed digest': edit(lines, 'ACTIVE', 5, lambda x: x[:-1] + 'Z', late),
            'truncated digest': edit(lines, 'RUN', 1, lambda x: x[:-1], late),
            'negative wealth': edit(lines, 'HIST', 1, lambda _: near('-0.5'), late),
            'fractional ruin': edit(lines, 'HIST', 9, lambda _: near('0.5'), late),
            'drawdown above one': edit(lines, 'HIST', 7, lambda _: near('1.5'), late),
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

    def event_line(self, event, wanted):
        """First FREQ line of EVENT in a retained record with some but not all WANTED counts."""
        at = None
        for n, line in enumerate(self.lines):
            fields = line.split()
            if fields[0] in ('RUN', 'TWIN'):
                tag, at = fields[0], n
            elif fields[0] == 'FREQ' and self.lines[n - event].startswith('FREQ') and \
                    not self.lines[n - event - 1].startswith('FREQ') and tag == 'RUN' and \
                    self.lines[at + 2].startswith('PATH') and wanted(*map(int, fields[1:4])):
                return n, fields
        raise AssertionError(event)

    def judged(self, changes, kinds):
        """The changed lines must be reported as exactly KINDS, in complete valid evidence."""
        lines = list(self.lines)
        for at, fields in changes:
            lines[at] = ' '.join(map(str, fields))
        code, stdout = run_oracle(lines)
        self.assertEqual(code, 3, stdout[:400])
        oracle_detection(code, stdout, kinds)
        with self.assertRaises(NotDetected):
            oracle_clean(code, stdout)
        with self.assertRaises(NotDetected):
            oracle_detection(code, stdout, frozenset(['ratio']))

    def test_event_accounting(self):
        """Each corrupted count is possible evidence, so only recounting can reject it."""
        name = 'NEGATIVE_ALPHA/0 '
        at, (tag, hits, valid, absent, share) = self.event_line(7, lambda h, v, a: 0 < h < v and a > 0)
        hits, valid, absent = int(hits), int(valid), int(absent)

        def line(h, v, a):
            return tag, h, v, a, number(oracle.Fraction(h, v))
        with self.subTest('one occurrence too many'):
            self.judged([(at, line(hits + 1, valid, absent))], {name + 'occurrences', name + 'fraction'})
        with self.subTest('one occurrence too few'):
            self.judged([(at, line(hits - 1, valid, absent))], {name + 'occurrences', name + 'fraction'})
        with self.subTest('unavailable replicate counted as valid'):
            self.judged([(at, line(hits, valid + 1, absent - 1))], {name + 'valid', name + 'unavailable', name + 'fraction'})
        with self.subTest('available replicate excluded'):
            self.judged([(at, line(hits, valid - 1, absent + 1))], {name + 'valid', name + 'unavailable', name + 'fraction'})
        with self.subTest('fraction alone, in its last bit'):
            mantissa, exponent = map(int, share.split('p'))
            changed = f'{mantissa - 1 if mantissa > 2**63 else mantissa + 1}p{exponent:+}'
            self.judged([(at, (tag, hits, valid, absent, changed))], {name + 'fraction'})
        with self.subTest('fraction of an empty denominator'):
            bad, fields = self.event_line(7, lambda h, v, a: v == 0)
            self.rejected(self.lines[:bad] + [' '.join([*fields[:4], '0p+0'])] + self.lines[bad + 1:])

    def test_former_ambiguous_region(self):
        """A wealth of exactly 1 may be printed just below 1; the count must follow the printed value."""
        name, one = 'RELATIVE_BELOW_ONE/0 ', number(oracle.Fraction(1))
        found = None
        for n, line in enumerate(self.lines):
            if line.startswith(('RUN', 'TWIN')):
                paths, freq, retained = [], 0, line.startswith('RUN')
            elif line.startswith('PATH') and line.split()[13] == one:
                paths.append(n)
            elif line.startswith('FREQ'):
                freq += 1
                hits, valid = map(int, line.split()[1:3])
                if freq == 6 and retained and paths and hits < valid:
                    found = n
                    break
        self.assertIsNotNone(found, 'the campaign has no replicate at exactly one')
        at, fields = found, self.lines[found].split()
        row = self.lines[paths[0]].split()
        moved = (paths[0], [*row[:13], BELOW_ONE, *row[14:]])
        hits, valid, absent = map(int, fields[1:4])
        counted = (at, (fields[0], hits + 1, valid, absent, number(oracle.Fraction(hits + 1, valid))))
        kinds = {name + 'occurrences', name + 'fraction'}
        with self.subTest('value just below one, not counted'):
            self.judged([moved], kinds)
        with self.subTest('value of one, counted'):
            self.judged([counted], kinds)
        with self.subTest('value just below one, counted'):
            lines = list(self.lines)
            for place, new in (moved, counted):
                lines[place] = ' '.join(map(str, new))
            record, = oracle_clean(*run_oracle(lines))
            self.assertEqual(record['disagreements'], oracle_clean(*run_oracle(self.lines))[0]['disagreements'] + 1)

    def test_retention_must_not_change_the_report(self):
        at = next(n for n, x in enumerate(self.lines) if x.startswith('TWIN'))
        while not self.lines[at].startswith('DIST'):
            at += 1
        fields = self.lines[at].split()
        value = next(k for k in range(5, len(fields)) if fields[k] not in ('NA', '0p+0'))
        mantissa, exponent = map(int, fields[value].split('p'))
        step = 1 if mantissa in (2**63, -2**63) or abs(mantissa) < 2**64 - 1 else -1
        fields[value] = f'{mantissa + step if mantissa > 0 else mantissa - step}p{exponent:+}'
        self.judged([(at, fields)], {'retention'})

    def test_unchecked_classifications_are_never_accepted(self):
        code, stdout = run_oracle(self.lines)
        for change in ((lambda d: d.update(verified_classifications=d['verified_classifications'] - 1)),
                       (lambda d: d.update(unchecked_classifications=1)),
                       (lambda d: d.pop('unchecked_classifications')),
                       (lambda d: d.update(classifications=0, verified_classifications=0))):
            head, *rest = stdout.split('\n')
            record = json.loads(head[len('ORACLE-RESULT '):])
            change(record)
            with self.assertRaises(NotDetected):
                oracle_clean(code, '\n'.join(['ORACLE-RESULT ' + json.dumps(record), *rest]))

    def test_process_failures_and_short_campaigns(self):
        for status in (1, 2, 139):
            with self.subTest(status):
                self.rejected(self.lines, {'status': status})
        self.rejected(self.lines, {'total': 100})

    def test_command_agrees_with_the_judge(self):
        wrong = edit(self.lines, 'ROW', 9, lambda x: str(int(x) + 1))
        for lines in (self.lines, wrong, self.lines[:-1]):
            self.assertEqual(run_command(lines), run_oracle(lines))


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
