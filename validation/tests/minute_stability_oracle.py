# SPDX-License-Identifier: Apache-2.0
"""Independent oracle for VALIDATION-015 stability accounting and grid geometry.

Each case is a real minute experiment. This model settles the fixture's trades with
integers and fractions: a candidate buys at the 14:32 opening and sells at the 14:34
opening of every day. It ranks, selects, walks the grid and rebuilds the identities
from their framing, without reading Ada code or results. Parameter, configuration,
selection, training and parent digests are opaque inputs taken from the program.

A record is read by its layout and checked for contradictions first: domains, set sizes,
unique members and availability. Those rules hold for every possible experiment and never
state the expected number, so a wrong but possible value remains a discrepancy. Only then
are values compared: integers, memberships, digests and single correctly rounded divisions
exactly, and other ratios within 1e-12 of the larger of one and the expected value.
Threshold decisions, extrema and differences are recomputed from the program's own
metric values, which it prints as 64-bit mantissas, so none is excused near a threshold.

Exit status: 0 clean, 3 discrepancies in valid evidence, 4 invalid evidence.
"""
from collections import Counter
from fractions import Fraction
import hashlib
import json
import random
import re
import subprocess
import sys

SEED, CASES, QUANTUM, CAPITAL = 150115, 600, 10**8, 1000
NAMES = ('NET_PROFIT', 'FINAL_EQUITY', 'TOTAL_FILLS', 'MISSING_OPENINGS', 'RELEASE_STALE_VALUATIONS',
         'SESSION_STALE_ENDPOINTS', 'TOTAL_RETURN', 'RELEASE_MAXIMUM_DRAWDOWN', 'SESSION_MAXIMUM_DRAWDOWN', 'CAGR')
MONEY, RATIO, ABSENT = (0, 1), (6, 7, 8, 9), 9
TOLERANCE = Fraction(1, 10**12)
#  Declared ranges, in quanta: Market.Backtest.Money.Amount, Exact_Money and Money_Difference of
#  Market.Optimization.Intraday_Analysis, and Money_Change of Market.Validation.Intraday.Stability.
LARGEST = 10**37 - 1
AMOUNT, EXACT_MONEY = (-LARGEST, LARGEST), (-2 * LARGEST, 2 * LARGEST)
MONEY_DIFFERENCE, MONEY_CHANGE = (0, 4 * LARGEST), (-4 * LARGEST, 4 * LARGEST)


class Invalid(Exception):
    """Evidence that is malformed, incomplete, contradictory or unrepresentable."""


def need(condition, reason):
    if not condition:
        raise Invalid(reason)


def brief(value):
    """Text of bounded length. A ratio with long terms is shown as mantissa and binary exponent, exactly
    for every value the program can print, so no huge integer is ever converted to decimal."""
    if not isinstance(value, Fraction) or max(value.numerator.bit_length(), value.denominator.bit_length()) <= 128:
        return str(value)
    shift = value.numerator.bit_length() - value.denominator.bit_length() - 63
    scaled = value / Fraction(2) ** shift
    return f"{'' if scaled.denominator == 1 else 'about '}{round(scaled)}*2**{shift}"


def clipped(token):
    return repr(token) if len(token) <= 80 else f'{token[:80]!r}... of {len(token)} characters'


def rounded(value):
    """Nearest 64-bit-mantissa value, ties to even."""
    if not value:
        return Fraction(0)
    size, shift = abs(value), 0
    shift = 64 - (size.numerator.bit_length() - size.denominator.bit_length())
    scaled = size * Fraction(2) ** shift
    while scaled >= 2**64:
        scaled, shift = scaled / 2, shift - 1
    while scaled < 2**63:
        scaled, shift = scaled * 2, shift + 1
    result = round(scaled) / Fraction(2) ** shift
    return result if value > 0 else -result


def space(rng, extents=None):
    extents = extents or [rng.randint(1, 4) for _ in range(rng.randint(1, 3))]
    return {'shape': extents, 'names': rng.choice((0, 0, 1)), 'turn': rng.choice((0, 0, 1, 2))}


def generate():
    rng, out = random.Random(SEED), []
    for number in range(CASES):
        grid = space(rng)
        days, train = rng.randint(3, 8), rng.randint(1, 2)
        total = size(grid)
        variant = dict(grid)
        change = number % 4
        if change == 1:
            variant['names'] = 1 - grid['names']
        elif change == 2:
            variant['turn'] = grid['turn'] + 1
        elif change == 3:
            variant['shape'] = grid['shape'][::-1] if rng.random() < .5 else [total]
        kind = rng.choice((0, 1, 1, 1, 2, 2))
        metric = rng.randrange(9)
        if number % 11 == 0 and kind != 2:
            train, metric = 1, ABSENT
        axis = rng.randint(0, len(grid['shape']))
        others = [a for a in range(1, len(grid['shape']) + 1) if a != axis]
        second = rng.choice(others) if axis and others and rng.random() < .6 else 0
        bound = (rng.randint(0, 40) if metric == 0 else 1000 + rng.randint(-20, 40) if metric == 1
                 else rng.randint(0, 4) if metric < 6 else rng.randint(0, 30))
        pool = rng.choice(((0, 1), (0, 2, 5), tuple(range(11))))
        out.append({
            'continuous': int(rng.random() < .4), 'kind': kind, 'days': days, 'train': train, 'test': rng.randint(1, 2),
            'k': rng.randint(1, 5), 'metric': metric, 'minimize': rng.randint(0, 1), 'bound': bound, 'axis': axis,
            'second': second, 'filter': int(rng.random() < .5), 'floor': rng.randint(-5, 12),
            'blocked': rng.randint(0, total), 'other_blocked': rng.randint(0, total), 'grid': grid, 'variant': variant,
            'bars': [(int(rng.random() < .2), rng.randint(0, 3), rng.randint(-4, 5)) for _ in range(days)],
            'shares': [[rng.choice(pool) for _ in range(days)] for _ in range(total)]})
    return out


