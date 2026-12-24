# SPDX-License-Identifier: Apache-2.0
"""Synthetic, independent Decimal reference; stdlib only, no external inputs."""

from collections import defaultdict
from datetime import datetime, timedelta
from decimal import Decimal as D, getcontext
from itertools import accumulate
from pathlib import Path
import subprocess


getcontext().prec = 75
SCALE = 10**8
MAX = 10**18 - 1
ROOT = Path(__file__).resolve().parents[2]
BASE = datetime(2000, 1, 1)
FIELDS = ("sma", "ema", "rsi", "macd", "signal", "histogram",
          "middle", "upper", "lower", "stddev", "atr")
TYPICAL = (20, 20, 14, 12, 26, 9, 20, 14)
WIDEST = (4096, 4096, 4096, 4095, 4096, 4096, 4096, 4096)
ONES = (1, 1, 1, 1, 2, 1, 1, 1)
# Exact span of the operands of a pattern (close shifts and true ranges) where
# INDICATOR-001 scales the MACD and ATR budgets by it, not by the absolute price.
SPANS = {"near_limit": D(18) / SCALE}
SPAN_FIELDS = ("macd", "signal", "histogram", "atr")


def observations(pattern, length):
    for j in range(length):
        if pattern == "flat":
            close, width = 32 * SCALE, 0
        elif pattern == "constant_limit":
            close, width = MAX, 0
        elif pattern in ("up", "down"):
            close = 37 * SCALE + (j if pattern == "up" else -j) * 234567
            width = 897
        elif pattern == "alternating":
            close, width = 2 * SCALE + (j % 2) * 14 * SCALE, 100
        elif pattern == "near_limit":
            close, width = MAX - ((j * 7) % 19), 0
        elif pattern == "limits":
            close, width = (1, MAX, MAX - 1, 8, MAX - 2, 3)[j % 6], 0
        else:
            # Alternation, isolated changes, gaps, and fractional prices.
            close = 210 * SCALE + ((2039 * j + 13 * j * j) % (119 * SCALE))
            close += (j % 17 == 0) * 650 * SCALE
            close += (j == length // 2) * 5_000 * SCALE
            width = j * 287 % (2 * SCALE)
        second = j + 1200 * (j // 31)  # Time gaps do not affect observation counts.
        timestamp = (BASE + timedelta(seconds=second)).strftime("%Y-%m-%dT%H:%M:%SZ")
        yield timestamp, close + width, close - width, close


def means(seq, n, weight):
    """Canonical weighted form, not the compensated difference recurrence."""
    out = [None] * min(len(seq), n - 1)
    if len(seq) >= n:
        out.append(sum(seq[:n]) / D(n))
        for x in seq[n:]:
            out.append(weight * x + (1 - weight) * out[-1])
    return out


def reference(rows, periods, k):
    sn, en, rn, fast, slow, signal, bn, an = periods
    close = [row[3] for row in rows]
    prices = [D(x) / SCALE for x in close]
    # Exact unbounded integer prefix moments. No rollover, accumulated floating
    # subtraction, centered deviations, or dependence on production internals.
    s1 = list(accumulate(close, initial=0))
    s2 = list(accumulate((x*x for x in close), initial=0))
    delta = [b - a for a, b in zip(prices, prices[1:])]
    gain = means([max(x, 0) for x in delta], rn, 1/D(rn))
    loss = means([max(-x, 0) for x in delta], rn, 1/D(rn))
    rsi = [None] + [None if g is None else 50 if g == l == 0
                    else D(100) - D(100) / (1 + g/l) if l else D(100)
                    for g, l in zip(gain, loss)]
    atr_input = []
    for j, (_, high, low, _) in enumerate(rows):
        prev = close[j-1] if j else low
        atr_input.append(D(max(high-low, high-prev, prev-low)) / SCALE)
    atr = means(atr_input, an, 1/D(an))
    ema = means(prices, en, 2/D(en + 1))
    f, s = (means(prices, p, 2/D(p + 1)) for p in (fast, slow))
    line = [a - b for a, b in zip(f[slow-1:], s[slow-1:])]
    signal_values = [None] * (slow-1) + means(line, signal, 2/D(signal + 1))
    line = [None] * (slow-1) + line
    for j in range(1, len(rows) + 1):
        mid = upper = lower = sd = None
        avg = D(s1[j] - s1[j-sn]) / (sn*SCALE) if j >= sn else None
        if j >= bn:
            total = s1[j] - s1[j-bn]
            squares = s2[j] - s2[j-bn]
            mid = D(total) / (bn*SCALE)
            sd = D(bn*squares - total*total).sqrt() / (bn*SCALE)
            upper, lower = mid + k*sd, mid - k*sd
        m, g = line[j-1], signal_values[j-1]
        yield (avg, ema[j-1], rsi[j-1], m, g,
               None if g is None else m-g, mid, upper, lower, sd, atr[j-1])


def tolerance(field, want, stddev, u, magnitude, window, k, span):
    """All INDICATOR-001 budgets. They scale by the problem's conditioning, not the
    observed error: absolute at input scale for cancellation-prone levels and
    oscillators, relative at dispersion scale for the centered sum of N terms.
    `span` is SPANS.get(pattern): None unless the fixture has a tighter scale. It
    has no default, so no caller can omit the tighter budget unnoticed."""
    if span is not None and field in SPAN_FIELDS:
        return 32*u*span
    if field == "rsi":
        return 32*u*100
    if field == "stddev":
        return (window + 8)*u*want
    if field in ("upper", "lower"):
        return 8*u*magnitude + (window + 8)*u*k*stddev
    return 32*u*magnitude


def csv(rows):
    for time, high, low, close in rows:
        # Decimal can use exponent notation for the smallest exact bar ticks.
        h, l, c = (format(D(x) / SCALE, "f") for x in (high, low, close))
        yield f"INVENTED,{time},{c},{h},{l},{c},0,synthetic,synthetic,raw\n"


def probe(rows, periods, k):
    return subprocess.run([str(ROOT / "build/bin/indicator_probe"),
                           *map(str, periods), str(k)], input="".join(csv(rows)),
                          text=True, stdout=subprocess.PIPE, check=True).stdout.splitlines()


def verify(data, rows, case, periods, k, max_error, max_budget):
    """Checks the lines of `probe` for `rows`, which follow the pattern `case`."""
    assert len(data) == len(rows) + 1, case
    bits = int(data[0])
    assert bits >= 53
    u = D(2)**-bits  # Round-to-nearest unit roundoff.
    magnitude = D(max((row[1] for row in rows), default=1)) / SCALE
    for row, stream, expected in zip(rows, data[1:], reference(rows, periods, k)):
        values = stream.split(",")
        assert len(values) == len(FIELDS), (case, row[0], stream)
        parsed = {}
        for field, token, want in zip(FIELDS, values, expected):
            assert (token == "-") == (want is None), (case, row[0], field, token, want)
            if want is None:
                continue
            stamp, text = token.rsplit(":", 1)
            assert stamp == row[0], (case, row[0], field, stamp)
            got = D(text)
            assert got.is_finite()
            parsed[field] = got
            if field == "rsi":
                assert 0 <= got <= 100
            budget = tolerance(field, want, expected[9], u, magnitude, periods[6], k, SPANS.get(case))
            error = abs(got - want)
            assert error <= budget, (case, row[0], field, got, want, error, budget)
            max_error[field] = max(max_error[field], error)
            if budget:
                max_budget[field] = max(max_budget[field], error/budget)
        if "signal" in parsed:
            assert abs(parsed["macd"] - parsed["signal"] - parsed["histogram"]) <= 8*u*magnitude
    return bits


def controls():
    """The near-limit check accepts the probe's output and rejects each output of
    the tighter scale, by its budget, when it alone is zeroed or one tick off.
    Timestamps and readiness markers stay."""
    rows = list(observations("near_limit", 390))
    closes = [row[3] for row in rows]
    assert D(max(closes) - min(closes)) / SCALE == SPANS["near_limit"]
    data = probe(rows, TYPICAL, D(2))

    def failing_field(lines):
        try:
            verify(lines, rows, "near_limit", TYPICAL, D(2), defaultdict(D), defaultdict(D))
        except AssertionError as failure:
            *_, field, _, _, error, budget = failure.args[0]
            assert error > budget
            return field
        return None

    def changed(field, change, only=None):
        column, lines = FIELDS.index(field), [line.split(",") for line in data]
        ready = [line for line in lines[1:] if line[column] != "-"]
        for line in ready if only is None else [ready[only]]:
            stamp, text = line[column].rsplit(":", 1)
            line[column] = f"{stamp}:{change(D(text))}"
        return [",".join(line) for line in lines]

    assert failing_field(data) is None
    count = 0
    for field in SPAN_FIELDS:
        assert failing_field(changed(field, lambda x: x)) is None, field
        for change, only in ((lambda x: D(0), None), (lambda x: x + D(1)/SCALE, 0), (lambda x: x + D(1)/SCALE, -1)):
            assert failing_field(changed(field, change, only)) == field, (field, only)
            count += 1
    return count


def main():
    error, budget = defaultdict(D), defaultdict(D)
    near_error = defaultdict(D)
    cases = [
        ("flat", 0, TYPICAL), ("flat", 6, TYPICAL), ("flat", 96, TYPICAL),
        ("flat", 80, ONES), ("constant_limit", 8230, WIDEST),
        ("up", 300, TYPICAL), ("down", 300, TYPICAL),
        ("alternating", 130, ONES), ("alternating", 300, TYPICAL),
        ("near_limit", 530, TYPICAL), ("near_limit", 8300, WIDEST),
        ("limits", 800, TYPICAL), ("limits", 8300, WIDEST),
        ("mixed", 900, ONES), ("mixed", 50_000, TYPICAL),
    ]
    for pattern, length, periods in cases:
        current_error, current_budget = defaultdict(D), defaultdict(D)
        rows = list(observations(pattern, length))
        bits = verify(probe(rows, periods, D(2)), rows, pattern, periods, D(2),
                      current_error, current_budget)
        for field in FIELDS:
            error[field] = max(error[field], current_error[field])
            budget[field] = max(budget[field], current_budget[field])
            if pattern == "near_limit":
                near_error[field] = max(near_error[field], current_error[field])
    print(f"Decimal (75 digits): {len(cases)} cases, {sum(c[1] for c in cases):,} bars, {bits}-bit Ada mantissa")
    print("output       max absolute error    max fraction of tolerance")
    for field in FIELDS:
        print(f"{field:10s}   {error[field]:17.8E}    {budget[field]:.3%}")
    print("Near-limit (<=18 ticks of movement) max absolute errors:")
    print("  " + ", ".join(f"{field}={near_error[field]:.8E}"
                          for field in ("macd", "signal", "histogram", "stddev", "atr")))
    print(f"Near-limit controls: valid output accepted, {controls()} corruptions rejected")


if __name__ == "__main__":
    main()