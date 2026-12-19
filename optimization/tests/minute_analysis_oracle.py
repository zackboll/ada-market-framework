# SPDX-License-Identifier: Apache-2.0
"""Independent oracle for Market.Optimization.Intraday_Analysis (OPTIMIZATION-006).

usage: minute_analysis_oracle.py BUILD_SUBDIR [--scenarios N] [--seed S]

Generates deterministic FABRICATED summary scenarios, runs the Ada driver
build/bin/BUILD_SUBDIR/minute_analysis_oracle_driver and recomputes every
projected value, filter decision, ranking, Pareto frontier and grid query
here using only straightforward Python: sorted() with explicit keys, an
exhaustive pairwise dominance scan, explicit Cartesian coordinate
enumeration, exact integers and fractions.Fraction for ratios. Values are
exchanged as exact binary "M:E" pairs, so no tolerance is needed except for
the documented approximate neighborhood mean.
"""
from fractions import Fraction
from itertools import product
import random
import subprocess
import sys
import tempfile

AMOUNT_MAX = 10**37 - 1
NATURAL_MAX = 2**31 - 1
MAX_AXES = 16

# Ada Metric_Name order and the native kind of each metric.
METRICS = [
    ('Final_Equity', 'money'), ('Net_Profit', 'money'), ('Commissions', 'money'), ('Slippage', 'money'),
    ('Executed_Notional', 'money'), ('Buy_Fills', 'count'), ('Sell_Fills', 'count'), ('Total_Fills', 'count'),
    ('Cash_Deferrals', 'count'), ('Missing_Openings', 'count'), ('Unresolved_Targets', 'count'),
    ('Total_Return', 'ratio'), ('CAGR', 'ratio'), ('Release_Maximum_Drawdown', 'ratio'),
    ('Release_Mean_Return', 'ratio'), ('Release_Deviation', 'ratio'), ('Release_Sharpe', 'ratio'),
    ('Release_Undefined_Returns', 'count'), ('Release_Stale_Valuations', 'count'),
    ('Session_Maximum_Drawdown', 'ratio'), ('Session_Mean_Return', 'ratio'), ('Session_Deviation', 'ratio'),
    ('Session_Sharpe', 'ratio'), ('Session_Undefined_Returns', 'count'), ('Session_Stale_Endpoints', 'count'),
    ('Sessions_With_Stale', 'count'), ('Annualized_Volatility', 'ratio'), ('Annualized_Sharpe', 'ratio'),
    ('Stale_Held_Observations', 'count'), ('Stale_Flat_Observations', 'count')]
INDEX = {name: i for i, (name, _) in enumerate(METRICS)}
assert len(METRICS) == 30

# Source fields written to the driver (see Row_Of), in this order.
FIELDS = ['equity', 'net', 'commission', 'slippage', 'buy_notional', 'sell_notional', 'buys', 'sells',
          'deferrals', 'missing', 'unresolved', 'total_return', 'cagr', 'r_dd', 'r_mean', 'r_dev', 'r_sharpe',
          'r_undef', 'r_stale', 's_dd', 's_mean', 's_dev', 's_sharpe', 's_undef', 's_stale', 'with_stale',
          'ann_vol', 'ann_sharpe', 'held', 'flat']
RATIO_FIELDS = {'total_return', 'cagr', 'r_dd', 'r_mean', 'r_dev', 'r_sharpe', 's_dd', 's_mean', 's_dev',
                's_sharpe', 'ann_vol', 'ann_sharpe'}

# The independent projection: which source field (or exact sum) each metric reads.
PROJECTION = {
    'Final_Equity': 'equity', 'Net_Profit': 'net', 'Commissions': 'commission', 'Slippage': 'slippage',
    'Executed_Notional': ('buy_notional', 'sell_notional'), 'Buy_Fills': 'buys', 'Sell_Fills': 'sells',
    'Total_Fills': ('buys', 'sells'), 'Cash_Deferrals': 'deferrals', 'Missing_Openings': 'missing',
    'Unresolved_Targets': 'unresolved', 'Total_Return': 'total_return', 'CAGR': 'cagr',
    'Release_Maximum_Drawdown': 'r_dd', 'Release_Mean_Return': 'r_mean', 'Release_Deviation': 'r_dev',
    'Release_Sharpe': 'r_sharpe', 'Release_Undefined_Returns': 'r_undef', 'Release_Stale_Valuations': 'r_stale',
    'Session_Maximum_Drawdown': 's_dd', 'Session_Mean_Return': 's_mean', 'Session_Deviation': 's_dev',
    'Session_Sharpe': 's_sharpe', 'Session_Undefined_Returns': 's_undef', 'Session_Stale_Endpoints': 's_stale',
    'Sessions_With_Stale': 'with_stale', 'Annualized_Volatility': 'ann_vol', 'Annualized_Sharpe': 'ann_sharpe',
    'Stale_Held_Observations': 'held', 'Stale_Flat_Observations': 'flat'}