def size(grid):
    total = 1
    for extent in grid['shape']:
        total *= extent
    return total


def encode(case):
    def text(grid):
        shape = grid['shape']
        return [len(shape), *shape, *[1] * (4 - len(shape)), grid['names'], grid['turn']]
    head = [case[k] for k in ('continuous', 'kind', 'days', 'train', 'test', 'k', 'metric', 'minimize', 'bound', 'axis',
                              'second', 'filter', 'floor', 'blocked', 'other_blocked')]
    return ' '.join(map(str, [*head, *text(case['grid']), *text(case['variant']),
                              *(v for bar in case['bars'] for v in bar), *(v for row in case['shares'] for v in row)]))


# --- settlement, ranking and geometry -------------------------------------------------

def code_at(grid, ordinal):
    return (ordinal - 1 + grid['turn']) % size(grid) + 1


def coordinates(shape, ordinal):
    """One-based positions; the last axis varies fastest."""
    rest, out = ordinal - 1, []
    for extent in reversed(shape):
        out.append(rest % extent + 1)
        rest //= extent
    return out[::-1]


def feasible(shape, axes, manhattan, maximum):
    """Whether two positions of the grid differ on AXES axes, by MANHATTAN steps in all and MAXIMUM on one axis.

    One axis moves MAXIMUM and every other changed axis at least one step. The longest axes allow the
    greatest distance, and every distance between those two bounds can be reached one step at a time."""
    caps = sorted((extent - 1 for extent in shape if extent > 1), reverse=True)
    if not axes or not manhattan or not maximum:
        return axes == manhattan == maximum == 0
    return (1 <= axes <= len(caps) and 1 <= maximum <= caps[0]
            and maximum + axes - 1 <= manhattan <= sum(min(maximum, cap) for cap in caps[:axes]))


def ordinal_of(shape, position):
    rest = 0
    for extent, index in zip(shape, position, strict=True):
        rest = rest * extent + index - 1
    return rest + 1


def settle(case, code, days, capital=CAPITAL):
    """All ten metrics of one flat-to-flat run over DAYS (zero based)."""
    equity, peak, session_peak = Fraction(capital), Fraction(capital), Fraction(capital)
    fall = session_fall = Fraction(0)
    fills = stale = 0
    for day in days:
        gap, dip, change = case['bars'][day]
        shares = case['shares'][code - 1][day]
        for value in (equity, equity - shares * dip, equity + shares * change):
            peak = max(peak, value)
            fall = max(fall, (peak - value) / peak)
        equity += shares * change
        session_peak = max(session_peak, equity)
        session_fall = max(session_fall, (session_peak - equity) / session_peak)
        fills += 2 * (shares > 0)
        stale += gap and shares > 0
    profit = equity - capital
    return [int(profit * QUANTUM), int(equity * QUANTUM), fills, sum(case['bars'][d][0] for d in days), stale, 0,
            profit / capital, fall, session_fall, None]


def windows(case):
    """Zero-based (training days, testing days) per fold; short final tests are kept."""
    out = []
    for start in range(case['train'], case['days'], case['test']):
        left = start - case['train'] if case['kind'] == 1 else 0
        out.append((range(left, start), range(start, min(case['days'], start + case['test']))))
        if case['kind'] == 0:
            break
    return out


def ranking(case, grid, days, blocked='blocked'):
    rows, order = {}, []
    for ordinal in range(1, size(grid) + 1):
        code = code_at(grid, ordinal)
        if code != case[blocked]:
            rows[ordinal] = settle(case, code, days)
            if not case['filter'] or rows[ordinal][0] >= case['floor'] * QUANTUM:
                order.append(ordinal)
    return rows, sorted(order, key=lambda o: (-rows[o][1], o))


