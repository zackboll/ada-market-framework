#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qualify the Ada bootstrap against exact Fraction and 80-digit Decimal evidence."""

from decimal import Decimal as D, getcontext
from fractions import Fraction as F
from hashlib import sha256
from itertools import product
import struct
import subprocess
import sys

getcontext().prec = 80
MASK = (1 << 64) - 1
GAMMA = 0x9E3779B97F4A7C15
N = 5
REPLICATES = 32
SEED = 271828
PERIODS = 252
CONFIDENCE = 9499
PERCENTILES = [0, 250, 5000, 9500, 10000]
S_EQUITY = [1000, 800, 1040, 910, 1183, 1065]
B_EQUITY = [2000, 1820, 2275, 1995, 2613, 2380]
S = [F(a - b, b) for b, a in zip(S_EQUITY, S_EQUITY[1:])]
B = [F(a - b, b) for b, a in zip(B_EQUITY, B_EQUITY[1:])]
METRICS = """TERMINAL_WEALTH TOTAL_RETURN MEAN_RETURN SAMPLE_VARIANCE ANNUALIZED_VOLATILITY SHARPE
MAXIMUM_DRAWDOWN CURRENT_DRAWDOWN RUIN LARGEST_PERIOD_LOSS BENCHMARK_RETURN EXCESS_RETURN
RELATIVE_WEALTH RELATIVE_RETURN MEAN_ACTIVE TRACKING_ERROR INFORMATION_RATIO BETA ALPHA RELATIVE_DRAWDOWN""".split()
EVENTS = [("NEGATIVE_RETURN", 0, 1, "<"), ("RUINED", 0, 8, "="), ("DRAWDOWN_ABOVE", 1700, 6, ">"),
          ("WEALTH_BELOW", 8700, 0, "<"), ("NEGATIVE_EXCESS", 0, 11, "<"),
          ("RELATIVE_BELOW_ONE", 0, 12, "<"), ("NEGATIVE_ACTIVE", 0, 14, "<"), ("NEGATIVE_ALPHA", 0, 18, "<")]


def stream(seed):
    # Python integers do not wrap; reduce after each multiplication/addition.
    while True:
        seed = (seed + GAMMA) & MASK
        z = ((seed ^ (seed >> 30)) * 0xBF58476D1CE4E5B9) & MASK
        z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & MASK
        yield z ^ (z >> 31)


def bounded(words, bound):
    lower = (1 << 64) % bound
    return next(word % bound for word in words if word >= lower)


