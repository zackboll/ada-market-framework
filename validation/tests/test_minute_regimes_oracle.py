# SPDX-License-Identifier: Apache-2.0
"""Adversarial evidence, both alone and beside a true identity difference."""
import json
import subprocess
import unittest
from unittest.mock import patch
from fractions import Fraction as F
import minute_regimes_oracle as oracle
import mutate_minute_regimes as mutate

ONE, TINY = '9223372036854775808p-63', '9223372036854775808p-123'
# 2**-350, and the least magnitude that the decoder accepts.
RESIDUE, LEAST = '9223372036854775808p-413', '9223372036854775808p-640'
# A volatility reading 5e-16 too large, over 252 periods.
WIDE = '16089125464937546488p-63'


def text(rows):
    return ''.join(json.dumps(row)+'\n' for row in rows)


def encode(x):
    if isinstance(x, list):
        return list(map(encode, x))
    if isinstance(x, (oracle.F, oracle.Decimal)):
        if not x:
            return '0p+0'
        y = oracle.F(x)
        e = abs(y.numerator).bit_length() - y.denominator.bit_length() - 63
        if abs(y) < oracle.F(2)**(e+63):
            e -= 1
        return f'{round(y / oracle.F(2)**e)}p{e:+d}'
    return x


def measured(trials):
    # Clean precision output, with the residue that each engine's truncation
    # leaves on a mean of exactly zero.
    rows = []
    for _, shares, a, b in trials:
        x, y = [[oracle.notional(v, shares) for v in path] for path in (a, b)]
        y = [x[0]-y[0]+v for v in y]
        u, v = [[F(q-p, p) if p else None for p, q in zip(w, w[1:])] for w in (x, y)]
        both = [(p, q) for p, q in zip(u, v) if None not in (p, q)]
        defined, active = [p for p in u if p is not None], [p-q for p, q in both]
        engine = []
        for xs, places in [(u, 108), (v, 108), (active if len(both) == len(u) else [None], 168)]:
            stats = oracle.distribution(xs) if None not in xs else ['NA']*8
            if stats[4] == 0:
                stats[4] = F(sum(int(r*10**places) for r in xs), len(xs)*10**places)
            engine += [stats[4], stats[7]]
        rows.append(encode([[p, q] for p, q in zip(x, y)] + [oracle.distribution(xs) for xs in (
            defined, defined, [p for p, _ in both], [q for _, q in both], active)] + [engine]))
    return rows