def ratio_text(x):
    """Exact binary text of a dyadic Fraction."""
    if x == 0:
        return '0:0'
    num, den = x.numerator, x.denominator
    exp = 0
    while den > 1:
        assert den % 2 == 0, 'not dyadic'
        den //= 2
        exp -= 1
    return f'{num}:{exp}'


def ratio_value(text):
    m, e = map(int, text.split(':'))
    return Fraction(m) * Fraction(2) ** e


def token(kind, value):
    if value is None:
        return '-'
    return ratio_text(value) if kind == 'ratio' else str(value)


def project(row):
    """Metric values of one executed row, by Metric_Name order."""
    out = []
    for name, kind in METRICS:
        source = PROJECTION[name]
        value = row[source[0]] + row[source[1]] if isinstance(source, tuple) else row[source]
        out.append(value)
    return out


def worse(a, b, maximize):
    return a < b if maximize else a > b


def better(a, b, maximize):
    return a > b if maximize else a < b


def decisions(rows, rules):
    """Per-ordinal (executed, rejected, missing_filter) with every reason."""
    result = []
    for row in rows:
        if row is None:
            result.append((False, set(), set()))
            continue
        values = project(row)
        rejected, missing = set(), set()
        for metric, (maximize, bound) in rules.items():
            v = values[metric]
            if v is None:
                missing.add(metric)
            elif worse(v, bound, maximize):
                rejected.add(metric)
        result.append((True, rejected, missing))
    return result


def selection(rows, rules, objectives):
    """Expected ranking, frontier and objective diagnostics."""
    filt = decisions(rows, rules)
    eligible, missing_obj = [], []
    for ordinal, (row, (executed, rejected, missing)) in enumerate(zip(rows, filt), 1):
        miss = set()
        if executed:
            values = project(row)
            miss = {m for m, _ in objectives if values[m] is None}
            if not rejected and not missing and not miss:
                eligible.append(ordinal)
        missing_obj.append(miss)

    def tup(o):
        return [project(rows[o - 1])[m] for m, _ in objectives]

    # Ranking: Python's stable sort applied from the least significant key
    # (the ordinal) to the most significant objective.
    ranked = sorted(eligible)
    for position in reversed(range(len(objectives))):
        maximize = objectives[position][1]
        ranked = sorted(ranked, key=lambda o: tup(o)[position], reverse=maximize)
    # Frontier: exhaustive scan of every possible dominator.
    front = []
    for i in eligible:
        dominated = False
        for j in eligible:
            a, b = tup(j), tup(i)
            if all(not worse(x, y, mx) for x, y, (_, mx) in zip(a, b, objectives)) and \
               any(better(x, y, mx) for x, y, (_, mx) in zip(a, b, objectives)):
                dominated = True
                break
        if not dominated:
            front.append(i)
    return filt, missing_obj, ranked, front, tup


def coordinates(shape):
    """Explicit enumeration: ordinal -> coordinates, last axis fastest."""
    return {i: c for i, c in enumerate(product(*[range(1, n + 1) for n in shape]), 1)}


def ordinal_of(shape, coords):
    table = {c: i for i, c in coordinates(shape).items()}
    return table.get(tuple(coords), 0)