def transition(left, right, k, same, code_left, code_right):
    """Expected movement between two (rows, order, grid) triples."""
    (_, old_order, old_grid), (rows, order, _) = left, right
    out = dict(status=0, known=0, changed=0, axes=0, manhattan=0, maximum=0, shared=0, left=0, right=0, overlap=0,
               fraction=None, jaccard=None, rank=0, executed=0, rejected=0)
    if not old_order or not order:
        return out
    old, new = old_order[0], order[0]
    out.update(status=1, known=1, changed=int(code_left(old) != code_right(new)))
    if same:
        steps = [abs(a - b) for a, b in zip(coordinates(old_grid['shape'], old), coordinates(old_grid['shape'], new))]
        a, b = set(old_order[:k]), set(order[:k])
        both = len(a & b)
        out.update(status=2, axes=sum(s > 0 for s in steps), manhattan=sum(steps), maximum=max(steps),
                   shared=len(set(old_order) & set(order)), left=len(a), right=len(b), overlap=both,
                   fraction=rounded(Fraction(both, min(len(a), len(b)))), jaccard=rounded(Fraction(both, len(a | b))),
                   rank=order.index(old) + 1 if old in order else 0, executed=int(old in rows),
                   rejected=int(old in rows and old not in order))
    return out


def same_mapping(case):
    a, b = case['grid'], case['variant']
    return (a['shape'] == b['shape'] and a['names'] == b['names']
            and all(code_at(a, o) == code_at(b, o) for o in range(1, size(a) + 1)))


# --- identities -----------------------------------------------------------------------

def digest(*fields):
    data = b''
    for field in fields:
        raw = field if isinstance(field, bytes) else str(field).encode()
        data += str(len(raw)).encode() + b':' + raw
    return hashlib.sha256(data).hexdigest()


def machine(value):
    """Sign, radix, exponent and all 64 mantissa bits of a representable ratio."""
    if not value:
        return ['zero']
    exponent = 0
    part = abs(value)
    while part >= 1:
        part, exponent = part / 2, exponent + 1
    while part < Fraction(1, 2):
        part, exponent = part * 2, exponent - 1
    bits = part * 2**64
    need(bits.denominator == 1, 'unrepresentable threshold')
    return ['negative' if value < 0 else 'positive', 2, exponent, bytes(int(b) for b in f'{int(bits):064b}')]


def threshold(case):
    if case['metric'] in RATIO:
        return rounded(Fraction(case['bound'], 1000))
    return case['bound'] * (QUANTUM if case['metric'] in MONEY else 1)


def grid_digest(grid, parameters):
    single = len(grid['shape']) == 1 and not grid['names']
    fields = ['market-intraday-stability-grid-v1', 'last-axis-fastest', len(grid['shape'])]
    for axis, extent in enumerate(grid['shape'], 1):
        fields += [extent, 'rule' if single else f"axis {axis + grid['names']}", *(f' {i}' for i in range(1, extent + 1))]
    return digest(*fields, size(grid), *parameters)


def evidence_digest(case, seen, folds):
    kind = 'APPROXIMATE' if case['metric'] in RATIO else 'MONETARY' if case['metric'] in MONEY else 'COUNTER'
    bound = threshold(case)
    fields = ['market-intraday-stability-training-v1', case['k'], NAMES[case['metric']],
              'MINIMIZE' if case['minimize'] else 'MAXIMIZE', kind,
              *(machine(bound) if kind == 'APPROXIMATE' else [bound]), case['axis'], case['second'], len(folds)]
    grid = grid_digest(case['grid'], seen['parameters'])
    for fold, printed in zip(folds, seen['folds'], strict=True):
        fields += [grid, printed['selection']]
        if fold['order']:
            winner = fold['order'][0]
            fields += ['selected', winner, seen['parameters'][winner - 1], printed['configuration']]
        else:
            fields.append('no-selection')
    return digest(*fields)


# --- reading and validating the program's evidence ------------------------------------

class Line:
    """Tokens of one record, consumed completely and by declared type."""

    def __init__(self, text, tag):
        self.items = text.split()
        need(self.items and self.items.pop(0) == tag, f'record {tag}')
        self.items.reverse()

    def token(self):
        need(self.items, 'missing field')
        return self.items.pop()

    def int(self, low=None, high=None):
        token = self.token()
        need(re.fullmatch(r'0|-?[1-9][0-9]{0,38}', token), f'integer {clipped(token)}')
        value = int(token)
        need((low is None or value >= low) and (high is None or value <= high), f'domain {token}')
        return value

    def count(self, high=10**6):
        return self.int(0, high)

    def hex(self):
        token = self.token()
        need(re.fullmatch('[0-9a-f]{64}', token), f'digest {clipped(token)}')
        return token

    def ratio(self):
        """Lossless ratio, or None for '-'."""
        if self.items and self.items[-1] == '-':
            self.items.pop()
            return None
        mantissa, exponent = self.int(), self.int(-16381, 16384)
        need(mantissa == exponent == 0 or 2**63 <= abs(mantissa) < 2**64, 'unnormalized ratio')
        return Fraction(mantissa) * Fraction(2) ** (exponent - 64)

    def optional(self, metric, money=EXACT_MONEY, signed=False):
        """Value in the metric's representation, with MONEY as the declared monetary range, or None for '-'."""
        if self.items and self.items[-1] == '-':
            self.items.pop()
            return None
        if metric in RATIO:
            return self.ratio()
        return self.int(*money) if metric in MONEY else self.int(None if signed else 0)

    def end(self):
        need(not self.items, 'surplus field')


