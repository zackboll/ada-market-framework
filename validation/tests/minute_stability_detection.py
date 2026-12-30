# SPDX-License-Identifier: Apache-2.0
"""Detection classifier for the VALIDATION-015 mutation campaign.

Every count of a complete campaign is derived from the generator and the model, not from the
program. A mutant is detected only by the directed program stopping with exactly the declared GNAT
exception and message, or by an oracle report whose evidence is complete and valid and whose
discrepancies are exactly the declared fields. Build failures, signals, timeouts, tracebacks,
other messages and invalid, incomplete or miscounted evidence are never detections, also not
beside a genuine discrepancy. The assertion rule is VALIDATION-013's, unchanged.

A summary must also be one that some program could cause. The generator and model give every place
where a field is compared, and the oracle's evidence rules say which wrong values can reach that
comparison. Discrepancies are bounded by those places, from the first reported one onward, and
behavior counts by what those discrepancies can change. No observed mutant output is used.

The oracle admits any ratio within its tolerance and decides from the printed one. Two behaviors read
such decisions, so their counts are bounded by what admitted roundings can show; all others are exact.
"""
from collections import Counter, namedtuple
from fractions import Fraction
from functools import lru_cache
import json
import re
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_benchmarks_detection import ASSERTION, NotDetected, assertion  # noqa: E402,F401
from minute_stability_oracle import (  # noqa: E402
    ABSENT, AMOUNT, CAPITAL, CASES, EXACT_MONEY, MONEY, MONEY_CHANGE, MONEY_DIFFERENCE, QUANTUM, RATIO, READS, REQUIRED,
    TOLERANCE, brief, coordinates, cover, feasible, foresee, generate, model, rounded, size, threshold)

FAILURE = 'PROGRAM_ERROR'


FIELDS = {'cases', 'reports', 'selection failures', 'folds', 'transitions', 'identities', 'exact values', 'ratios',
          'evidence_errors', 'mismatches', 'kinds', 'first_error', 'first', 'behaviors', 'uncovered'}


def neighbors(case, fold):
    """Eligible candidates one step from the winner."""
    shape = case['grid']['shape']
    center = coordinates(shape, fold['order'][0])
    return [o for o in fold['order'] if sum(abs(a - b) for a, b in zip(coordinates(shape, o), center)) == 1]


def compared(case, folds):
    """Metric values compared exactly, and ratios compared for accuracy, in one report."""
    total = size(case['grid'])
    available = 0 if case['metric'] == ABSENT else sum(len(fold['rows']) for fold in folds)
    ratios = available if case['metric'] in RATIO else 0
    exact = total * len(folds) - ratios
    for fold in folds:
        if fold['order']:
            #  One held-out return, and one mean when an immediate neighbor is usable.
            ratios += 1 + bool(case['metric'] != ABSENT and neighbors(case, fold))
    return exact, ratios


@lru_cache(maxsize=1)
def required():
    """Counts that a complete campaign must report, derived without the program."""
    cases = generate()
    folds = [model(case) for case in cases]
    done = [f for f in folds if f is not None]
    counts = [compared(case, f) for case, f in zip(cases, folds) if f is not None]
    return {'cases': CASES, 'reports': len(done), 'selection failures': len(folds) - len(done),
            'folds': sum(map(len, done)), 'transitions': sum(map(len, done)),
            'identities': sum(2 + len(f) for f in done), 'evidence_errors': 0,
            'exact values': sum(exact for exact, _ in counts), 'ratios': sum(ratios for _, ratios in counts)}


#  One report of a correct program: its case, training folds, whole prediction and shown behaviors.
Report = namedtuple('Report', 'case folds want shown')


@lru_cache(maxsize=1)
def reports():
    """Every report of a correct program by one-based case number; selection failures have none."""
    out = {}
    for number, case in enumerate(generate(), 1):
        folds = model(case)
        if folds is not None:
            seen, want = foresee(case, folds)
            shown = Counter()
            cover(case, dict(want, folds=[dict(f, values=s['values']) for f, s in zip(want['folds'], seen['folds'])]), shown)
            out[number] = Report(case, folds, want, shown)
    return out


@lru_cache(maxsize=1)
def foreseen():
    """How many reports show each required behavior when the program is correct."""
    out = Counter()
    for report in reports().values():
        out.update(report.shown)
    return out


