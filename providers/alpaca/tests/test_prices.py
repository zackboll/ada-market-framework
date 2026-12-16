# SPDX-License-Identifier: Apache-2.0
"""Offline exact-price oracle through the production page decoder."""

from decimal import Decimal
import random
import tempfile
from pathlib import Path
import unittest

from test_intraday import FIRST, bar, call, fixtures, page, request


EQUIVALENTS = (
    ("123.4", "1.234e2", "0.1234e3", "0.01234e4", "123400e-3"),
    ("123.45678912", "1.2345678912e2", "0.12345678912e3", "0.0012345678912e5"),
)


def coefficient(text):
    # Decimal construction and comparison are exact. Bound the magnitude
    # before forming a ratio: huge exponents must not allocate huge integers.
    value = Decimal(text)
    if not Decimal("0.00000001") <= value <= Decimal("9999999999.99999999"):
        return None
    numerator, denominator = value.as_integer_ratio()
    units, remainder = divmod(numerator * 100_000_000, denominator)
    return units if not remainder else None


def cases():
    yield from (text for group in EQUIVALENTS for text in group)
    yield from ("0.00000001", "1e-8", "0.1e-7", "0.000000001", "9999999999.99999999",
                "10000000000", "1e100000000000", "1e-100000000000", "0", "-0", "-0.00000001",
                "0.123e3", "0.00123000", "1.000000001", "9999999999999999990E-9",
                "0." + "0" * 2048 + "1234E+2051", "1234" + "0" * 2048 + "e-2049",
                "1." + "0" * 2048 + "1", "9" * 2048)
    rng = random.Random(4004)
    for i in range(1500):
        # Sample the full grid as well as sub-unit and integral prices.
        n = rng.randrange(1, 10 ** (8 if i % 3 == 0 else 18))
        zeros = "0" * (i % 31)
        yield f"{n}e-8"
        yield f"{n}{zeros}E-{8 + len(zeros)}"
        yield f"0.00000000{zeros}{n}E+{len(zeros) + len(str(n))}"
        yield f"{n // 10**8}.{n % 10**8:08d}000"
        yield f"{rng.randrange(1, 10**10)}.000e+0"
        yield f"{n}1e-9"
        yield f"-{n}e-8"
        yield f"{n}E+10"


class Prices(unittest.TestCase):
    def decode(self, texts, profile):
        # Equal OHLC keeps even the positive endpoints valid. A fresh page
        # per number isolates rejection without a process per observation.
        def sample(text):
            row = bar(FIRST, o=text, h=text, l=text, c=text, vw=text)
            return page({"SYNTHA": [row]}).decode("ascii").rstrip() + "\n"

        with tempfile.TemporaryDirectory() as tmp:
            config, _ = fixtures(Path(tmp) / "in", request(profile, symbols=("SYNTHA",)), [])
            result = call("intraday_probe", "batch", config, stdin="".join(map(sample, texts)))
        rows = result.stdout.splitlines()
        self.assertEqual(len(rows), len(texts))
        return [row.strip() for row in rows]

    def test_equivalent(self):
        for profile in ("1Day", "1Min"):
            for group in EQUIVALENTS:
                expected = coefficient(group[0])
                for text, actual in zip(group, self.decode(group, profile)):
                    with self.subTest(profile=profile, text=text):
                        self.assertEqual(actual, str(expected), f"{text}: expected {expected}, got {actual}")

    def test_oracle(self):
        texts = list(dict.fromkeys(cases()))
        self.assertGreaterEqual(len(texts), 10_000)
        expected = list(map(coefficient, texts))
        for profile in ("1Day", "1Min"):
            for text, want, row in zip(texts, expected, self.decode(texts, profile)):
                got = None if row.startswith("reject: ") else int(row)
                self.assertEqual(got, want, f"{profile} {text}: expected {want}, got {row}")
            rejected = expected.count(None)
            print(f"{profile}: {len(texts)} prices, {len(texts) - rejected} accepted, {rejected} rejected")


if __name__ == "__main__":
    unittest.main()