def in_domain(metric, value, case):
    """Whether some training run of CASE could have this value."""
    if value is None or metric == 0:
        return value is None or value >= -CAPITAL * QUANTUM
    if metric in (7, 8):
        return 0 <= value <= 1
    if metric in RATIO:
        return value >= -1
    return value >= 0 and (metric in MONEY or value <= 5 * case['days'])


def difference_in_domain(metric, value, case):
    limit = 1 if metric in (7, 8) else 5 * case['days'] if metric not in (*MONEY, *RATIO) else None
    return value is None or limit is None or abs(value) <= limit


def read_transition(text, tag, case):
    line, total, shape = Line(text, tag), size(case['grid']), case['grid']['shape']
    out = dict(status=line.count(2), known=line.count(1), changed=line.count(1))
    for name in ('axes', 'manhattan', 'maximum', 'shared', 'left', 'right', 'overlap'):
        out[name] = line.count()
    out['fraction'], out['jaccard'] = line.ratio(), line.ratio()
    out['rank'], out['executed'], out['rejected'] = line.count(total), line.count(1), line.count(1)
    line.end()
    compared = out['status'] == 2
    need(all((out[n] is not None) == compared for n in ('fraction', 'jaccard')), 'overlap availability')
    need(all(out[n] is None or 0 <= out[n] <= 1 for n in ('fraction', 'jaccard')), 'overlap range')
    need(out['known'] == (out['status'] > 0) and out['changed'] <= out['known'], 'unknown change')
    if not compared:
        need(not any(out[n] for n in ('axes', 'manhattan', 'maximum', 'shared', 'left', 'right', 'overlap', 'rank',
                                      'executed', 'rejected')), 'movement without comparison')
        return out
    need(1 <= min(out['left'], out['right']) and max(out['left'], out['right']) <= total, 'top sizes')
    need(max(0, out['left'] + out['right'] - total) <= out['overlap'] <= min(out['left'], out['right']), 'overlap size')
    #  Shared may exceed one side's eligible count only by an accounting error, which is compared.
    need(out['overlap'] <= out['shared'] <= total, 'shared candidates')
    need(out['axes'] <= len(shape) and out['maximum'] < max(shape) and out['manhattan'] <= sum(shape) - len(shape),
         'movement outside the grid')
    need(feasible(shape, out['axes'], out['manhattan'], out['maximum']), 'movement between no two positions')
    need(out['rejected'] <= out['executed'] and (out['rank'] > 0) == (out['executed'] > out['rejected']), 'previous winner')
    return out


def read_fold(lines, case, total):
    metric, line = case['metric'], Line(next(lines), 'F')
    out = {'ordinal': line.int(1, case['days']), 'window': [line.int(1, 5 * case['days']) for _ in range(6)]}
    for name in ('raw', 'executed', 'excluded', 'eligible', 'tied'):
        out[name] = line.count(total)
    selected = line.count(1)
    out['grid'], out['selection'], out['training'] = line.hex(), line.hex(), line.hex()
    line.end()
    start, first, last, replay, begin, end = out['window']
    need(start <= first <= last < begin <= end and replay <= begin, 'window order')
    need(out['raw'] == total and out['executed'] + out['excluded'] == total and out['eligible'] <= out['executed'], 'counts')
    need(selected == (out['eligible'] > 0) and (out['tied'] > 0) == bool(selected) and out['tied'] <= out['eligible'], 'selection')
    line = Line(next(lines), 'O')
    out['order'] = [line.int(1, total) for _ in range(out['eligible'])]
    line.end()
    need(len(set(out['order'])) == len(out['order']), 'repeated rank')
    line = Line(next(lines), 'V')
    out['values'] = [line.optional(metric) for _ in range(total)]
    line.end()
    need(sum(v is not None for v in out['values']) == (0 if metric == ABSENT else out['executed'])
         and (metric == ABSENT or all(out['values'][o - 1] is not None for o in out['order'])), 'metric availability')
    need(all(in_domain(metric, v, case) for v in out['values']), 'metric domain')
    if not selected:
        return out
    line = Line(next(lines), 'W')
    out['winner'], out['parameter'], out['configuration'] = line.int(1, total), line.hex(), line.hex()
    out['top'] = [line.int(1, total) for _ in range(line.count(total))]
    line.end()
    need(out['top'] and len(set(out['top'])) == len(out['top']), 'top members')
    line = Line(next(lines), 'H')
    out['opening'], out['closing'], out['profit'] = line.int(0, AMOUNT[1]), line.int(0, AMOUNT[1]), line.int(*AMOUNT)
    out['change'] = line.ratio()
    line.end()
    need(out['opening'] + out['profit'] == out['closing'] and (out['change'] is None) == (out['opening'] == 0)
         and (out['change'] is None or out['change'] >= -1), 'held-out')
    line = Line(next(lines), 'L')
    names = ('potential', 'near_executed', 'near_eligible', 'available', 'usable', 'meeting')
    out.update({name: line.count(sum(min(2, extent - 1) for extent in case['grid']['shape'])) for name in names})
    out['minimum'], out['maximum'] = line.optional(metric), line.optional(metric)
    out['mean'], out['adverse'], out['meeting_fraction'] = line.ratio(), line.optional(metric, MONEY_DIFFERENCE), line.ratio()
    line.end()
    need(out['meeting'] <= out['usable'] <= min(out['near_eligible'], out['available'])
         and max(out['near_eligible'], out['available']) <= out['near_executed'] <= out['potential'], 'coverage')
    need(out['near_executed'] < out['executed'] and out['near_eligible'] < out['eligible'], 'neighbor counts')
    present = out['usable'] > 0
    need(all((out[n] is not None) == present for n in ('minimum', 'maximum', 'mean', 'adverse', 'meeting_fraction')), 'aggregates')
    need(not present or out['minimum'] <= out['maximum'], 'extrema')
    if present:
        need(all(in_domain(metric, out[n], case) for n in ('minimum', 'maximum')), 'extrema domain')
        slack = TOLERANCE * max(1, abs(out['minimum']), abs(out['maximum']))
        need(out['minimum'] - slack <= out['mean'] <= out['maximum'] + slack, 'mean outside extrema')
        need(0 <= out['meeting_fraction'] <= 1, 'fraction range')
        need(out['adverse'] >= 0 and difference_in_domain(metric, out['adverse'], case), 'adverse domain')
    line = Line(next(lines), 'D')
    out['runner'], out['lead'] = line.optional(metric), line.optional(metric, MONEY_CHANGE, signed=True)
    line.end()
    second = out['eligible'] > 1 and metric != ABSENT
    need((out['runner'] is not None) == (out['lead'] is not None) == second, 'runner-up availability')
    need(in_domain(metric, out['runner'], case) and difference_in_domain(metric, out['lead'], case), 'runner-up domain')
    line = Line(next(lines), 'S')
    out['line'] = [line.int(1, total) for _ in range(line.count(total))]
    first, last = line.count(total), line.count(total)
    shape, a, b = case['grid']['shape'], case['axis'], case['second']
    need(len(out['line']) == (shape[a - 1] if a else 0) and (first, last) == ((shape[a - 1], shape[b - 1]) if b else (0, 0)),
         'slice size')
    out['plane'] = [[line.int(1, total) for _ in range(last)] for _ in range(first)]
    line.end()
    cells = [o for row in out['plane'] for o in row]
    need(len(set(out['line'])) == len(out['line']) and len(set(cells)) == len(cells), 'slice members')
    return out


