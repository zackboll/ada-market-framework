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
    ASSERTION, NotDetected, assertion, identity_clean, identity_detection, oracle_clean, oracle_detection,
    supplemental_fields, supplemental_frequencies)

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


def summary(column, counted, values):
    """One DIST line computed exactly from the replicates as printed, so that it cannot contradict them."""
    if counted[3]:
        return ['DIST', *counted, *map(number, values)]
    known = sorted(oracle.native(oracle.Fraction(v)) for v in column if v is not None)
    n, mean = len(known), sum(known) / len(known)
    spread = oracle.root(sum((v - mean) ** 2 for v in known) / (n - 1)) if n > 1 else None

    def level(p):
        at = (n - 1) * p
        k = at.numerator // at.denominator
        return known[k] if at == k else known[k] + (at - k) * (known[k + 1] - known[k])
    out = [known[0], known[-1], mean, level(oracle.Fraction(1, 2)), spread]
    out += [level(oracle.Fraction(p, 10_000)) for p in identity.PERCENTILES]
    out += [None if v is None else level(oracle.Fraction(10_000 + sign * identity.CONFIDENCE, 20_000))
            for v, sign in zip(values[10:], (-1, 1))]
    return ['DIST', *counted, *map(number, out)]


def report(want, retain):
    historical, table, distributions = want['experiment']
    lines = [['HIST', *map(number, historical)]]
    lines += [['PATH', *map(number, row)] for row in table] if retain else []
    lines += [summary(column, *expected) for column, expected in zip(zip(*table), distributions)]
    for (k, op, _), bound in zip(oracle.EVENTS, oracle.NATIVE):
        known = [oracle.native(row[k]) for row in table if row[k] is not None]
        hits = sum(oracle.matching(op, v, bound) for v in known)
        lines.append(['FREQ', hits, len(known), len(table) - len(known),
                      number(oracle.Fraction(hits, len(known)) if known else None)])
    return lines


def predicted_supplement():
    """The supplemental fixtures' records in the program's own layout."""
    lines = []
    for fixture in oracle.SUPPLEMENTAL:
        want, retain = oracle.predict_supplemental(fixture), fixture[0]
        lines.append(['FIXTURE', want['source'], len(want['rows'])])
        for k, row in enumerate(want['rows']):
            lines.append(['ROW', *row[1:3], *(x for side in want['both'] for x in (
                *side[k], number(oracle.Fraction(side[k][1] - side[k][0], side[k][0]))))])
        lines += [['RUN', want['index'], want['id'](want['source'])], *report(want, retain)]
        if not retain:
            lines += [['TWIN', want['index'], want['id'](want['source'], True)], *report(want, True)]
        lines.append(['END'])
    return [' '.join(map(str, line)) for line in lines] + ['COMPLETE']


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
    oracle.sampling()                             # derived before anything is replaced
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


SUPPLEMENT = predicted_supplement()


def joined(lines):
    return ''.join(line + '\n' for line in lines)


def run_oracle(lines, supplement=SUPPLEMENT, status=0):
    """(exit status, standard output) of the judge on LINES from a program that exited cleanly."""
    out = StringIO()
    with redirect_stdout(out):
        code = oracle.judge(0, joined(lines), CASES, (status, joined(supplement)))
    return code, out.getvalue()


def run_command(lines, status=0, total=oracle.GENERATED):
    """The same through the oracle's command line and a stub program."""
    with tempfile.TemporaryDirectory() as directory:
        data, stub = Path(directory), Path(directory) / 'stub'
        (data / 'generated').write_text(joined(lines))
        (data / 'supplemental').write_text(joined(SUPPLEMENT))
        stub.write_text(f'#!/bin/sh\ncat > /dev/null\ncat {data}/$1\nexit {status}\n')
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


def reports(lines):
    """Every bootstrap report: kind, line numbers by tag, and the retained twin of an unretained one."""
    found = []
    for n, line in enumerate(lines):
        tag = line.split()[0]
        if tag in ('RUN', 'TWIN'):
            found.append({'kind': tag, 'PATH': [], 'DIST': [], 'FREQ': [], 'twin': None})
        elif tag in ('PATH', 'DIST', 'FREQ'):
            found[-1][tag].append(n)
    for one, other in zip(found, found[1:]):
        if other['kind'] == 'TWIN':
            one.update(kind='unretained', twin=other)
    return found