#  Inclusive bounds of a ratio.
Within = namedtuple('Within', 'low high')
#  Every printed ratio is zero or has a 64-bit mantissa and one of these binary exponents. A difference of
#  two can lie one binade above them, or as far below as their last place.
EXPONENTS, DIFFERENCE_EXPONENTS = range(-16381, 16385), range(-16381 - 63, 16386)
LARGEST = Fraction(2) ** EXPONENTS[-1]
#  One comparison that can fail: the field, the model's value, what the evidence rules admit (integers,
#  a ratio's bounds, or None for digests and lists), what the oracle can expect instead of the model's
#  value because it uses the program's own ratios (None: nothing), and whether it is judged within the
#  oracle's tolerance.
Place = namedtuple('Place', 'path want allowed expect close')
DIGESTS = ('evidence', 'id', 'grid', 'parameter')
#  Behaviors decided from the program's own ratios.
BOUNDARY, NEGATIVE_LEAD = 'boundary value equal to threshold', 'negative lead'
#  A value that can be absent, and the field of the same record that its presence follows.
FOLLOWS = {'rate': 'adjacent', 'fraction': 'status', 'jaccard': 'status', 'runner': 'eligible', 'lead': 'eligible',
           **dict.fromkeys(('minimum', 'maximum', 'adverse', 'meeting_fraction'), 'usable')}
NUMBER = r'(-?[0-9]{1,40})(?:/([0-9]{1,40})|\*2\*\*(-?[0-9]{1,5}))?'


def span(low, high):
    return range(low, high + 1)


@lru_cache(maxsize=None)
def movements(shape):
    longest = max(shape)
    return [move for move in ((a, d, m) for a in range(len(shape) + 1) for d in range(sum(shape)) for m in range(longest))
            if feasible(shape, *move)]


def report_domains(case, want, wrong):
    """Fields of one report that can be wrong in valid evidence, and their admitted integers. Fields left
    out are settled by the evidence rules. WRONG tells which other fields may be wrong too; the rest
    have the model's value. A domain may be too wide where rules interact, never too narrow."""
    n, total, some = want['selected'], size(case['grid']), int(want['selected'] > 0)
    pairs = max(0, n - 1)
    out = {'distinct': span(some, min(n, total)), 'mode': span(some, n - (some if wrong('distinct') else want['distinct']) + some),
           'adjacent': span(0, pairs), 'changes': span(0, pairs if wrong('adjacent') else want['adjacent']),
           'longest': span(some, n), 'used': None, 'evidence': None, 'id': None}
    if want['adjacent'] or pairs and wrong('adjacent'):
        out['rate'] = Within(0, 1)
    if some and total > 1:
        out['frequency'] = None
    return out


def metric_domains(case):
    """What a value, an adverse difference and a lead of the diagnostic metric can be."""
    metric, count = case['metric'], 5 * case['days']
    if metric in (7, 8):
        return Within(0, 1), Within(0, 1), Within(-1, 1)
    if metric in RATIO:
        return Within(-1, LARGEST), Within(0, 2 * LARGEST), Within(-2 * LARGEST, 2 * LARGEST)
    if metric in MONEY:
        return span(0 if metric else -CAPITAL * QUANTUM, EXACT_MONEY[1]), span(*MONEY_DIFFERENCE), span(*MONEY_CHANGE)
    return span(0, count), span(0, count), span(-count, count)


def derived(case, fold, wrong_values=False):
    """What the oracle can expect of the fields that it derives from the program's own ratios. Each ratio is
    within the oracle's tolerance of the model's, or only in its domain if values may be wrong."""
    if case['metric'] not in RATIO or case['metric'] == ABSENT or not fold['order']:
        return {}
    domain = metric_domains(case)[0]

    def printed(ordinal):
        want = Fraction(fold['rows'][ordinal][case['metric']])
        margin = TOLERANCE * max(1, abs(want))
        return domain if wrong_values else Within(max(domain.low, want - margin), min(domain.high, want + margin))
    out, winner = {}, printed(fold['order'][0])
    if len(fold['order']) > 1:
        out['runner'] = runner = printed(fold['order'][1])
        out['lead'] = Within(rounded(winner.low - runner.high), rounded(winner.high - runner.low))
    near = [printed(ordinal) for ordinal in neighbors(case, fold)]
    if near:
        least, most = (Within(pick(v.low for v in near), pick(v.high for v in near)) for pick in (min, max))
        worst = ((most.low - winner.high, most.high - winner.low) if case['minimize'] else
                 (winner.low - least.high, winner.high - least.low))
        bound = threshold(case)
        certain, possible = ((sum(v.high <= bound for v in near), sum(v.low <= bound for v in near)) if case['minimize'] else
                             (sum(v.low >= bound for v in near), sum(v.high >= bound for v in near)))
        out.update(minimum=least, maximum=most, adverse=Within(*(rounded(max(w, 0)) for w in worst)), meeting=span(certain, possible),
                   meeting_fraction=[rounded(Fraction(n, len(near))) for n in span(certain, possible)])
    return out