def read_case(text, case):
    """Parsed evidence of one case, or None for a declared selection failure."""
    lines, total = iter(text), size(case['grid'])
    try:
        if text == ['N']:
            return None
        line = Line(next(lines), 'R')
        out = {'parent': line.hex(), 'evidence': line.hex(), 'id': line.hex()}
        for name in ('scheduled', 'selected', 'missing', 'distinct', 'mode', 'adjacent', 'changes', 'longest'):
            out[name] = line.count()
        out['rate'], out['used'] = line.ratio(), [line.count() for _ in range(5)]
        line.end()
        need(1 <= out['scheduled'] <= case['days'] and out['selected'] + out['missing'] == out['scheduled'], 'fold counts')
        need(out['changes'] <= out['adjacent'] <= max(0, out['selected'] - 1), 'pair counts')
        chosen = out['selected'] > 0
        need(chosen <= out['longest'] <= out['selected'], 'run length')
        need(chosen <= out['distinct'] <= min(out['selected'], total), 'distinct count')
        #  Some winner can have this count when every other one has at least one selection. That it
        #  is the largest count is a prediction: a program that reports another winner's is wrong, not unreadable.
        need(chosen <= out['mode'] <= out['selected'] - out['distinct'] + chosen, 'mode count')
        need((out['rate'] is not None) == (out['adjacent'] > 0), 'rate availability')
        need(out['rate'] is None or 0 <= out['rate'] <= 1, 'rate range')
        line = Line(next(lines), 'P')
        out['parameters'] = [line.hex() for _ in range(total)]
        line.end()
        need(len(set(out['parameters'])) == total, 'repeated parameter')
        out['folds'] = [read_fold(lines, case, total) for _ in range(out['scheduled'])]
        out['edges'] = [read_transition(next(lines), 'T', case) for _ in range(out['scheduled'] - 1)]
        for edge, before, after in zip(out['edges'], out['folds'], out['folds'][1:]):
            need((edge['status'] > 0) == bool(before['order'] and after['order']), 'gap')
            need(edge['rank'] <= after['eligible'], 'rank outside the ranking')
        need(sum(bool(f['order']) for f in out['folds']) == out['selected'], 'selected folds')
        line = Line(next(lines), 'Q')
        pairs = [(line.hex(), line.int(1)) for _ in range(line.count(total))]
        line.end()
        out['frequency'] = dict(pairs)
        need(len(out['frequency']) == len(pairs) and sum(out['frequency'].values()) == out['selected']
             and set(out['frequency']) <= set(out['parameters']), 'frequencies')
        out['compare'] = read_transition(next(lines), 'C', case)
        need(next(lines, None) is None, 'surplus record')
        return out
    except StopIteration:
        raise Invalid('missing record') from None