def shifted(text, sign):
    """A representable value one unit in the last place above or below a printed one."""
    exponent = int(text.split('p')[1]) if text != '0p+0' else -128
    return number(oracle.real(text) + sign * oracle.Fraction(2)**exponent)


#  DIST fields.
LOW, HIGH, MEDIAN, P0, P2, P50, P95, P100, LOWER, UPPER = 5, 6, 8, 10, 11, 12, 13, 14, 15, 16


def tied_low(f):
    return f[LOW] == f[P2] == f[LOWER] and oracle.real(f[LOW]) < oracle.real(f[MEDIAN])


def tied_high(f):
    return f[HIGH] == f[P95] == f[UPPER] and oracle.real(f[HIGH]) > oracle.real(f[MEDIAN])


#  Impossible quantiles: (which distributions, changed fields, reason). The tied ones move one
#  unit in the last place, far less than the numerical tolerance.
TIED = {
    'percentile above the lower bound': (tied_low, lambda f: {P2: shifted(f[P2], 1)}, 'order'),
    'upper bound below the percentile': (tied_high, lambda f: {UPPER: shifted(f[UPPER], -1)}, 'order'),
    'two minima': (tied_low, lambda f: {P0: shifted(f[P0], 1)}, 'contradiction'),
    'two medians': (tied_low, lambda f: {P50: shifted(f[P50], -1)}, 'contradiction'),
    'two maxima': (tied_high, lambda f: {P100: shifted(f[P100], -1)}, 'contradiction'),
    'equal low neighbors interpolated apart': (
        tied_low, lambda f: dict.fromkeys((P2, LOWER), shifted(f[P2], 1)), 'contradiction'),
    'equal high neighbors interpolated apart': (
        tied_high, lambda f: dict.fromkeys((P95, UPPER), shifted(f[UPPER], -1)), 'contradiction')}
DISTINCT = {
    'percentile and lower bound exchanged': (
        lambda f: oracle.real(f[P2]) < oracle.real(f[LOWER]), lambda f: {P2: f[LOWER], LOWER: f[P2]}, 'order'),
    'percentile and upper bound exchanged': (
        lambda f: oracle.real(f[P95]) < oracle.real(f[UPPER]), lambda f: {P95: f[UPPER], UPPER: f[P95]}, 'order')}


