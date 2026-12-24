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
    TOLERANCE, brief, coordinates, cover, feasible, foresee, generate, model, size)

FAILURE = 'PROGRAM_ERROR'


FIELDS = {'cases', 'reports', 'selection failures', 'folds', 'transitions', 'identities', 'exact values', 'ratios',
          'evidence_errors', 'mismatches', 'kinds', 'first_error', 'first', 'behaviors', 'uncovered'}


def compared(case, folds):
    """Metric values compared exactly, and ratios compared for accuracy, in one report."""
    total, shape = size(case['grid']), case['grid']['shape']
    available = 0 if case['metric'] == ABSENT else sum(len(fold['rows']) for fold in folds)
    ratios = available if case['metric'] in RATIO else 0
    exact = total * len(folds) - ratios
    for fold in folds:
        if fold['order']:
            #  One held-out return, and one mean when an immediate neighbor is usable.
            center = coordinates(shape, fold['order'][0])
            near = [o for o in fold['order'] if sum(abs(a - b) for a, b in zip(coordinates(shape, o), center)) == 1]
            ratios += 1 + bool(near and case['metric'] != ABSENT)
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


#  Inclusive bounds of a ratio; None is unbounded.
Within = namedtuple('Within', 'low high')
#  One comparison that can fail: the field, the model's value, what the evidence rules admit (integers,
#  a ratio's bounds, or None for digests and lists), whether the expected value uses the program's own
#  numbers, and whether it is judged within the oracle's tolerance.
Place = namedtuple('Place', 'path want allowed opaque close')
DIGESTS = ('evidence', 'id', 'grid', 'parameter')
#  Decided from the program's own ratios, so the expected value is not the model's.
DERIVED = ('minimum', 'maximum', 'adverse', 'meeting', 'meeting_fraction', 'runner', 'lead')
#  A value that can be absent, and the field of the same record that its presence follows.
FOLLOWS = {'rate': 'adjacent', 'fraction': 'status', 'jaccard': 'status', 'runner': 'eligible', 'lead': 'eligible',
           **dict.fromkeys(('minimum', 'maximum', 'adverse', 'meeting_fraction'), 'usable')}
NUMBER = r'-?[0-9]{1,40}(/[0-9]{1,40})?|(about )?-?[0-9]{1,20}\*2\*\*-?[0-9]{1,5}'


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
        return Within(-1, None), Within(0, None), Within(None, None)
    if metric in MONEY:
        return span(0 if metric else -CAPITAL * QUANTUM, EXACT_MONEY[1]), span(*MONEY_DIFFERENCE), span(*MONEY_CHANGE)
    return span(0, count), span(0, count), span(-count, count)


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

    def add(path, domains, name, value):
        allowed = domains.get(name, ())
        if path in kinds and (allowed is None or isinstance(allowed, Within) or allowed and not value == allowed[0] == allowed[-1]):
            out.append(Place(path, value, allowed, name in (*DIGESTS, 'frequency') or case['metric'] in RATIO and name in DERIVED,
                             name in ('change', 'mean') or name == 'values' and case['metric'] in RATIO))

    def record(prefix, domains, fields):
        for name, value in fields.items():
            add(prefix + name, domains, name, value)

    def wrong(prefix):
        return lambda name: prefix + name in kinds
    record('', report_domains(case, want, wrong('')), {n: v for n, v in want.items() if n not in ('folds', 'edges', 'compare')})
    for fold in want['folds']:
        record('folds.', fold_domains(case, fold, wrong('folds.')), fold)
    for edge in want['edges']:
        record('edges.', move_domains(case, edge, wrong('edges.'), True), edge)
    record('compare.', move_domains(case, want['compare'], wrong('compare.'), False), want['compare'])
    ratios = {'values': metric_domains(case)[0], 'change': Within(-1, None), 'mean': Within(None, None)}
    for fold, printed in zip(folds, want['folds']):
        for ordinal in sorted(fold['rows']):
            if case['metric'] != ABSENT:
                add('folds.values', ratios, 'values', fold['rows'][ordinal][case['metric']])
        if fold['order']:
            add('folds.change', ratios, 'change', Fraction(fold['profit'], fold['opening']))
            if printed['usable']:
                shape = case['grid']['shape']
                center = coordinates(shape, fold['order'][0])
                near = [fold['rows'][o][case['metric']] for o in fold['order']
                        if sum(abs(a - b) for a, b in zip(coordinates(shape, o), center)) == 1]
                add('folds.mean', ratios, 'mean', sum(map(Fraction, near)) / len(near))
    return out


def number_of(text):
    """The number that the oracle's bounded text shows."""
    base, power, exponent = text.removeprefix('about ').partition('*2**')
    return Fraction(base) * Fraction(2) ** int(exponent) if power else Fraction(base)


def fits(place, kinds, left, right):
    """Whether PLACE can be described as expected LEFT, observed RIGHT."""
    prefix, dot, name = place.path.rpartition('.')
    if left == right:
        return False
    if name in DIGESTS:
        return all(re.fullmatch('[0-9a-f]{64}', text) for text in (left, right))
    if name == 'frequency':
        entry = "'[0-9a-f]{64}': [1-9][0-9]{0,8}"
        return all(re.fullmatch(rf'\{{{entry}(, {entry})*\}}', text) for text in (left, right))
    if not re.fullmatch(f'None|{NUMBER}', left) if place.opaque else left != brief(place.want):
        return False
    if right == 'None':
        return name in FOLLOWS and prefix + dot + FOLLOWS[name] in kinds
    if place.allowed is None:
        return bool(re.fullmatch(r'\[[0-9, \[\]]*\]', right))
    if not isinstance(place.allowed, Within):
        return bool(re.fullmatch('0|-?[1-9][0-9]{0,38}', right)) and int(right) in place.allowed
    if not re.fullmatch(NUMBER, right) or re.search('/0+$', right):
        return False
    value, (low, high) = number_of(right), place.allowed
    return ((low is None or value >= low) and (high is None or value <= high)
            and not (place.close and abs(value - place.want) <= TOLERANCE * max(1, abs(place.want))))


def following(number, path, left, right, kinds):
    """Places of the first wrong report from its first discrepancy on; the ones before it were right."""
    there = places(number, kinds) if number in reports() else []
    index = next((i for i, place in enumerate(there) if place.path == path and fits(place, kinds, left, right)), None)
    if index is None:
        raise NotDetected(f'case {number} cannot report {path}: expected {left[:200]}, observed {right[:200]}')
    return there[index:]


def mode_changes(number, place, observed=None):
    """Least and greatest change of the tied-mode count by a wrong mode count of one report."""
    counts = list(reports()[number].want['frequency'].values())
    values = [v for v in place.allowed if v != place.want] if observed is None else [observed]
    changes = [(counts.count(v) > 1) - (counts.count(place.want) > 1) for v in values]
    return min(changes), max(changes)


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
        read = {kind for kind in kinds if kind.rpartition('.')[2] in READS.get(behavior, ())}
        change, budget = count - foreseen()[behavior], sum(kinds[kind] for kind in read)
        able = {n: found for n, there in room.items() if (found := [place for place in there if place.path in read])}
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
            #  A report shows a behavior or not, and only a wrong field that the behavior reads can change that.
            fewer = sum(bool(reports()[n].shown[behavior]) for n in able)
            more = len(able) - fewer
        low, high = settled - min(budget, fewer), settled + min(budget, more)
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