# --- expected report ------------------------------------------------------------------

def model(case):
    """Training folds and actual outcomes; None when continuous funding cannot proceed."""
    folds, equity = [], CAPITAL
    for training, testing in windows(case):
        rows, order = ranking(case, case['grid'], training)
        fold = {'rows': rows, 'order': order, 'training': training, 'testing': testing}
        if order:
            entry = equity if case['continuous'] else CAPITAL
            gain = settle(case, code_at(case['grid'], order[0]), testing)[0]
            fold.update(opening=entry * QUANTUM, profit=gain)
            equity += gain // QUANTUM
        elif case['continuous']:
            return None
        folds.append(fold)
    return folds


def expected_fold(case, index, fold, printed, parameters):
    grid, metric, order, rows = case['grid'], case['metric'], fold['order'], fold['rows']
    shape, total = grid['shape'], size(grid)
    first, last = 5 * fold['training'].start + 1, 5 * fold['training'].stop
    out = {'ordinal': index, 'window': [first, first, last, last + 1, last + 1, 5 * fold['testing'].stop],
           'raw': total, 'executed': len(rows), 'excluded': total - len(rows), 'eligible': len(order),
           'tied': sum(rows[o][1] == rows[order[0]][1] for o in order), 'order': order,
           'grid': grid_digest(grid, parameters)}
    if not order:
        return out
    winner, center = order[0], coordinates(shape, order[0])
    #  Exact metrics come from this model. A ratio's decisions use the program's own value,
    #  whose accuracy is judged separately.
    value = {o: printed['values'][o - 1] if metric in RATIO else rows[o][metric] for o in rows}
    near = [ordinal_of(shape, [*center[:axis], center[axis] + step, *center[axis + 1:]])
            for axis in range(len(shape)) for step in (-1, 1) if 1 <= center[axis] + step <= shape[axis]]
    executed = [o for o in near if o in rows]
    eligible = [o for o in executed if not case['filter'] or rows[o][0] >= case['floor'] * QUANTUM]
    usable = [value[o] for o in eligible if value[o] is not None]
    bound = threshold(case)
    settle_down = rounded if metric in RATIO else int
    out.update(winner=winner, parameter=parameters[winner - 1], top=order[:case['k']], opening=fold['opening'],
               profit=fold['profit'], closing=fold['opening'] + fold['profit'], potential=len(near),
               near_executed=len(executed), near_eligible=len(eligible),
               available=sum(value[o] is not None for o in executed), usable=len(usable),
               meeting=sum(v <= bound if case['minimize'] else v >= bound for v in usable),
               minimum=min(usable, default=None), maximum=max(usable, default=None), adverse=None, meeting_fraction=None,
               runner=value[order[1]] if len(order) > 1 else None, lead=None, line=[], plane=[])
    if usable:
        out['meeting_fraction'] = rounded(Fraction(out['meeting'], len(usable)))
        worst = max(usable) - value[winner] if case['minimize'] else value[winner] - min(usable)
        out['adverse'] = settle_down(max(worst, 0))
    if out['runner'] is not None and value[winner] is not None:
        out['lead'] = settle_down(value[winner] - out['runner'])

    def at(**moves):
        return ordinal_of(shape, [moves.get(f'a{i}', c) for i, c in enumerate(center, 1)])
    a, b = case['axis'], case['second']
    if a:
        out['line'] = [at(**{f'a{a}': i}) for i in range(1, shape[a - 1] + 1)]
    if b:
        out['plane'] = [[at(**{f'a{a}': i, f'a{b}': j}) for j in range(1, shape[b - 1] + 1)]
                        for i in range(1, shape[a - 1] + 1)]
    return out


def expected(case, folds, seen):
    grid, k, parameters = case['grid'], case['k'], seen['parameters']
    triples = [(f['rows'], f['order'], grid) for f in folds]
    code = lambda ordinal: code_at(grid, ordinal)  # noqa: E731
    winners = [code(f['order'][0]) if f['order'] else None for f in folds]
    pairs = [(a, b) for a, b in zip(winners, winners[1:]) if a and b]
    longest = run = 0
    for before, now in zip([None, *winners], winners):
        run = 0 if now is None else run + 1 if now == before else 1
        longest = max(longest, run)
    chosen = Counter(parameters[f['order'][0] - 1] for f in folds if f['order'])
    queries = 1 + bool(case['axis']) + bool(case['second'])
    cells = min(k, size(grid)) + 2 * len(grid['shape']) + 2 * case['continuous']
    cells += grid['shape'][case['axis'] - 1] if case['axis'] else 0
    cells += grid['shape'][case['axis'] - 1] * grid['shape'][case['second'] - 1] if case['second'] else 0
    n, changes = len(folds), sum(a != b for a, b in pairs)
    last = windows(case)[-1][0]
    evidence = evidence_digest(case, seen, folds)
    return {
        'scheduled': n, 'selected': sum(chosen.values()), 'missing': n - sum(chosen.values()), 'distinct': len(chosen),
        'mode': max(chosen.values(), default=0), 'adjacent': len(pairs), 'changes': changes, 'longest': longest,
        'rate': rounded(Fraction(changes, len(pairs))) if pairs else None, 'frequency': dict(chosen),
        'used': [n, n * size(grid), n - 1, n * queries, n * cells], 'evidence': evidence,
        'id': digest('market-intraday-parameter-stability-v1', 'CONTINUOUS' if case['continuous'] else 'INDEPENDENT',
                     seen['parent'], evidence),
        'folds': [expected_fold(case, i, f, s, parameters) for i, (f, s) in enumerate(zip(folds, seen['folds'], strict=True), 1)],
        'edges': [transition(a, b, k, True, code, code) for a, b in zip(triples, triples[1:])],
        'compare': transition(triples[0], (*ranking(case, case['variant'], last, 'other_blocked'), case['variant']), k, same_mapping(case),
                              code, lambda o: code_at(case['variant'], o))}