class EndToEnd(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.enterClassContext(unchanged_records_once())
        cls.lines = predicted()

    def rejected(self, lines, command=None, reason=None, **supplement):
        code, stdout = run_oracle(lines, **supplement) if command is None else run_command(lines, **command)
        self.assertEqual(code, oracle.INVALID_STATUS, stdout[:400])
        if reason:
            name = 'SUPPLEMENTAL-RESULT ' if supplement else 'ORACLE-RESULT '
            record, = [json.loads(x[len(name):]) for x in stdout.split('\n') if x.startswith(name)]
            self.assertEqual(record['first_error']['kind'], reason, record['first_error'])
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
        #  Possible values only: a replicate that no printed quantile interpolates, moved between its
        #  neighbors, and a missing historical value of a scenario, which has no interval that would
        #  contradict it.
        inner, halfway = self.unprinted_replicate()
        scenario = next(n for n, line in enumerate(self.lines) if line.startswith('HIST') and
                        len(next(x for x in self.lines[n:] if x.startswith('DIST')).split()) == 15)
        changes = {'endpoint equity': ('exact', edit(self.lines, 'ROW', 9, bump)),
                   'source identity': ('digest', edit(self.lines, 'ACTIVE', 5, lambda _: 'c' * 64)),
                   'index identity': ('digest', edit(self.lines, 'RUN', 1, lambda _: 'c' * 64)),
                   'historical return': ('ratio', edit(self.lines, 'HIST', 2, lambda _: near('0.123'))),
                   'replicate metric': ('ratio', self.changed((inner, 1, halfway))),
                   'availability': ('exact', self.changed((scenario, 1, 'NA')))}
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

    def unprinted_replicate(self):
        """A retained wealth that no quantile uses, and a value halfway to the next larger one."""
        for report in reports(self.lines):
            rows = sorted((oracle.real(self.lines[n].split()[1]), n) for n in report['PATH'])
            used = {at + k for rank in (*oracle.RANKS, oracle.GRID // 2) for k in (0, 1)
                    for at in [(len(rows) - 1) * rank // oracle.GRID]}
            for k in range(1, len(rows) - 1):
                if k not in used and rows[k + 1][0] - rows[k][0] > oracle.Fraction(1, 1000):
                    return rows[k][1], number((rows[k][0] + rows[k + 1][0]) / 2)
        raise AssertionError('every replicate is printed')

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

    def experiment_at(self, tag, wanted=lambda paths: True):
        """(PATH, DIST, FREQ) line numbers of the first TAG report with retained replicates that WANTED accepts."""
        for n, line in enumerate(self.lines):
            if line.startswith(tag) and self.lines[n + 2].startswith('PATH'):
                at, found = n + 2, []
                for kind in ('PATH', 'DIST', 'FREQ'):
                    start = at
                    while self.lines[at].startswith(kind):
                        at += 1
                    found.append(range(start, at))
                if wanted([self.lines[k].split() for k in found[0]]):
                    return found
        raise AssertionError(tag)

    def changed(self, *edits):
        """The prediction with (line, field, text) replaced."""
        lines = list(self.lines)
        for at, field, new in edits:
            fields = lines[at].split()
            self.assertNotEqual(fields[field], new)
            fields[field] = new
            lines[at] = ' '.join(fields)
        return lines

    def test_impossible_distributions(self):
        """Distribution evidence that contradicts its domain, its order or its replicates is invalid."""
        flat = lambda paths: len(paths) == 8 and all(p[9] == '0p+0' for p in paths)
        _, dist, _ = self.experiment_at('RUN', flat)
        ruin, tiny = dist[8], '9223372036854775808p-123'
        varied = lambda paths: len({p[1] for p in paths}) > 2 and '0p+0' not in {p[1] for p in paths}
        paths, wide, freq = self.experiment_at('RUN', varied)
        twin_paths, twin, _ = self.experiment_at('TWIN', varied)
        plain = twin_paths[0] - 2 - len(oracle.EVENTS) - len(oracle.STATISTICS)
        self.assertTrue(self.lines[plain].startswith('DIST') and self.lines[plain - 1].startswith('HIST'))
        wealth = self.lines[wide[0]].split()
        other = near('0.5')

        def nudge(text, step=1):
            mantissa, exponent = map(int, text.split('p'))
            return f'{mantissa + step}p{exponent:+}'
        cases = {
            #  The reviewer's reproduction: a ruin maximum of -2**-60 above a minimum of 0.
            'ruin maximum below zero': ('domain', self.changed((ruin, 6, '-' + tiny))),
            'ruin maximum just above its replicates': ('contradiction', self.changed((ruin, 6, tiny))),
            'ruin minimum below zero': ('domain', self.changed((ruin, 5, '-' + tiny))),
            'ruin median below its minimum': ('domain', self.changed((ruin, 8, '-' + tiny))),
            'ruin percentile above its maximum': ('order', self.changed((ruin, 14, tiny))),
            'dispersion of equal values': ('order', self.changed((ruin, 9, tiny))),
            'drawdown maximum above one': ('domain', self.changed((wide[6], 6, f'{2**63 + 1}p-63'))),
            'minimum above maximum': ('order', self.changed((wide[0], 5, wealth[6]), (wide[0], 6, wealth[5]))),
            'minimum one unit away': ('contradiction', self.changed((wide[0], 5, nudge(wealth[5], -1)))),
            'maximum one unit away': ('contradiction', self.changed((wide[0], 6, nudge(wealth[6])))),
            'twin extremum one unit away': ('contradiction', self.changed(
                (twin[0], 6, nudge(self.lines[twin[0]].split()[6])))),
            'extremum that only the twin refutes': ('contradiction', self.changed(
                (plain, 6, nudge(self.lines[plain].split()[6])))),
            'percentiles out of order': ('order', self.changed((wide[0], 11, wealth[13]), (wide[0], 13, wealth[11]))),
            'interval reversed': ('order', self.changed((wide[0], 15, wealth[16]), (wide[0], 16, wealth[15]))),
            'ruin without zero wealth': ('contradiction', self.changed((paths[0], 9, f'{2**63}p-63'))),
            'current above maximum drawdown': (
                'contradiction', self.changed((paths[0], 7, '0p+0'), (paths[0], 8, other))),
        }
        at, fields = freq[0], self.lines[freq[0]].split()
        hits = int(fields[1]) + (1 if int(fields[1]) < int(fields[2]) else -1)
        genuine = ' '.join([fields[0], str(hits), *fields[2:4], number(oracle.Fraction(hits, int(fields[2])))])
        self.assertEqual(run_oracle([*self.lines[:at], genuine, *self.lines[at + 1:]])[0], 3)
        for name, (reason, bad) in cases.items():
            with self.subTest(name):
                self.rejected(bad, reason=reason)
            with self.subTest('beside a genuine event discrepancy: ' + name):
                self.rejected([*bad[:at], genuine, *bad[at + 1:]], reason=reason)
        lines = self.changed((ruin, 2, str(int(self.lines[ruin].split()[2]) - 1)), (ruin, 3, '1'))
        with self.subTest('coverage that the replicates refute'):
            self.rejected(lines, reason='contradiction')

    def genuine_event(self, lines, report):
        """LINES with one occurrence more or fewer of the first event of REPORT and its twin."""
        lines = list(lines)
        for one in (report, report['twin']):
            if one is not None:
                at = one['FREQ'][0]
                tag, hits, valid, absent, _ = lines[at].split()
                hits = int(hits) + (1 if int(hits) < int(valid) else -1)
                lines[at] = ' '.join([tag, str(hits), valid, absent, number(oracle.Fraction(hits, int(valid)))])
        return lines

    def test_crossed_quantiles(self):
        """Quantiles of one sample that do not follow their ranks are invalid, however close they are."""
        kinds = frozenset({'NEGATIVE_RETURN/0 occurrences', 'NEGATIVE_RETURN/0 fraction'})
        for place, source, cases in (('campaign', self.lines, {**TIED, **DISTINCT}), ('supplement', SUPPLEMENT, TIED)):
            def run(lines):
                return run_oracle(lines) if place == 'campaign' else run_oracle(self.lines, lines)
            found = reports(source)
            #  The retained twin of an unretained report is judged as evidence of its own.
            for kind in ('RUN', 'unretained', 'TWIN'):
                for name, (wanted, change, reason) in cases.items():
                    report, at, fields = next(
                        (r, n, f) for r in found if r['kind'] == kind and len(r['DIST']) == len(oracle.STATISTICS)
                        for n in r['DIST'] for f in [source[n].split()] if len(f) == 17 and 'NA' not in f and wanted(f))
                    new = change(fields)
                    if name in TIED:
                        for field, value in new.items():
                            self.assertLess(abs(oracle.real(value) - oracle.real(fields[field])),
                                            oracle.Fraction(oracle.TOLERANCE))
                    bad = list(source)
                    bad[at] = ' '.join(new.get(k, old) for k, old in enumerate(fields))
                    owner = next((r for r in found if r['twin'] is report), report)
                    with self.subTest(f'{place} {kind}: {name}'):
                        supplement = {} if place == 'campaign' else {'supplement': bad}
                        self.rejected(bad if place == 'campaign' else self.lines, reason=reason, **supplement)
                    with self.subTest(f'{place} {kind}, beside a genuine event discrepancy: {name}'):
                        code, stdout = run(self.genuine_event(bad, owner))
                        self.assertEqual(code, oracle.INVALID_STATUS)
                        for judge in (oracle_clean, lambda *a: oracle_detection(*a, kinds)):
                            with self.assertRaises(NotDetected):
                                judge(code, stdout)
                #  The event discrepancy alone stays detectable.
                with self.subTest(f'{place} {kind}: genuine event discrepancy alone'):
                    code, stdout = run(self.genuine_event(source, owner))
                    self.assertEqual(code, 3)
                    oracle_detection(code, stdout, kinds)

    def test_quantiles_without_intervals(self):
        """Ties, missing intervals and insufficient coverage are legitimate; the other quantiles are still ordered."""
        rows = [(n, self.lines[n].split()) for r in reports(self.lines) for n in r['DIST']]
        #  All of these are in the prediction, which must be certified as it is.
        self.assertTrue(any(f[4] == '1' and f[2] != '0' for _, f in rows), 'insufficient coverage')
        self.assertTrue(any(len(f) == 17 and f[LOW] == f[HIGH] == f[P2] == f[LOWER] == f[UPPER] != 'NA' for _, f in rows))
        self.assertEqual(run_oracle(self.lines)[0], 0)
        def ordered(name, lines, report, at):
            f = lines[at].split()
            for label, new, reason in (
                    ('exchanged', {P2: f[P95], P95: f[P2]}, 'order'),
                    ('two medians', {P50: shifted(f[P50], 1 if f[P50] != f[HIGH] else -1)}, 'contradiction')):
                bad = list(lines)
                bad[at] = ' '.join(new.get(k, old) for k, old in enumerate(f))
                with self.subTest(f'{name}: {label}'):
                    self.rejected(bad, reason=reason)
                    self.rejected(self.genuine_event(bad, report), reason=reason)

        def spread(f):
            return f[LOW] != 'NA' and oracle.real(f[P2]) < oracle.real(f[P95])
        retained = [r for r in reports(self.lines) if r['kind'] == 'RUN']
        report, at = next((r, n) for r in retained for n in r['DIST']
                          for f in [self.lines[n].split()] if len(f) == 15 and spread(f))
        ordered('scenario', self.lines, report, at)
        #  Where the campaign has replicates of a statistic whose historical value is missing, the
        #  horizon is a scenario or coverage is insufficient. A full-horizon record with quantiles and
        #  neither bound is possible all the same, so here it is an availability discrepancy.
        report, at = next((r, r['DIST'][0]) for r in retained
                          for f in [self.lines[r['DIST'][0]].split()] if len(f) == 17 and spread(f))
        lines = self.changed((report['PATH'][0] - 1, 1, 'NA'), (at, LOWER, 'NA'), (at, UPPER, 'NA'))
        code, stdout = run_oracle(lines)
        self.assertEqual(code, 3, stdout[:400])
        oracle_detection(code, stdout, frozenset({'exact'}))
        ordered('historical value missing', lines, report, at)
        #  One bound without the other is no interval.
        at = next(n for n, f in rows if len(f) == 17 and f[LOWER] != 'NA')
        self.rejected(self.changed((at, LOWER, 'NA')), reason='domain')

    def test_possible_quantile_is_a_discrepancy(self):
        """A wrong percentile between its own replicates, in order, is judged by accuracy alone."""
        small = oracle.Fraction(1, 10**6)
        at, f = next((n, f) for r in reports(self.lines) if r['kind'] == 'RUN' for n in r['DIST'][:1]
                     for f in [self.lines[n].split()] if len(f) == 17 and f[LOWER] != 'NA' and
                     oracle.real(f[P2]) - oracle.real(f[LOW]) > 2 * small)
        lines = self.changed((at, P2, number(oracle.real(f[P2]) - small)))
        code, stdout = run_oracle(lines)
        self.assertEqual(code, 3, stdout[:400])
        oracle_detection(code, stdout, frozenset({'ratio'}))

    def test_ranks_follow_the_configuration(self):
        self.assertEqual(oracle.RANKS, [0, 500, 10_000, 19_000, 20_000, 501, 19_499])
        for p, rank in zip(identity.PERCENTILES, oracle.RANKS):
            self.assertEqual(oracle.Fraction(rank, oracle.GRID), oracle.Fraction(p, 10_000))

    def test_supplemental_event_fields(self):
        """The fields compared follow from the fixtures; a changed availability changes them as it must."""
        frequencies = supplemental_frequencies()
        self.assertEqual(sum(printed for printed, _ in frequencies.values()), 90)
        self.assertEqual({name: n for name, n in frequencies.items() if n != (9, 9)}, {'NEGATIVE_ALPHA/0': (9, 0)})

        def judged(event, new, kinds, fields):
            lines, count = list(SUPPLEMENT), 0
            for report in reports(SUPPLEMENT):
                lines[report['FREQ'][event]], count = new, count + 1
            self.assertEqual(count, 9)
            code, stdout = run_oracle(self.lines, lines)
            self.assertEqual(code, 3)
            oracle_detection(code, stdout, kinds, kinds)
            name = 'SUPPLEMENTAL-RESULT '
            record = json.loads(next(x for x in stdout.split('\n') if x.startswith(name))[len(name):])
            self.assertEqual(record['event_fields'], fields)
            for wrong in (fields - 1, fields + 1, 0, None):
                bad = stdout.replace(name + json.dumps(record, sort_keys=True),
                                     name + json.dumps({**record, 'event_fields': wrong}, sort_keys=True))
                self.assertNotEqual(bad, stdout)
                with self.subTest(event=event, wrong=wrong), self.assertRaises(NotDetected):
                    oracle_detection(code, bad, kinds, kinds)
        moved = 'valid', 'unavailable', 'availability'
        #  Unavailable alphas counted as valid: a fraction without a denominator to compare it with.
        judged(7, 'FREQ 0 16 0 0p+0', frozenset(f'NEGATIVE_ALPHA/0 {field}' for field in moved), 441)
        #  Available drawdowns counted as unavailable: nine fractions fewer.
        judged(2, 'FREQ 0 0 16 NA', frozenset(f'DRAWDOWN_ABOVE/1700 {field}' for field in moved), 432)
        #  A replicate whose availability is wrong can add a denominator, but only for alpha.
        supplemental_fields({'event_fields': 443}, {'exact': 1})
        for fields, kinds in ((444, {'exact': 1}), (440, {'exact': 1}), (451, {'exact': 1000}), (441, {'exact': -1}),
                              (441, {'RUINED/0 valid': 1}), (441, {'RUINED/0 occurrences': 10}),
                              (440, {'RUINED/0 availability': 1}), (441, {'NEGATIVE_ALPHA/0 fraction': 1})):
            with self.subTest(fields=fields, kinds=kinds), self.assertRaises(NotDetected):
                supplemental_fields({'event_fields': fields}, kinds)

    def test_representable_values(self):
        """Only spellings of values that Performance.Ratio can hold are evidence."""
        top, normal, half = 2**64 - 1, 2**63, oracle.Fraction(1, 2)
        for text, value in ((f'{top}p+16320', top * oracle.Fraction(2)**16320),
                            (f'{normal}p-16445', oracle.Fraction(2)**-16382),
                            (f'{normal}p-16446', oracle.Fraction(2)**-16383),
                            (f'{top - 1}p-16446', (2**63 - 1) * oracle.Fraction(2)**-16445),
                            (f'{normal}p-16508', oracle.Fraction(2)**-16445),
                            (f'-{normal}p-16508', -oracle.Fraction(2)**-16445), ('0p+0', 0)):
            with self.subTest(text):
                self.assertEqual(oracle.real(text), value)
                self.assertEqual(number(value), text)
        for text, kind in ((f'{normal}p+16321', 'unrepresentable'), (f'{normal}p-16509', 'unrepresentable'),
                           (f'{top}p-16446', 'unrepresentable'), (f'{normal + 1}p-16508', 'unrepresentable'),
                           (f'{2**64}p-64', 'malformed'), (f'{normal - 1}p-64', 'malformed'), ('0p+1', 'malformed'),
                           ('-0p+0', 'malformed'), (f'0{normal}p-63', 'malformed'), (f'{normal}p-063', 'malformed'),
                           (f'{normal}p63', 'malformed')):
            with self.subTest(text), self.assertRaises(oracle.Invalid) as caught:
                oracle.real(text)
            self.assertEqual(caught.exception.args[0], kind)
        #  Rounding at the bottom of the range: ties to even, then zero.
        self.assertEqual(oracle.parts(oracle.Fraction(2)**-16445 * half), (0, 0))
        self.assertEqual(number(oracle.Fraction(2)**-16445 * 3 * half), f'{normal}p-16507')
        self.rejected(edit(self.lines, 'PATH', 13, lambda _: f'{normal + 1}p-16508', 40), reason='unrepresentable')

    def test_supplemental_region(self):
        """The region just below one is reached and counted without any help from case 701."""
        code, stdout = run_oracle(self.lines)
        record = oracle_clean(code, stdout)[0]
        self.assertEqual(record['executions'], 1326)
        values = [oracle.parts(row[12]) for fixture in oracle.SUPPLEMENTAL
                  for row in oracle.predict_supplemental(fixture)['experiment'][1]]
        #  With and without retention: all 16 one-session paths, and the 5 of 16 two-session
        #  paths that draw the loss once.
        self.assertEqual(values.count((2**64 - 8, -64)), 2 * (16 + 5))
        #  The near-one fault: values in the region are no longer counted.
        lines, freq, hits = list(SUPPLEMENT), 0, 0
        for n, line in enumerate(lines):
            freq = freq + 1 if line.startswith('FREQ') else 0
            fields = line.split()
            if freq == 6 and fields[1] != '0':
                lines[n], hits = ' '.join(['FREQ', '0', *fields[2:4], '0p+0']), hits + 1
        self.assertEqual(hits, 6)
        kinds = {'RELATIVE_BELOW_ONE/0 occurrences', 'RELATIVE_BELOW_ONE/0 fraction'}
        #  The campaign itself is clean here, as if case 701 had rounded to exactly one.
        code, stdout = run_oracle(self.lines, lines)
        self.assertEqual(code, 3)
        self.assertIn('supplemental {', oracle_detection(code, stdout, frozenset(kinds), kinds))
        for wrong in ((frozenset(kinds), set()), (frozenset(['ratio']),), ('ratio',), ('exact',)):
            with self.assertRaises(NotDetected):
                oracle_detection(code, stdout, *wrong)
        with self.assertRaises(NotDetected):
            oracle_clean(code, stdout)
        path = next(n for n, x in enumerate(lines) if x.startswith('PATH'))
        moved = lines[path].split()
        moved[13] = f'{2**63}p-63'
        bad = {'missing end': lines[:-1], 'surplus': [*lines, 'COMPLETE'], 'empty': [],
               'region not reached': [*lines[:path], ' '.join(moved), *lines[path + 1:]],
               'truncated': lines[:len(lines) // 2], 'nonfinite': edit(lines, 'PATH', 13, lambda _: '+Inf*******')}
        for name, broken in bad.items():
            with self.subTest(name):
                self.rejected(self.lines, supplement=broken)
        self.rejected(self.lines, supplement=SUPPLEMENT, status=1)
        #  Invalid evidence here also withdraws credit from a genuine campaign discrepancy.
        self.rejected(edit(self.lines, 'ROW', 9, lambda x: str(int(x) + 1)), supplement=lines[:-1])

    def test_former_ambiguous_region(self):
        """A wealth of exactly 1 may be printed just below 1; the count must follow the printed value."""
        name, one = 'RELATIVE_BELOW_ONE/0 ', number(oracle.Fraction(1))
        found = None
        for n, line in enumerate(self.lines):
            if line.startswith(('RUN', 'TWIN')):
                paths, freq, retained, dist = [], 0, line.startswith('RUN'), 0
            elif line.startswith('PATH') and line.split()[13] == one:
                paths.append(n)
            elif line.startswith('DIST'):
                #  Moving one of several ones, above the minimum, leaves the extrema true.
                dist += 1
                if dist == 13 and (len(paths) < 2 or oracle.real(line.split()[5]) >= 1):
                    retained = False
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
        #  The mean, in its last bit: a possible value, unlike a changed extremum.
        at = self.experiment_at('TWIN', lambda rows: len({row[1] for row in rows}) > 2)[1][0]
        fields, value = self.lines[at].split(), 7
        mantissa, exponent = map(int, fields[value].split('p'))
        step = 1 if mantissa in (2**63, -2**63) or abs(mantissa) < 2**64 - 1 else -1
        fields[value] = f'{mantissa + step if mantissa > 0 else mantissa - step}p{exponent:+}'
        self.judged([(at, fields)], {'retention'})

    def test_summaries_must_match_the_sampling(self):
        """A summary is accepted only with exactly the counts the admitted plans require."""
        clean = run_oracle(self.lines)
        at, (tag, hits, valid, absent, share) = self.event_line(7, lambda h, v, a: 0 < h < v and a > 0)
        wrong = list(self.lines)
        wrong[at] = ' '.join([tag, str(int(hits) - 1), valid, absent, number(oracle.Fraction(int(hits) - 1, int(valid)))])
        genuine = run_oracle(wrong)
        kinds = frozenset({'NEGATIVE_ALPHA/0 occurrences', 'NEGATIVE_ALPHA/0 fraction'})
        oracle_clean(*clean)
        oracle_detection(*genuine, kinds)

        def altered(run, name, change):
            lines = run[1].split('\n')
            n = next(k for k, x in enumerate(lines) if x.startswith(name))
            record = json.loads(lines[n][len(name):])
            change(record)
            return run[0], '\n'.join([*lines[:n], name + json.dumps(record), *lines[n + 1:]])
        both = 'classifications', 'verified_classifications'
        changes = {'one classification': lambda d: d.update(dict.fromkeys(both, 1)),
                   'no classification': lambda d: d.update(dict.fromkeys(both, 0)),
                   'one replicate fewer': lambda d: d.update({k: d[k] - len(oracle.EVENTS) for k in both}),
                   'consistent but smaller': lambda d: d.update({
                       **{k: d[k] - len(oracle.EVENTS) for k in both}, 'replicates': d['replicates'] - 1,
                       'replicates compared': d['replicates compared'] - 1}),
                   'unverified': lambda d: d.update(verified_classifications=d['verified_classifications'] - 1),
                   'unchecked': lambda d: d.update(unchecked_classifications=1),
                   'unchecked missing': lambda d: d.pop('unchecked_classifications'),
                   'boolean count': lambda d: d.update(unchecked_classifications=False),
                   'replicates not compared': lambda d: d.update({'replicates compared': 1}),
                   'too many borderline': lambda d: d.update(borderline_classifications=d['classifications'] + 1),
                   'negative disagreements': lambda d: d.update(disagreements=-1)}
        campaign = {'one bootstrap fewer': lambda d: d.update(bootstraps=d['bootstraps'] - 1),
                    'one twin fewer': lambda d: d.update(twins=d['twins'] - 1),
                    'one capture fewer': lambda d: d.update(captures=d['captures'] - 1),
                    'event fields missing': lambda d: d.update(event_fields=1)}
        self.assertEqual(json.loads(next(x for x in clean[1].split('\n') if x.startswith('SUPPLEMENTAL-RESULT '))
                                    .split(' ', 1)[1])['event_fields'], 441)
        apart = {'event fields absent': lambda d: d.pop('event_fields'),
                 **{f'event fields {value!r}': lambda d, value=value: d.update(event_fields=value)
                    for value in (0, -1, -441, 1, 440, 442, 450, True, False, None, 441.0, '441', [441])},
                 'fixture missing': lambda d: d.update(validated=d['validated'] - 1),
                 'region not reached': lambda d: d.update(near_one=0),
                 'evidence error': lambda d: d.update(evidence_errors=1),
                 'mismatch without kinds': lambda d: d.update(mismatches=1, status='mismatch')}
        for name, group in (('ORACLE-RESULT ', {**changes, **campaign}), ('SUPPLEMENTAL-RESULT ', {**changes, **apart})):
            for label, change in group.items():
                with self.subTest(name + label):
                    with self.assertRaises(NotDetected):
                        oracle_clean(*altered(clean, name, change))
                    with self.assertRaises(NotDetected):
                        oracle_detection(*altered(genuine, name, change), kinds)
        for run in (clean, genuine):
            lines = [x for x in run[1].split('\n') if not x.startswith('SUPPLEMENTAL')]
            with self.subTest('no supplemental record'), self.assertRaises(NotDetected):
                oracle_clean(run[0], '\n'.join(lines))
            with self.assertRaises(NotDetected):
                oracle_detection(run[0], '\n'.join(lines), kinds)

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