@lru_cache(maxsize=1)
def roundings():
    """Reports that show each ratio-dependent behavior under some admitted roundings and not under others."""
    out = {BOUNDARY: set(), NEGATIVE_LEAD: set()}
    for number, (case, folds, *_) in reports().items():
        ranges, bound = [derived(case, fold) for fold in folds], threshold(case)
        leads = [r['lead'] for r in ranges if 'lead' in r]
        if any(lead.low < 0 for lead in leads) and all(lead.high >= 0 for lead in leads):
            out[NEGATIVE_LEAD].add(number)
        ends = [r[name] for r in ranges if 'minimum' in r for name in ('minimum', 'maximum')]
        if any(end.low <= bound <= end.high for end in ends) and all(end.low < end.high for end in ends):
            out[BOUNDARY].add(number)
    return out


def fold_domains(case, want, wrong):
    metric, total, shape = case['metric'], size(case['grid']), case['grid']['shape']
    chosen = int(bool(want['order']))
    out = {'ordinal': span(1, case['days']), 'window': None, 'grid': None}
    #  Available metric values settle which candidates executed, and both counts make up the grid.
    executed = total if metric == ABSENT else want['executed']
    if metric == ABSENT and wrong('executed') and wrong('excluded'):
        out.update(executed=span(chosen, total), excluded=span(0, total - chosen))
    if not chosen:
        return out
    value, adverse, lead = metric_domains(case)
    #  The ranking is printed with as many members as are counted eligible.
    resized = wrong('eligible') and wrong('order')
    eligible = executed if resized else want['eligible']
    if resized:
        out['eligible'] = span(1, executed)
    out.update(tied=span(1, eligible), winner=span(1, total), parameter=None)
    if sum(map(wrong, ('opening', 'closing', 'profit'))) > 1:
        out.update(opening=span(1, AMOUNT[1]), closing=span(0, AMOUNT[1]), profit=span(*AMOUNT))
    #  Neighbor counts are nested, so one that is right bounds those below and above it.
    near = sum(min(2, extent - 1) for extent in shape)
    limit = {'potential': near, 'near_executed': executed - 1, 'near_eligible': eligible - 1}
    nested = {'usable': ('near_eligible', 'available', 'near_executed', 'potential'), 'near_eligible': ('near_executed', 'potential'),
              'available': ('near_executed', 'potential'), 'near_executed': ('potential',), 'potential': ()}
    for name, above in nested.items():
        below = [n for n, others in nested.items() if name in others and not wrong(n)]
        out[name] = span(max((want[n] for n in below), default=0),
                         min(near, *(limit.get(n, near) for n in (name, *above)), *(want[n] for n in above if not wrong(n))))
    out['meeting'] = span(0, near if wrong('usable') else want['usable'])
    if total > 1:
        out.update(order=None, top=None, **{n: None for n, axis in (('line', 'axis'), ('plane', 'second')) if case[axis]})
    if want['usable'] or wrong('usable'):
        out.update(minimum=value, maximum=value, adverse=adverse, meeting_fraction=Within(0, 1))
    if metric != ABSENT and eligible > 1:
        out.update(runner=value, lead=lead)
    return out