class Controls(unittest.TestCase):
    def setUp(self):
        self.cases = [next(oracle.cases())]
        self.rows = [(tag, encode(r)) for tag, r in oracle.expected(1, self.cases[0], ['c'*64]*5)]

    def text(self):
        return ''.join(json.dumps(row)+'\n' for _, row in self.rows)

    def test_types(self):
        for line in ['{"x":1,"x":2}', '[{}]', '[1.5]', '[NaN]', '[Infinity]', '['+'9'*5000+']']:
            with self.assertRaises(ValueError):
                oracle.decode(line)
        for token in ['1p+0', '1p-99999', '9223372036854775808p+999', True, 1, 'nan', '00p+0']:
            with self.assertRaises(ValueError):
                oracle.binary(token)

    def test_complete(self):
        self.assertFalse(oracle.validate(self.text(), self.cases)[0])
        for altered in [False, True]:
            if altered:
                self.rows[0][1][3] = 'a'*64
                self.assertEqual(len(oracle.validate(self.text(), self.cases)[0]), 1)
            for tag, field, bad in [('report', 4, -1), ('clock', 0, True), ('decision', 7, 'OTHER'),
                                    ('coverage', 7, 100), ('bucket', 12, [0]*8), ('assignment', 1, 0),
                                    ('episode', 3, -1), ('episode', 5, 10**35), ('report', 0, {}),
                                    ('bucket', 0, 99), ('coverage', 5, '0p-4')]:
                row = next(x for name, x in self.rows if name == tag)
                old, row[field] = row[field], bad
                with self.assertRaises(ValueError, msg=tag):
                    oracle.validate(self.text(), self.cases)
                row[field] = old
            for data in [self.text()[:-2], self.text()+'[]\n', self.text()+'Traceback\n', '[]\n']:
                with self.assertRaises(ValueError):
                    oracle.validate(data, self.cases)

    def rejected(self, change, name):
        # Alone, and beside a genuine digest discrepancy that must not be credited.
        for digest in (None, 'a'*64):
            rows = json.loads(json.dumps([row for _, row in self.rows]))
            if digest:
                rows[0][3] = digest
            change(rows)
            with self.assertRaises(ValueError, msg=(name, digest)):
                oracle.validate(text(rows), self.cases)

    def find(self, tag, test):
        return next(i for i, (name, row) in enumerate(self.rows) if name == tag and test(row))

    def test_impossible_evidence(self):
        gain = self.find('assignment', lambda r: r[3][1] > r[3][0])
        loss = self.find('assignment', lambda r: r[3][1] < r[3][0])
        absent = self.find('coverage', lambda r: not r[0])
        present = self.find('coverage', lambda r: r[0])
        flat = self.find('bucket', lambda r: r[12][0] == r[12][3] == 1)
        many = self.find('bucket', lambda r: r[12][0] > 1 and r[12][7] != '0p+0')
        empty = self.find('bucket', lambda r: not r[12][0])
        deep = self.find('episode', lambda r: True)
        still = self.find('decision', lambda r: r[3][1] == '0p+0')
        ready = self.find('decision', lambda r: r[4][0] == 'READY')
        moving = self.find('decision', lambda r: r[5] in ('RISING', 'FALLING'))
        self.assertEqual((still, absent, flat), (2, 9, 29))
        self.assertEqual(self.rows[17][1][3][:2], [101*10**8]*2)
        half, minus = '9223372036854775808p-64', '-'+ONE
        for path, values in [
                ((17, 3, 2), [TINY, '-'+TINY, ONE, minus, 'NA']),      # unchanged equity
                ((gain, 3, 2), ['0p+0', minus, '-'+TINY, 'NA']), ((loss, 3, 2), ['0p+0', ONE, TINY, minus]),
                ((absent, 5), [TINY, ONE, 'NA']), ((absent, 6), ['0p+0', ONE]),
                ((present, 5), ['0p+0', minus, 'NA']), ((present, 6), [minus, '0p+0', 'NA', TINY]),
                *(((flat, 12, i), [TINY, '-'+TINY, ONE, 'NA']) for i in (4, 5, 6)), ((flat, 12, 7), ['0p+0', TINY]),
                *(((empty, 12, i), ['0p+0', ONE]) for i in (4, 5, 6, 7)),
                ((many, 12, 4), [ONE, minus, 'NA']), ((many, 12, 5), ['0p+0', ONE]), ((many, 12, 6), [minus, ONE]),
                ((many, 12, 7), ['0p+0', minus, ONE, 'NA']),
                *(((many, 12, i), [99, True, -1]) for i in range(4)),
                ((deep, 4), [ONE, '0p+0', minus, half, 'NA']), ((deep, 3), [1, 0]), ((deep, 0, 4), [1]),
                ((still, 3, 1), [TINY, '-'+TINY, ONE, 'NA']), ((moving, 3, 1), ['0p+0', TINY, '-'+TINY]),
                ((ready, 4, 1), ['0p+0', minus, TINY, 'NA'])]:
            for value in values:
                def change(rows):
                    at = rows
                    for step in path[:-1]:
                        at = at[step]
                    self.assertNotEqual((type(at[path[-1]]), at[path[-1]]), (type(value), value))
                    at[path[-1]] = value
                self.rejected(change, (path, value))

    def test_rounding_and_plausible_errors(self):
        # One unit in the last place is legitimate machine rounding. A wrong
        # but possible mean or deviation is a discrepancy, not bad evidence.
        many = self.find('bucket', lambda r: r[12][0] > 1 and r[12][4] not in ('0p+0', r[12][5]))
        for field, scale, count in [(4, None, 0), (7, None, 0), (4, F(1, 10**6), 1), (7, F(1, 10**6), 1)]:
            rows = json.loads(json.dumps([row for _, row in self.rows]))
            token = rows[many][12][field]
            m, e = token.split('p')
            rows[many][12][field] = f'{int(m)+1}p{e}' if scale is None else encode(oracle.binary(token)*(1+scale))
            errors, _ = oracle.validate(text(rows), self.cases)
            self.assertEqual([x[2] for x in errors], [f'bucket/12/{field}']*count)

    def test_precision_judge(self):
        # The defects of the replaced recurrence are discrepancies at any size.
        trials = [t for t in oracle.precision_cases() if t[0] in ('cancelled active mean', 'lost dispersion')]
        rows = []
        for _, _, a, b in trials:
            y = [a[0]-b[0]+v for v in b]
            u, v = [[F(q-p, p) for p, q in zip(w, w[1:])] for w in (a, y)]
            w = [p-q for p, q in zip(u, v)]
            stats = [oracle.distribution(x) for x in (u, u, u, v, w)]
            rows.append([[p, q] for p, q in zip(a, y)] + encode(stats) + [encode([stats[n][k] for n in (0, 3, 4) for k in (4, 7)])])
        self.assertFalse(oracle.check_precision(text(rows), trials)[0])
        for row, at, field in [(0, 8, 4), (1, 3, 7), (1, 7, 7)]:
            wrong = json.loads(json.dumps(rows))
            wrong[row][at][field] = '0p+0'
            errors, _ = oracle.check_precision(text(wrong), trials)
            self.assertEqual([e[2] for e in errors], [f'precision/{at-len(trials[row][2])}/{field}'])
        with self.assertRaises(ValueError):
            oracle.check_precision(text(rows[:1]), trials)

    def engine(self, rows, trials, row, at, value):
        # Every path is judged alone, so judge only the altered one.
        wrong = json.loads(json.dumps(rows[row]))
        self.assertNotEqual(wrong[-1][at], value)
        wrong[-1][at] = value
        return [e[2] for e in oracle.check_precision(text([wrong]), [trials[row]])[0]]

    def test_engine_deviation(self):
        # No residue is excused on a deviation or tracking error.
        trials = list(oracle.precision_cases())
        rows = measured(trials)
        self.assertFalse(oracle.check_precision(text(rows), trials)[0])
        self.assertEqual((trials[6][0], rows[6][-1][1::2]), ('constant', ['0p+0']*3))
        constant = varied = 0
        for row, at in [(row, at) for row in range(len(rows)) for at in (1, 3, 5)]:
            token = rows[row][-1][at]
            if token == '0p+0':
                constant += 1
                for value in (RESIDUE, '-'+RESIDUE, LEAST, '-'+LEAST, ONE, '-'+ONE):
                    with self.assertRaises(ValueError, msg=(row, at, value)):
                        self.engine(rows, trials, row, at, value)
            elif token != 'NA':
                varied += 1
                with self.assertRaises(ValueError, msg=(row, at)):
                    self.engine(rows, trials, row, at, '-'+token)
                # Lost or slightly wrong dispersion is a wrong result. A larger
                # error is infeasible where two returns fix the deviation.
                for value in ('0p+0', encode(oracle.binary(token)*(1+F(3, 10**16)))):
                    self.assertEqual(self.engine(rows, trials, row, at, value), [f'engine/{at//2}/7'])
        self.assertGreater(constant, 3)
        self.assertGreater(varied, 200)

    def test_engine_mean_residue(self):
        # 1/3 + 1/6 - 1/2 truncates to one negative unit in the last place;
        # 1/2 + 0 - 1/2 truncates to nothing.
        thirds, flat = [18, 24, 28, 14], [7]*4
        trials = [('strategy', oracle.UNIT, thirds, flat), ('benchmark', oracle.UNIT, flat, thirds),
                  ('exact', oracle.UNIT, [2, 3, 6, 3, 3, 6, 3], [2]*7)]
        rows = measured(trials)
        self.assertFalse(oracle.check_precision(text(rows), trials)[0])
        unit = {n: encode(F(-1, 3*10**n)) for n in (108, 168)}
        self.assertEqual([rows[0][-1][k] for k in (0, 2, 4)], [unit[108], '0p+0', unit[168]])
        self.assertEqual(rows[1][-1][0], '0p+0')
        for row, at, places in [(0, 0, 108), (0, 4, 168)]:
            self.assertFalse(self.engine(rows, trials, row, at, '0p+0'))
            for value in (unit[276-places], unit[places][1:], LEAST, '-'+LEAST, encode(F(-2, 3*10**places)), ONE):
                self.assertEqual(self.engine(rows, trials, row, at, value), [f'engine/{at//2}/4'], value)
        # Entirely flat returns leave nothing to truncate.
        for value in (unit[108], unit[108][1:], RESIDUE, '-'+RESIDUE, LEAST, ONE):
            for row, at in [(0, 2), (1, 0)]:
                with self.assertRaises(ValueError, msg=(row, value)):
                    self.engine(rows, trials, row, at, value)

    def test_child(self):
        with patch('subprocess.run', side_effect=subprocess.TimeoutExpired('probe', 1)):
            with self.assertRaises(subprocess.TimeoutExpired):
                oracle.execute('probe', self.cases)
        for rc, err in [(1, ''), (0, 'Traceback')]:
            with patch('subprocess.run', return_value=subprocess.CompletedProcess([], rc, self.text(), err)):
                with self.assertRaises(ValueError):
                    oracle.execute('probe', self.cases)


