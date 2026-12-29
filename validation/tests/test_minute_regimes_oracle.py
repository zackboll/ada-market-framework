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