def move_domains(case, want, wrong, edge):
    """A transition between two printed folds has a gap exactly when one of them has no winner."""
    if edge and not want['status']:
        return {}
    total, unsettled = size(case['grid']), wrong('status')
    out = {'status': span(1 if edge else 0, 2)}
    if want['known'] or unsettled:
        out['changed'] = span(0, 1)
    if not edge and unsettled:
        out['known'] = span(0, 1)
    if want['status'] != 2 and not unsettled:
        return out
    #  Combinations that agree with every field that is right.
    def joint(names, combinations):
        kept = [c for c in combinations if all(wrong(n) or want[n] == v for n, v in zip(names, c))]
        out.update({name: sorted({c[i] for c in kept}) for i, name in enumerate(names)})
    joint(('axes', 'manhattan', 'maximum'), movements(tuple(case['grid']['shape'])))
    joint(('rank', 'executed', 'rejected'), [(0, 0, 0), (0, 1, 1), *((rank, 1, 0) for rank in span(1, total))])
    low = 0 if unsettled else 1
    least, most = 0, total
    if not unsettled:
        least = 0 if wrong('left') or wrong('right') else max(0, want['left'] + want['right'] - total)
        most = min([total, *(want[n] for n in ('left', 'right', 'shared') if not wrong(n))])
    out.update(shared=span(0 if unsettled or wrong('overlap') else want['overlap'], total), left=span(low, total),
               right=span(low, total), overlap=span(least, most), fraction=Within(0, 1), jaccard=Within(0, 1))
    return out


@lru_cache(maxsize=None)
def places(number, kinds):
    """Comparisons of report NUMBER that can fail when only fields of KINDS are wrong, in the oracle's order."""
    case, folds, want, _ = reports()[number]
    out = []

    def add(path, domains, name, value, expect=None):
        allowed = domains.get(name, ())
        if path in kinds and (allowed is None or isinstance(allowed, Within) or allowed and not value == allowed[0] == allowed[-1]):
            out.append(Place(path, value, allowed, expect,
                             name in ('change', 'mean') or name == 'values' and case['metric'] in RATIO))

    def record(prefix, domains, fields, expect={}):
        for name, value in fields.items():
            add(prefix + name, domains, name, value, expect.get(name))

    def wrong(prefix):
        return lambda name: prefix + name in kinds
    record('', report_domains(case, want, wrong('')), {n: v for n, v in want.items() if n not in ('folds', 'edges', 'compare')})
    for fold, printed in zip(folds, want['folds']):
        record('folds.', fold_domains(case, printed, wrong('folds.')), printed, derived(case, fold, 'folds.values' in kinds))
    for edge in want['edges']:
        record('edges.', move_domains(case, edge, wrong('edges.'), True), edge)
    record('compare.', move_domains(case, want['compare'], wrong('compare.'), False), want['compare'])
    ratios = {'values': metric_domains(case)[0], 'change': Within(-1, LARGEST), 'mean': Within(-LARGEST, LARGEST)}
    for fold, printed in zip(folds, want['folds']):
        for ordinal in sorted(fold['rows']):
            if case['metric'] != ABSENT:
                add('folds.values', ratios, 'values', fold['rows'][ordinal][case['metric']])
        if fold['order']:
            add('folds.change', ratios, 'change', Fraction(fold['profit'], fold['opening']))
            if printed['usable']:
                near = [fold['rows'][o][case['metric']] for o in neighbors(case, fold)]
                add('folds.mean', ratios, 'mean', sum(map(Fraction, near)) / len(near))
    return out


def number_of(text):
    """The number that TEXT shows, or None unless it is written exactly as the oracle writes that number."""
    match = re.fullmatch(NUMBER, text)
    if match is None or match[2] and not int(match[2]):
        return None
    value = Fraction(int(match[1]), int(match[2] or 1)) * Fraction(2) ** int(match[3] or 0)
    return value if brief(value) == text else None


