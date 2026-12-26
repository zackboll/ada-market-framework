# SPDX-License-Identifier: Apache-2.0
"""Adversarial evidence, both alone and beside a true identity difference."""
import json
import subprocess
import unittest
from unittest.mock import patch
import minute_regimes_oracle as oracle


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

    def test_child(self):
        with patch('subprocess.run', side_effect=subprocess.TimeoutExpired('probe', 1)):
            with self.assertRaises(subprocess.TimeoutExpired):
                oracle.execute('probe', self.cases)
        for rc, err in [(1, ''), (0, 'Traceback')]:
            with patch('subprocess.run', return_value=subprocess.CompletedProcess([], rc, self.text(), err)):
                with self.assertRaises(ValueError):
                    oracle.execute('probe', self.cases)


if __name__ == '__main__':
    unittest.main()