class Detection(unittest.TestCase):
    """Credit an identity fault only for its complete, exact consequences."""
    @classmethod
    def setUpClass(cls):
        cls.cases = list(oracle.cases())
        cls.clean, cls.faults = [], {field: [] for field in mutate.DEPENDENTS}
        for i, case in enumerate(cls.cases, 1):
            cls.clean.append([encode(r) for _, r in oracle.expected(i, case, ['c'*64]*5)])
            for field, blocks in cls.faults.items():
                wrong = oracle.expected(i, case, ['c'*64]*5, field)
                blocks.append([new if tag in ('clock', 'report') else old
                               for (tag, new), old in zip(wrong, cls.clean[-1])])

    def judge(self, blocks, field):
        return mutate.omitted(text(row for block in blocks for row in block), self.cases, field)

    def copy(self, field, start=0, stop=None):
        blocks = list(self.faults[field])
        blocks[start:stop] = json.loads(json.dumps(blocks[start:stop]))
        return blocks

    def test_exact_consequences(self):
        n = len(self.cases)
        self.assertEqual(n, 248)
        for field, counts in [('reference', f'{n} clock/3, {2*n} report/3'), ('threshold', f'{n} clock/3, {2*n} report/3'),
                              ('parent', f'{2*n} report/3')]:
            self.assertEqual(self.judge(self.faults[field], field), (True, counts+' and no other discrepancy'))
        # The right counts with another field's digests are not this fault.
        self.assertFalse(self.judge(self.faults['reference'], 'threshold')[0])
        self.assertFalse(self.judge(self.clean, 'parent')[0])

    def test_single_digest(self):
        for value in ('a'*64, self.faults['reference'][0][0][3]):
            blocks = list(self.clean)
            blocks[0] = [[*blocks[0][0][:3], value, *blocks[0][0][4:]], *blocks[0][1:]]
            self.assertFalse(self.judge(blocks, 'reference')[0])

    def test_incomplete_consequences(self):
        # Clocks differ everywhere, but one or every report hides it.
        for stop in (1, None):
            blocks = [[wrong[0], *right[1:]] if stop is None or i < stop else wrong
                      for i, (wrong, right) in enumerate(zip(self.faults['reference'], self.clean))]
            self.assertFalse(self.judge(blocks, 'reference')[0])

    def test_additional_discrepancies(self):
        def report(block):
            return next(row for row in block if len(row) == 9 and type(row[0]) is str)
        blocks = self.copy('parent', -1)
        report(blocks[-1])[2] = 'a'*64
        self.assertFalse(self.judge(blocks, 'parent')[0])
        blocks = self.copy('parent', -1)
        blocks[-1][0][3] = 'a'*64
        self.assertFalse(self.judge(blocks, 'parent')[0])

    def test_wrong_remainder(self):
        blocks = self.copy('reference', 1)
        for block in blocks[1:]:
            block[0][3] = 'a'*64
        ok, detail = self.judge(blocks, 'reference')
        self.assertFalse(ok)
        self.assertIn('496', detail)

    def test_invalid_beside_digest(self):
        blocks = self.copy('reference', 0, 1)
        blocks[0][17][3][2] = TINY
        ok, detail = self.judge(blocks, 'reference')
        self.assertFalse(ok)
        self.assertIn('invalid evidence', detail)

    def readings(self):
        # Nonzero ready volatility: experiment, record, exact value, largest
        # unannualized return in the window.
        for i, (policy, tape) in enumerate(self.cases):
            for k, (tag, want) in enumerate(oracle.expected(i+1, (policy, tape), ['c'*64]*5)):
                if tag == 'decision' and want[4][1] not in ('NA', 0):
                    closes = [row[3] for row in tape[want[0]-policy[3]-1:want[0]]]
                    yield i, k, F(want[4][1]), max(abs(F(b-a, a)) for a, b in zip(closes, closes[1:]))

    def reading(self, i, k, value):
        block = json.loads(json.dumps(self.clean[i]))
        block[0][0], block[k][4][1] = 1, value
        return [e[1:3] for e in oracle.validate(text(block), [self.cases[i]])[0]]

    def test_volatility_tolerance(self):
        annual = 0
        for i, k, exact, largest in self.readings():
            periods, cutoff = self.cases[i][0][5], F(self.cases[i][0][4], 10000)
            m, e = map(int, self.clean[i][k][4][1].split('p'))
            for step in (-1, 1):
                # Readings on their threshold may only round toward its label.
                if step > 0 or exact != cutoff:
                    self.assertEqual(self.reading(i, k, encode((m+step)*F(2)**e)), [], (i, k, step))
                if periods == 252:
                    annual += 1
                    # Possible but wrong, or infeasible for the window; never clean.
                    try:
                        found = self.reading(i, k, encode(exact+step*F(2, 10**15)*largest))
                    except ValueError:
                        continue
                    self.assertEqual(found, [(k, 'decision/4/1')], (i, k, step))
        self.assertEqual(annual, 2*76)
        # Just inside and outside the annualized error of the recurrence.
        i, k, exact, largest = next(r for r in self.readings() if r[:2] == (33, 3))
        self.assertEqual((self.cases[i][0][5], largest), (252, F(22, 75)))
        error = F(oracle.Decimal(252).sqrt())*oracle.SUM*largest
        for part, found in [(F(9, 10), []), (F(11, 10), [(3, 'decision/4/1')])]:
            for sign in (-1, 1):
                self.assertEqual(self.reading(i, k, encode(exact+sign*part*error)), found)

    def test_volatility_beside_identity(self):
        # Alone, and beside every consequence of each identity fault.
        self.assertEqual((self.clean[3][4][0], self.clean[3][4][6]), (4, 'LOW'))
        for field in (None, *self.faults):
            for i, k, value, impossible in [(3, 4, '0p+0', True), (33, 3, WIDE, False)]:
                blocks = list(self.faults[field] if field else self.clean)
                blocks[i] = json.loads(json.dumps(blocks[i]))
                blocks[i][k][4][1] = value
                if field:
                    ok, detail = self.judge(blocks, field)
                    self.assertFalse(ok)
                    self.assertIn('invalid evidence' if impossible else "'decision/4/1': 1", detail)
                elif impossible:
                    with self.assertRaises(ValueError):
                        oracle.validate(text(row for block in blocks for row in block), self.cases)
                else:
                    errors, _ = oracle.validate(text(row for block in blocks for row in block), self.cases)
                    self.assertEqual([e[:4] for e in errors], [(i+1, k, 'decision/4/1', value)])

    def check(self, blocks, precision, reason):
        # The complete judgment of one built program, with its output supplied.
        output = {'generated': text(row for block in blocks for row in block), 'precision': text(precision)}
        with patch.object(mutate, 'build', return_value=subprocess.CompletedProcess([], 0, 'directed ok\n', '')):
            with patch.object(oracle, 'child', side_effect=lambda command, _: output[command[1]]):
                return mutate.check(mutate.ROOT, reason)

    def test_precision_beside_identity(self):
        rows = measured(list(oracle.precision_cases()))
        n = len(self.cases)
        self.assertEqual(self.check(self.clean, rows, None), (True, 'clean'))
        for field, blocks in self.faults.items():
            clocks = '' if field == 'parent' else f'{n} clock/3, '
            self.assertEqual(self.check(blocks, rows, mutate.OMIT+field),
                             (True, f'{clocks}{2*n} report/3 and no other discrepancy'))
        # Trial 7 has constant returns; its benchmark returns are all zero.
        for at, value in [(at, sign+RESIDUE) for at in (1, 2, 3, 5) for sign in ('', '-')]:
            wrong = json.loads(json.dumps(rows))
            wrong[6][-1][at] = value
            for field, blocks in [(None, self.clean), *self.faults.items()]:
                self.assertEqual(self.check(blocks, wrong, field and mutate.OMIT+field), (False, 'invalid record'))

    def test_experiment_order(self):
        blocks = self.faults['threshold']
        for altered in (blocks[:-1], blocks[1:], [*blocks, blocks[-1]], [blocks[0], blocks[0], *blocks[2:]],
                        [blocks[1], blocks[0], *blocks[2:]]):
            ok, detail = self.judge(altered, 'threshold')
            self.assertFalse(ok)
            self.assertIn('invalid evidence', detail)

    def test_directed_message(self):
        right = 'raised ADA.ASSERTIONS.ASSERTION_ERROR : opening tie'
        for rc, out, err, ok in [(1, '', right+'\n', True), (0, '', right, False), (1, 'directed ok\n', right, False),
                                 (1, '', right+' x', False), (1, '', 'raised PROGRAM_ERROR : opening tie', False)]:
            with patch.object(mutate, 'build', return_value=subprocess.CompletedProcess([], rc, out, err)):
                self.assertEqual(mutate.check(mutate.ROOT, 'opening tie')[0], ok)


if __name__ == '__main__':
    unittest.main()