class Scenario:
    """One fabricated grid, its filters, objectives and grid queries."""

    def __init__(self, rng, ident):
        self.ident = ident
        style = ident % 8
        if style == 0:
            self.shape = []                                   # zero-dimensional
        elif style == 1:
            self.shape = [rng.randint(0, 3), rng.randint(1, 3)]   # possibly empty
        elif style == 2:
            self.shape = [1] * rng.randint(3, MAX_AXES)       # singleton axes
        else:
            self.shape = [rng.randint(1, 4) for _ in range(rng.randint(1, 4))]
        count = 1
        for n in self.shape:
            count *= n
        self.count = count
        # A small palette forces ties, identical tuples and conflicts.
        palette = rng.randint(1, 5)
        self.rows = [None if rng.random() < 0.15 else self.row(rng, palette) for _ in range(count)]
        if ident % 23 == 0 and count:
            self.rows = [None] * count                         # all excluded
        self.rules = {}
        for _ in range(rng.randint(0, 3)):
            metric = rng.randrange(30)
            kind = METRICS[metric][1]
            self.rules[metric] = (rng.random() < 0.5, self.sample(rng, kind, palette, absent=False))
        picks = rng.sample(range(30), rng.randint(1, 4))
        if ident % 97 == 0:
            picks = rng.sample(range(30), 30)                  # maximum objective count
        self.objectives = [(m, rng.random() < 0.5) for m in picks]
        self.queries = []
        for _ in range(rng.randint(0, 4) if count else 0):
            self.queries.append(self.query(rng, palette))

    def sample(self, rng, kind, palette, absent=True):
        if absent and rng.random() < 0.12:
            return None
        pick = rng.randrange(palette)
        if kind == 'money':
            return [0, 100_000_000, -1, AMOUNT_MAX, -AMOUNT_MAX, AMOUNT_MAX - 1][pick] if rng.random() < 0.2 \
                else (pick - 2) * 50_000_000 + rng.choice([0, 0, 1])
        if kind == 'count':
            return [0, 1, 7, NATURAL_MAX, 2][pick]
        values = [Fraction(0), Fraction(1, 8), Fraction(-3, 16), Fraction(1, 2**60), Fraction(5, 4)]
        return values[pick] if rng.random() < 0.85 else values[pick] + Fraction(1, 2**40)

    def row(self, rng, palette):
        row = {}
        for field in FIELDS:
            kind = 'ratio' if field in RATIO_FIELDS else 'count' if field in (
                'buys', 'sells', 'deferrals', 'missing', 'unresolved', 'r_undef', 'r_stale', 's_undef',
                's_stale', 'with_stale', 'held', 'flat') else 'money'
            always = field in ('total_return', 'r_dd', 's_dd') or kind != 'ratio'
            value = self.sample(rng, kind, palette, absent=not always)
            if field in ('r_dd', 's_dd', 'r_dev', 's_dev', 'ann_vol') and value is not None:
                value = abs(value)
            row[field] = value
        return row

    def query(self, rng, palette):
        center = rng.randint(1, self.count)
        metric = rng.randrange(30)
        kind = METRICS[metric][1]
        choice = rng.randrange(4)
        if choice == 0 or not self.shape:
            return ('N', center, metric, rng.random() < 0.5, self.sample(rng, kind, palette, absent=False))
        axis = rng.randint(1, len(self.shape))
        if choice == 1:
            return ('A', center, axis, metric)
        if choice == 2 or len(self.shape) < 2:
            return ('P', center, axis, metric)
        first, second = rng.sample(range(1, len(self.shape) + 1), 2)   # either order
        fixed = [c for a, c in enumerate(coordinates(self.shape)[center], 1) if a not in (first, second)]
        return ('C', first, second, metric, fixed)

    def text(self):
        lines = [f'S {self.ident}', 'G ' + ' '.join(map(str, [len(self.shape), *self.shape]))]
        for row in self.rows:
            if row is None:
                lines.append('R x')
            else:
                lines.append('R ' + ' '.join(
                    token('ratio' if f in RATIO_FIELDS else 'int', row[f]) for f in FIELDS))
        for metric, (maximize, bound) in self.rules.items():
            lines.append(f'F {metric} {0 if maximize else 1} {token(METRICS[metric][1], bound)}')
        lines.append('O ' + ' '.join(f'{m} {0 if mx else 1}' for m, mx in self.objectives))
        for q in self.queries:
            if q[0] == 'N':
                lines.append(f'N {q[1]} {q[2]} {0 if q[3] else 1} {token(METRICS[q[2]][1], q[4])}')
            elif q[0] == 'C':
                lines.append(' '.join(map(str, ['C', q[1], q[2], q[3], *q[4]])))
            else:
                lines.append(' '.join(map(str, q)))
        lines.append('E')
        return lines