def representable(value, exponents=EXPONENTS):
    """Whether VALUE is zero or has a 64-bit mantissa and one of EXPONENTS."""
    top, bottom = abs(value.numerator), value.denominator
    return not top or (bottom & (bottom - 1) == 0 and (top // (top & -top)).bit_length() <= 64
                       and top.bit_length() - bottom.bit_length() + 1 in exponents)


def admitted(text, allowed, exponents=EXPONENTS):
    """The number that TEXT shows if ALLOWED has it: a ratio's bounds, integers, or a list of ratios."""
    value = number_of(text)
    if value is None:
        return None
    if isinstance(allowed, Within):
        return value if representable(value, exponents) and allowed.low <= value <= allowed.high else None
    #  A range searches one by one for a non-integer, even when no element can equal it.
    if isinstance(allowed, range):
        return value if value.denominator == 1 and value.numerator in allowed else None
    return value if value in allowed else None


def frequencies(text):
    """The winners' selection counts that TEXT shows, or None."""
    entry = "'([0-9a-f]{64})': ([1-9][0-9]{0,8})"
    if not re.fullmatch(rf'\{{{entry}(, {entry})*\}}', text):
        return None
    pairs = re.findall(entry, text)
    out = {name: int(count) for name, count in pairs}
    return out if len(out) == len(pairs) else None


def listed(name, case, want, resized, text):
    """Whether TEXT is a list other than WANT that the evidence rules admit for field NAME."""
    if not re.fullmatch(r'\[[0-9, \[\]]*\]', text):
        return False
    try:
        got = json.loads(text)
    except (ValueError, RecursionError):
        return False
    if name == 'plane':
        if [type(row) is list and len(row) for row in got] != [len(row) for row in want]:
            return False
        cells = [cell for row in got for cell in row]
    else:
        cells = got
    if any(type(cell) is not int for cell in cells) or str(got) != text or got == want:
        return False
    if name == 'used':
        return len(got) == len(want) and max(got) <= 10**6
    if name == 'window':
        if len(got) != len(want) or not all(1 <= release <= 5 * case['days'] for release in got):
            return False
        start, first, last, replay, begin, end = got
        return start <= first <= last < begin <= end and replay <= begin
    return (cells and len(set(cells)) == len(cells) and all(1 <= cell <= size(case['grid']) for cell in cells)
            and (name == 'plane' or name == 'top' or name == 'order' and resized or len(got) == len(want)))


def fits(place, case, kinds, left, right):
    """Whether PLACE can be described as expected LEFT, observed RIGHT."""
    prefix, dot, name = place.path.rpartition('.')
    if left == right:
        return False
    if name in DIGESTS:
        return all(re.fullmatch('[0-9a-f]{64}', text) for text in (left, right))
    if name == 'frequency':
        #  Parameter digests are the program's; the counts, in order of first selection, are the model's.
        want, got = frequencies(left), frequencies(right)
        return (None not in (want, got) and want != got and list(want.values()) == list(place.want.values())
                and len(got) <= size(case['grid']) and sum(got.values()) == sum(want.values()))
    if place.expect is None:
        if left != brief(place.want):
            return False
        expected = place.want
    else:
        expected = admitted(left, place.expect, DIFFERENCE_EXPONENTS if name in ('adverse', 'lead') else EXPONENTS)
        if expected is None:
            return False
    if right == 'None':
        return name in FOLLOWS and prefix + dot + FOLLOWS[name] in kinds
    if place.allowed is None:
        return bool(listed(name, case, place.want, prefix + dot + 'eligible' in kinds, right))
    observed = admitted(right, place.allowed)
    return (observed is not None and observed != expected
            and not (place.close and abs(observed - expected) <= TOLERANCE * max(1, abs(expected))))


def following(number, path, left, right, kinds):
    """Places of the first wrong report from its first discrepancy on; the ones before it were right."""
    there = places(number, kinds) if number in reports() else []
    index = next((i for i, place in enumerate(there)
                  if place.path == path and fits(place, reports()[number].case, kinds, left, right)), None)
    if index is None:
        raise NotDetected(f'case {number} cannot report {path}: expected {left[:200]}, observed {right[:200]}')
    return there[index:]


def mode_changes(number, place, observed=None):
    """Least and greatest change of the tied-mode count by a wrong mode count of one report."""
    counts = list(reports()[number].want['frequency'].values())
    values = [v for v in place.allowed if v != place.want] if observed is None else [observed]
    changes = [(counts.count(v) > 1) - (counts.count(place.want) > 1) for v in values]
    return min(changes), max(changes)


def read_by(behavior, case):
    """Fields of a report of CASE whose wrong value can change BEHAVIOR."""
    own = behavior in roundings() and case['metric'] in RATIO
    #  The oracle derives leads and extrema from the printed ratios, so a wrong ratio changes them unreported.
    return READS.get(behavior, set()) | ({'values'} if own else set())


def explained(kinds, first, behaviors):
    """Refuse discrepancies, a first discrepancy or behavior counts that no program could cause together."""
    room, number, path, right = {}, 0, None, None
    if kinds:
        named = re.fullmatch(r'case ([1-9][0-9]{0,8}) ([a-z_.]+): expected (.+), observed (.+)', first) if type(first) is str else None
        if named is None or named[2] not in kinds:
            raise NotDetected(f'first discrepancy {str(first)[:300]!r} of {kinds!r}')
        number, path, right = int(named[1]), named[2], named[4]
        fields = frozenset(kinds)
        room = {number: following(number, path, named[3], right, fields),
                **{later: places(later, fields) for later in reports() if later > number}}
        limits = Counter(place.path for there in room.values() for place in there)
        excess = {kind: (count, limits[kind]) for kind, count in kinds.items() if count > limits[kind]}
        if excess:
            raise NotDetected(f'more discrepancies than comparisons that can fail {excess!r}')
    for behavior, count in behaviors.items():
        able = {}
        for n, there in room.items():
            names = read_by(behavior, reports()[n].case)
            found = [place for place in there if place.path.rpartition('.')[2] in names]
            if found:
                able[n] = found
        read = {place.path for there in able.values() for place in there}
        change, budget = count - foreseen()[behavior], sum(kinds[kind] for kind in read)
        settled = 0
        if read == {'mode'}:
            #  A report has one mode count, and the first wrong one is known, so its effect is too.
            effects = {n: mode_changes(n, there[0]) for n, there in able.items()}
            if path == 'mode':
                settled, _ = mode_changes(number, able[number][0], int(right))
                budget -= 1
                del effects[number]
            fewer, more = (sum(low < 0 for low, _ in effects.values()), sum(high > 0 for _, high in effects.values()))
        else:
            #  A report shows a behavior or not, and only a wrong field that the behavior reads can change that,
            #  or another admitted rounding, which is no discrepancy.
            free = roundings().get(behavior, set())
            fewer = sum(bool(reports()[n].shown[behavior]) for n in able if n not in free)
            more = sum(not reports()[n].shown[behavior] for n in able if n not in free)
        low, high = settled - min(budget, fewer), settled + min(budget, more)
        for n in roundings().get(behavior, ()):
            low, high = (low - 1, high) if reports()[n].shown[behavior] else (low, high + 1)
        if not low <= change <= high:
            raise NotDetected(f'behavior {behavior!r} {count} differs from the model by {change}, explained {low} to {high}')


def unique(pairs):
    """A JSON object without repeated names."""
    out = dict(pairs)
    if len(out) != len(pairs):
        raise ValueError(f'repeated name among {[str(name)[:40] for name, _ in pairs][:40]}')
    return out


def report(returncode, stdout, status):
    """The single complete record of a run that must have ended with STATUS."""
    if type(returncode) is not int or returncode != status:
        raise NotDetected(f'oracle exit status {returncode!r}, expected {status}: {stdout[-300:]!r}')
    lines = stdout.splitlines()
    if len(lines) != 2 or lines[1] != f'ORACLE-COMPLETE {status}':
        raise NotDetected(f'incomplete oracle output: {lines[-1:]!r}')
    try:
        record = json.loads(lines[0], object_pairs_hook=unique)
    except (ValueError, RecursionError) as error:
        raise NotDetected(f'malformed oracle output: {error}') from error
    if not isinstance(record, dict) or set(record) != FIELDS:
        raise NotDetected('malformed oracle output')
    wrong = {name: record.get(name) for name, count in required().items()
             if type(record.get(name)) is not int or record[name] != count}
    if wrong or record.get('uncovered') != [] or record.get('first_error') is not None:
        raise NotDetected(f"evidence {wrong} uncovered {record.get('uncovered')} first {record.get('first_error')}")
    behaviors = record.get('behaviors')
    if not isinstance(behaviors, dict) or set(behaviors) != set(REQUIRED) or \
            any(type(n) is not int or not 1 <= n <= record['reports'] for n in behaviors.values()):
        raise NotDetected(f'uncovered or malformed behaviors {behaviors!r}')
    kinds = record.get('kinds')
    if not isinstance(kinds, dict) or any(type(n) is not int or n < 1 for n in kinds.values()) \
            or type(record.get('mismatches')) is not int or sum(kinds.values()) != record['mismatches']:
        raise NotDetected(f'malformed discrepancies {kinds!r}')
    if (status == 3) != bool(kinds) or not kinds and record['first'] is not None:
        raise NotDetected(f"status {status} with discrepancies {kinds!r}, first {record['first']!r}")
    explained(kinds, record['first'], behaviors)
    return record


def oracle_clean(returncode, stdout):
    return report(returncode, stdout, 0)


def oracle_detection(returncode, stdout, kinds):
    record = report(returncode, stdout, 3)
    if set(record['kinds']) != set(kinds):
        raise NotDetected(f"discrepancies {sorted(record['kinds'])}, expected {sorted(kinds)}")
    return f"{record['mismatches']} discrepancies in {', '.join(sorted(kinds))}; first {record['first']}"