def foresee(case, folds):
    """A correct program's opaque inputs, with stand-in digests, and its whole expected report."""
    def fake(*parts):
        return hashlib.sha256(repr(parts).encode()).hexdigest()
    metric, ordinals = case['metric'], range(1, size(case['grid']) + 1)
    values = [[None if o not in f['rows'] or f['rows'][o][metric] is None
               else rounded(Fraction(f['rows'][o][metric])) if metric in RATIO else f['rows'][o][metric]
               for o in ordinals] for f in folds]
    seen = {'parent': fake('parent', case['shares']), 'parameters': [fake(code_at(case['grid'], o)) for o in ordinals],
            'folds': [{'selection': fake('s', i), 'training': fake('t', i), 'configuration': fake('c', i), 'values': v}
                      for i, v in enumerate(values)]}
    return seen, expected(case, folds, seen)


def differences(want, got, path=''):
    """Names of exact fields that differ; list positions are dropped from the name."""
    if isinstance(want, dict) and path not in ('frequency',):
        for name, value in want.items():
            yield from differences(value, got[name], f'{path}.{name}' if path else name)
    elif isinstance(want, list) and want and isinstance(want[0], dict):
        for a, b in zip(want, got, strict=True):
            yield from differences(a, b, path)
    elif want != got:
        yield path, want, got


def approximate(case, folds, seen):
    """Accuracy of the ratios that are not single correctly rounded divisions."""
    metric = case['metric']
    for fold, printed in zip(folds, seen['folds'], strict=True):
        for ordinal, got in enumerate(printed['values'], 1):
            want = fold['rows'][ordinal][metric] if ordinal in fold['rows'] else None
            yield 'folds.values', want, got, metric not in RATIO or want is None
        if fold['order']:
            yield 'folds.change', Fraction(fold['profit'], fold['opening']), printed['change'], False
            near = expected_fold(case, 0, fold, printed, seen['parameters'])
            if near['usable']:
                shape, center = case['grid']['shape'], coordinates(case['grid']['shape'], near['winner'])
                values = []
                for axis in range(len(shape)):
                    for step in (-1, 1):
                        if 1 <= center[axis] + step <= shape[axis]:
                            o = ordinal_of(shape, [*center[:axis], center[axis] + step, *center[axis + 1:]])
                            if o in fold['order'] and fold['rows'][o][metric] is not None:
                                values.append(Fraction(fold['rows'][o][metric]))
                yield 'folds.mean', sum(values) / len(values), printed['mean'], False


# --- campaign -------------------------------------------------------------------------

def judge_case(case, block):
    """Counts, discrepancies and parsed evidence of one record; raises Invalid."""
    folds, stats = model(case), Counter()
    seen = read_case(block, case)
    need((seen is None) == (folds is None), 'selection failure')
    if seen is None:
        return Counter({'selection failures': 1}), [], None
    need(seen['scheduled'] == len(folds), 'schedule')
    #  Predictions below read the program's metric values, so their presence is settled first.
    for fold, printed in zip(folds, seen['folds'], strict=True):
        need(bool(fold['order']) == bool(printed['order']), 'fold selection')
        need(all((got is not None) == (o in fold['rows'] and fold['rows'][o][case['metric']] is not None)
                 for o, got in enumerate(printed['values'], 1)), 'metric availability')
    found = list(differences(expected(case, folds, seen), seen))
    for name, want, got, exact in approximate(case, folds, seen):
        need((want is None) == (got is None), f'{name} availability')
        stats['exact values' if exact else 'ratios'] += 1
        if want != got if exact else abs(want - got) > TOLERANCE * max(1, abs(want)):
            found.append((name, want, got))
    stats.update({'reports': 1, 'folds': len(folds), 'transitions': len(folds), 'identities': 2 + len(folds)})
    return stats, found, seen