def indices(words, count, horizon, block):
    starts = [bounded(words, count) for _ in range((horizon + block - 1) // block)]
    return [(start + offset) % count for start in starts for offset in range(block)][:horizon]


def decimal(x):
    return D(x.numerator) / D(x.denominator) if isinstance(x, F) else D(x)


def close(text, value, label, tolerance=D("2e-14")):
    if value is None:
        assert text == "NA", (label, text, "unavailable")
    else:
        assert text != "NA", (label, "unavailable", value)
        actual, expected = D(text), decimal(value)
        assert abs(actual - expected) <= tolerance * max(D(1), abs(expected)), (label, actual, expected)


def wealth(returns):
    path = [F(1)]
    for r in returns:
        path.append(path[-1] * (1 + r))
    return path


def drawdowns(path):
    return [1 - value / max(path[:i + 1]) for i, value in enumerate(path)]


def mean(values):
    return sum(values) / len(values)


def covariance(left, right):
    left_mean, right_mean = mean(left), mean(right)
    return sum((x - left_mean) * (y - right_mean) for x, y in zip(left, right)) / (len(left) - 1)


def measure(path, s=S, b=B):
    sr, br = [s[i] for i in path], [b[i] for i in path]
    active = [x - y for x, y in zip(sr, br)]
    sw, bw = wealth(sr), wealth(br)
    dd = drawdowns(sw)
    smean, bmean, amean = mean(sr), mean(br), mean(active)
    var, avar, bvar = covariance(sr, sr), covariance(active, active), covariance(br, br)
    sv, av = decimal(var * PERIODS).sqrt(), decimal(avar * PERIODS).sqrt()
    annualizer = D(PERIODS).sqrt()
    beta = covariance(sr, br) / bvar if bvar else None
    relative = [x / y for x, y in zip(sw, bw)] if bw[-1] else None
    return [sw[-1], sw[-1] - 1, smean, var, sv, decimal(smean) * annualizer ** 2 / sv if sv else None,
            max(dd), dd[-1], int(sw[-1] == 0), max([F(0)] + [-r for r in sr]), bw[-1] - 1,
            sw[-1] - bw[-1], relative[-1] if relative else None, relative[-1] - 1 if relative else None,
            amean, av, decimal(amean) * annualizer ** 2 / av if av else None,
            beta, PERIODS * (smean - beta * bmean) if beta is not None else None,
            max(drawdowns(relative)) if relative else None]


def quantile(values, rank):
    if not values:
        return None
    h = (len(values) - 1) * rank
    i = h.numerator // h.denominator
    return values[i] if h == i else values[i] + decimal(h - i) * (values[i + 1] - values[i])


def deviation(values):
    if len(values) < 2:
        return None
    m = mean(values)
    return (sum((x - m) ** 2 for x in values) / (len(values) - 1)).sqrt()


def frame(*fields):
    return sha256("".join(f"{len(field)}:{field}" for field in fields).encode("ascii")).hexdigest()


def image(value):
    return f" {value}"


def money(quanta):
    return f"{quanta // 10**8}.{quanta % 10**8:08d}"


def source_id():
    fields = ["market-bootstrap-source-v1", " " * 64, " " * 64, "2024-01-01T14:30:00Z",
              image(PERIODS), "REJECT_STALE", "TRUE", image(N), money(S_EQUITY[0]), money(B_EQUITY[0])]
    for i in range(1, N + 1):
        day = f"2024-01-{i:02d}"
        fields += [image(i), image(i), day, day + "T21:00:00Z", money(S_EQUITY[i]), " 0", money(B_EQUITY[i]), " 0"]
    return frame(*fields)


def experiment_id(index_id, method, seed, block):
    fields = ["market-bootstrap-v1", "splitmix64-reject-low-v1", source_id(), method, image(seed), image(block),
              image(REPLICATES), image(N), image(PERIODS), "REJECT_STALE", " 0", "TRUE", " 1", image(CONFIDENCE),
              image(len(PERCENTILES)), *map(image, PERCENTILES), image(len(EVENTS))]
    for kind, threshold, _, _ in EVENTS:
        fields += [kind, image(threshold)]
    return frame(*fields, index_id)


def check_run(lines, name, method, block, seed):
    header, index_id, identity, source = next(lines).split()
    assert name == header, (name, header)
    master = stream(seed)
    paths = [indices(stream(next(master)), N, N, block) for _ in range(REPLICATES)]
    ordered = b"".join(struct.pack(">H", i + 1) for path in paths for i in path)
    assert index_id == sha256(ordered).hexdigest(), (name, "ordered index evidence", index_id)
    assert source == source_id(), ("exact monetary and chronological evidence", source)
    assert identity == experiment_id(index_id, method, seed, block), (name, "experiment evidence", identity)
    expected = measure(range(N))
    actual = next(lines).split()
    assert actual.pop(0) == "HIST" and len(actual) == len(METRICS)
    for metric, got, value in zip(METRICS, actual, expected):
        close(got, value, ("historical", metric))
    replicates = []
    for j, path in enumerate(paths):
        values = measure(path)
        replicates.append(values)
        actual = next(lines).split()
        assert actual.pop(0) == "PATH" and len(actual) == len(METRICS)
        for metric, got, value in zip(METRICS, actual, values):
            close(got, value, (name, j, "paired path", metric))
    for metric, column, historical in zip(METRICS, zip(*replicates), expected):
        values = sorted(decimal(v) for v in column if v is not None)
        tag, kind, requested, available, unavailable, insufficient, *actual = next(lines).split()
        assert (tag, kind) == ("DIST", metric)
        assert (int(requested), int(available), int(unavailable), insufficient) == (
            REPLICATES, len(values), REPLICATES - len(values), "FALSE" if values else "TRUE"), (name, metric, "coverage")
        summary = ([values[0], values[-1], mean(values), quantile(values, F(1, 2)), deviation(values)] if values
                   else [None] * 5)
        qs = [quantile(values, F(p, 10000)) for p in PERCENTILES]
        ci = [quantile(values, F(p, 20000)) if historical is not None else None
              for p in (10000 - CONFIDENCE, 10000 + CONFIDENCE)]
        assert len(actual) == len(summary + qs + ci)
        for j, (got, value) in enumerate(zip(actual, summary + qs + ci)):
            close(got, value, (name, metric, "distribution/percentile/interval", j))
    for kind, threshold, col, op in EVENTS:
        bound = 1 if kind in {"RUINED", "RELATIVE_BELOW_ONE"} else F(threshold, 10000)
        values = [row[col] for row in replicates if row[col] is not None]
        count = sum((v < bound if op == "<" else v > bound if op == ">" else v == bound) for v in values)
        tag, successes, valid, unavailable, frac = next(lines).split()
        assert tag == "FREQ" and (int(successes), int(valid), int(unavailable)) == (
            count, len(values), REPLICATES - len(values)), (name, "event", kind, successes, count)
        close(frac, F(count, len(values)) if values else None, (name, "event fraction", kind))
    return index_id, identity


def main(binary, *args):
    completed = subprocess.run([binary, *args], check=True, capture_output=True, text=True, timeout=60)
    lines = iter(completed.stdout.splitlines())
    expected_words = stream(0)
    assert next(lines).split() == ["WORDS", *(str(next(expected_words)) for _ in range(8))], "known words"
    words = stream(1)
    assert next(lines).split() == ["BOUNDED", *(str(bounded(words, 2**63 + 1)) for _ in range(10))], "low rejection"
    assert next(lines).split() == ["BLOCK", *(str(i + 1) for i in indices(stream(4), 5, 7, 3))], "ordered wrap/truncation"
    iid = check_run(lines, "IID", "INDEPENDENT", 1, SEED)
    one = check_run(lines, "ONE", "CIRCULAR_BLOCK", 1, SEED)
    three = check_run(lines, "BLOCK3", "CIRCULAR_BLOCK", 3, SEED)
    other = check_run(lines, "OTHER", "CIRCULAR_BLOCK", 3, SEED + 1)
    assert iid[0] == one[0] and iid[1] != one[1] and three[0] != other[0]
    # Seed 33 illuminates every outcome exactly once. Enumerate the
    # independent reference distribution separately from the sampler.
    master = stream(33)
    paths = [indices(stream(next(master)), 2, 2, 1) for _ in range(4)]
    assert set(map(tuple, paths)) == set(product(range(2), repeat=2))
    tag, digest = next(lines).split()
    assert tag == "EXHAUSTIVE" and digest == sha256(
        b"".join(struct.pack(">H", i + 1) for path in paths for i in path)).hexdigest()
    for path in paths:
        actual = next(lines).split()
        assert actual.pop(0) == "PATH" and len(actual) == len(METRICS)
        for metric, value, expected in zip(METRICS, actual, measure(path, [F(-1, 5), F(1, 10)], [F(0), F(0)])):
            close(value, expected, ("exhaustive", path, metric))
    rows = [measure(p, [F(-1, 5), F(1, 10)], [F(0), F(0)]) for p in product(range(2), repeat=2)]
    tag, got = next(lines).split()
    assert tag == "MEDIAN"
    close(got, quantile(sorted(decimal(row[1]) for row in rows), F(1, 2)), "exhaustive median")
    assert next(lines) == "ADMISSION_OK" and next(lines, None) is None
    print("statistics oracle: exact identities, 128 paired paths, distributions, events and 4 exhaustive outcomes agree")


if __name__ == "__main__":
    main(*sys.argv[1:])