def parse(kind, text):
    if text == '-':
        return None
    return ratio_value(text) if kind == 'ratio' else int(text)


def close(actual, exact, what):
    """Only the approximate mean and fraction may differ, by rounding."""
    if exact is None:
        assert actual == '-', what
        return
    value = ratio_value(actual)
    assert abs(value - exact) <= abs(exact) * Fraction(1, 10**15) + Fraction(1, 10**300), (what, value, exact)


def cell(s, ordinal, metric, filt):
    if ordinal == 0:
        return (0, 0, 0, None)
    row = s.rows[ordinal - 1]
    executed, rejected, missing = filt[ordinal - 1]
    ok = executed and not rejected and not missing
    return (ordinal, int(executed), int(ok), project(row)[metric] if executed else None)


def check_cells(words, expected, s, metric, what):
    kind = METRICS[metric][1]
    for k, (o, e, f, v) in enumerate(expected):
        got = words[4 * k: 4 * k + 4]
        assert [int(got[0]), int(got[1]), int(got[2])] == [o, e, f], (what, k, got, (o, e, f))
        assert parse(kind, got[3]) == v, (what, k, got, v)


def neighbors(s, center):
    """Explicit coordinate lookup of every in-bounds immediate neighbor."""
    coords = coordinates(s.shape)[center]
    out = []
    for axis in range(len(s.shape)):
        for step in (-1, 1):
            moved = list(coords)
            moved[axis] += step
            if 1 <= moved[axis] <= s.shape[axis]:
                out.append(ordinal_of(s.shape, moved))
            else:
                out.append(0)
    return out


def check_query(s, q, line, filt, counts):
    words = line.split()
    if q[0] == 'N':
        _, center, metric, maximize, threshold = q
        kind = METRICS[metric][1]
        cells = [cell(s, o, metric, filt) for o in neighbors(s, center) if o]
        usable = [c[3] for c in cells if c[2] and c[3] is not None]
        meeting = [v for v in usable if not worse(v, threshold, maximize)]
        want = [len(cells), sum(c[1] for c in cells), sum(c[2] for c in cells),
                sum(c[3] is not None for c in cells), len(usable), len(meeting)]
        assert list(map(int, words[1:7])) == want, ('N counts', s.ident, q, words[1:7], want)
        assert parse(kind, words[7]) == (min(usable) if usable else None), ('N min', s.ident)
        assert parse(kind, words[8]) == (max(usable) if usable else None), ('N max', s.ident)
        close(words[9], Fraction(sum(usable)) / len(usable) if usable else None, ('N mean', s.ident))
        center_cell = cell(s, center, metric, filt)
        adverse = None
        if usable and center_cell[3] is not None:
            worst = min(usable) if maximize else max(usable)
            adverse = max(0, center_cell[3] - worst) if maximize else max(0, worst - center_cell[3])
        if kind == 'ratio' and adverse is not None:
            close(words[10], adverse, ('N adverse', s.ident))
        else:
            assert parse('count', words[10]) == adverse, ('N adverse', s.ident, words[10], adverse)
        close(words[11], Fraction(len(meeting), len(usable)) if usable else None, ('N fraction', s.ident))
        check_cells(words[12:], [center_cell], s, metric, 'N center')
        counts['neighborhoods'] += 1
    elif q[0] in ('A', 'P'):
        _, center, axis, metric = q
        coords = coordinates(s.shape)[center]
        if q[0] == 'A':
            line_ordinals = [ordinal_of(s.shape, coords[:axis - 1] + (i,) + coords[axis:])
                             for i in range(1, s.shape[axis - 1] + 1)]
            assert int(words[1]) == len(line_ordinals) and words[2] == f'a{axis}v0', ('A header', s.ident)
            rest = words[3:]
            for k, o in enumerate(line_ordinals):
                assert rest[5 * k] == f'a{axis}v{k + 1}', ('A value', s.ident)
                check_cells(rest[5 * k + 1: 5 * k + 5], [cell(s, o, metric, filt)], s, metric, 'A cell')
            counts['slices'] += 1
        else:
            pair = neighbors(s, center)[2 * (axis - 1): 2 * axis]
            check_cells(words[1:], [cell(s, o, metric, filt) for o in pair], s, metric, 'P')
            counts['pairs'] += 1
    else:
        _, first, second, metric, fixed = q
        coords = list(coordinates(s.shape)[1])
        free = [a for a in range(1, len(s.shape) + 1) if a not in (first, second)]
        for a, c in zip(free, fixed, strict=True):
            coords[a - 1] = c
        expected = []
        for i in range(1, s.shape[first - 1] + 1):
            for j in range(1, s.shape[second - 1] + 1):
                coords[first - 1], coords[second - 1] = i, j
                expected.append(cell(s, ordinal_of(s.shape, coords), metric, filt))
        assert words[1:5] == [str(s.shape[first - 1]), str(s.shape[second - 1]), f'a{first}v0', f'a{second}v0']
        check_cells(words[5:], expected, s, metric, 'C')
        counts['rectangles'] += 1