def judge(cases, output, one=judge_case):
    """Compare complete program output with the model and return one summary record."""
    blocks = [block.strip('\n').split('\n') for block in output.split('case\n')[1:]]
    stats, seen_behaviors, kinds, errors, first = Counter(), Counter(), Counter(), [], None
    if not output.startswith('case\n') or len(blocks) != len(cases):
        errors.append(f'{len(blocks)} records for {len(cases)} cases')
    for number, (case, block) in enumerate(zip(cases, blocks), 1):
        try:
            counted, found, seen = one(case, block)
        except Invalid as error:
            errors.append(f'case {number}: {error}')
            continue
        stats.update(counted)
        if seen is None:
            continue
        for name, want, got in found:
            kinds[name] += 1
            first = first or f'case {number} {name}: expected {brief(want)}, observed {brief(got)}'
        cover(case, seen, seen_behaviors)
    return {'cases': len(cases), **stats, 'evidence_errors': len(errors), 'mismatches': sum(kinds.values()),
            'kinds': dict(sorted(kinds.items())), 'first_error': errors[0] if errors else None, 'first': first,
            'behaviors': dict(sorted(seen_behaviors.items()))}


REQUIRED = ('gap', 'incompatible', 'comparable', 'same parameter, other mapping', 'previous winner excluded',
            'previous winner filtered', 'fewer than K', 'disjoint top sets', 'tied objectives', 'excluded neighbor',
            'filtered neighbor', 'unavailable metric', 'no usable neighbor', 'boundary value equal to threshold', 'minimize',
            'negative held-out profit', 'continuous', 'tied modes', 'missing selection', 'singleton axis',
            'negative lead', 'stale mark')


#  Compared fields that a behavior reads. The others depend on the experiment alone.
READS = {'gap': {'status'}, 'incompatible': {'status'}, 'comparable': {'status'},
         'same parameter, other mapping': {'status', 'changed'}, 'previous winner excluded': {'status', 'executed'},
         'previous winner filtered': {'rejected'}, 'fewer than K': {'top'}, 'disjoint top sets': {'status', 'overlap'},
         'tied objectives': {'tied'}, 'excluded neighbor': {'near_executed', 'potential'},
         'filtered neighbor': {'near_eligible', 'near_executed'}, 'no usable neighbor': {'usable'},
         'boundary value equal to threshold': {'minimum', 'maximum'}, 'negative held-out profit': {'profit'},
         'tied modes': {'mode', 'frequency'}, 'missing selection': {'missing'}, 'negative lead': {'lead'},
         'stale mark': {'values'}}


def cover(case, seen, out):
    def note(name, condition):
        out[name] += bool(condition)
    moves = [*seen['edges'], seen['compare']]
    chosen = [f for f in seen['folds'] if f['order']]
    note('gap', any(t['status'] == 0 for t in moves))
    note('incompatible', any(t['status'] == 1 for t in moves))
    note('comparable', any(t['status'] == 2 for t in moves))
    note('same parameter, other mapping', seen['compare']['status'] == 1 and not seen['compare']['changed'])
    note('previous winner excluded', any(t['status'] == 2 and not t['executed'] for t in moves))
    note('previous winner filtered', any(t['rejected'] for t in moves))
    note('fewer than K', any(len(f['top']) < case['k'] for f in chosen))
    note('disjoint top sets', any(t['status'] == 2 and not t['overlap'] for t in moves))
    note('tied objectives', any(f['tied'] > 1 for f in chosen))
    note('excluded neighbor', any(f['near_executed'] < f['potential'] for f in chosen))
    note('filtered neighbor', any(f['near_eligible'] < f['near_executed'] for f in chosen))
    note('unavailable metric', case['metric'] == ABSENT and chosen)
    note('no usable neighbor', any(not f['usable'] for f in chosen))
    note('boundary value equal to threshold', any(threshold(case) in (f['minimum'], f['maximum']) for f in chosen))
    note('minimize', case['minimize'] and chosen)
    note('negative held-out profit', any(f['profit'] < 0 for f in chosen))
    note('continuous', case['continuous'])
    note('tied modes', sum(n == seen['mode'] for n in seen['frequency'].values()) > 1)
    note('missing selection', seen['missing'])
    note('singleton axis', 1 in case['grid']['shape'])
    note('negative lead', any(f['lead'] is not None and f['lead'] < 0 for f in chosen))
    note('stale mark', case['metric'] == 4 and any(v for f in chosen for v in f['values'] if v))


def status(record):
    if record['evidence_errors'] or any(not record['behaviors'].get(name) for name in REQUIRED):
        return 4
    return 3 if record['mismatches'] else 0


def main(binary):
    cases = generate()
    text = '\n'.join(map(encode, cases)) + '\n'
    try:
        run = subprocess.run([binary, 'generated'], input=text, capture_output=True, text=True, errors='replace', timeout=600)
    except subprocess.TimeoutExpired:
        run = subprocess.CompletedProcess(binary, 'timeout', '', '')
    record = judge(cases, run.stdout)
    if run.returncode or run.stderr:
        record['evidence_errors'] += 1
        record['first_error'] = record['first_error'] or f'program status {run.returncode}: {run.stderr[-200:]}'
    record['uncovered'] = [name for name in REQUIRED if not record['behaviors'].get(name)]
    print(json.dumps(record))
    print('ORACLE-COMPLETE', status(record))
    return status(record)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