def check(s, lines, counts):
    filt, missing_obj, ranked, front, tup = selection(s.rows, s.rules, s.objectives)
    queue = list(lines)
    for ordinal in range(1, s.count + 1):
        m = queue.pop(0).split()
        assert m[0] == 'M' and int(m[1]) == ordinal, m
        row = s.rows[ordinal - 1]
        if row is None:
            assert m[2:] == ['x'], ('exclusion', s.ident, ordinal)
        else:
            want = project(row)
            for metric, (name, kind) in enumerate(METRICS):
                assert parse(kind, m[2 + metric]) == want[metric], ('projection', s.ident, ordinal, name)
                counts['values'] += 1
        d = queue.pop(0).split()
        executed, rejected, missing = filt[ordinal - 1]

        def flags(group):
            return '-' if not group else ','.join(map(str, sorted(group)))
        eligible = executed and not rejected and not missing and not missing_obj[ordinal - 1]
        assert d == ['D', str(ordinal), str(int(executed)), flags(rejected), flags(missing),
                     flags(missing_obj[ordinal - 1]), str(int(eligible))], ('decision', s.ident, d)
        counts['decisions'] += 1
    k = queue.pop(0).split()
    assert k[0] == 'K' and list(map(int, k[2:])) == ranked, ('ranking', s.ident, k, ranked)
    z = queue.pop(0).split()
    assert z[0] == 'Z' and list(map(int, z[2:])) == front, ('frontier', s.ident, z, front)
    for a, b in zip(ranked, ranked[1:]):
        t = queue.pop(0).split()
        assert t == ['T', str(a), str(b), str(int(tup(a) == tup(b)))], ('tie', s.ident, t)
    for q in s.queries:
        check_query(s, q, queue.pop(0), filt, counts)
    assert not queue, ('extra output', s.ident, queue)
    counts['rankings'] += 1
    counts['frontier_members'] += len(front)
    counts['identical_tuples'] += sum(tup(a) == tup(b) for a, b in zip(ranked, ranked[1:]))
    counts['excluded_rows'] += s.rows.count(None)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    driver = f'build/bin/{sys.argv[1]}/minute_analysis_oracle_driver'
    total = int(sys.argv[sys.argv.index('--scenarios') + 1]) if '--scenarios' in sys.argv else 1200
    seed = int(sys.argv[sys.argv.index('--seed') + 1]) if '--seed' in sys.argv else 6006
    rng = random.Random(seed)
    scenarios = [Scenario(rng, i) for i in range(total)]
    with tempfile.NamedTemporaryFile('w', suffix='.txt') as handle:
        for s in scenarios:
            handle.write('\n'.join(s.text()) + '\n')
        handle.flush()
        output = subprocess.run([driver, handle.name], check=True, capture_output=True, text=True,
                                timeout=600).stdout.splitlines()
    assert output[-1] == f'scenarios {total}', output[-1:]
    counts = {k: 0 for k in ('values', 'decisions', 'rankings', 'frontier_members', 'identical_tuples',
                             'excluded_rows', 'neighborhoods', 'slices', 'pairs', 'rectangles')}
    blocks, current = [], None
    for line in output[:-1]:
        if line.startswith('S '):
            current = []
        elif line == 'E':
            blocks.append(current)
        else:
            current.append(line)
    assert len(blocks) == total
    for s, block in zip(scenarios, blocks, strict=True):
        check(s, block, counts)
    assert counts['identical_tuples'] > 0 and counts['excluded_rows'] > 0 and counts['rectangles'] > 0
    print(f'minute analysis oracle: {total} scenarios', counts)


if __name__ == '__main__':
    main()
