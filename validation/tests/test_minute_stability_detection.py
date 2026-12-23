# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the VALIDATION-015 oracle and classifier.

The oracle's own prediction is written in the program's output format, then altered: genuine
wrong values must be reported as exactly their field, and malformed, incomplete, contradictory
or unrepresentable evidence must be rejected alone and beside a genuine discrepancy.
"""
from fractions import Fraction
import hashlib
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).parent))
import minute_stability_detection as detection  # noqa: E402
import minute_stability_oracle as oracle  # noqa: E402


def fake(*parts):
    return hashlib.sha256(repr(parts).encode()).hexdigest()


def ratio(value):
    if value is None:
        return '-'
    if not value:
        return '0 0'
    exponent, part = 0, abs(value)
    while part >= 1:
        part, exponent = part / 2, exponent + 1
    while part < Fraction(1, 2):
        part, exponent = part * 2, exponent - 1
    mantissa = part * 2**64
    assert mantissa.denominator == 1
    return f"{'-' if value < 0 else ''}{mantissa} {exponent}"


def render(case):
    """One record of a correct program."""
    folds = oracle.model(case)
    if folds is None:
        return ['N']
    metric, total = case['metric'], oracle.size(case['grid'])
    show = ratio if metric in oracle.RATIO else lambda v: '-' if v is None else str(v)
    values = [[None if o not in f['rows'] or f['rows'][o][metric] is None
               else oracle.rounded(Fraction(f['rows'][o][metric])) if metric in oracle.RATIO else f['rows'][o][metric]
               for o in range(1, total + 1)] for f in folds]
    seen = {'parent': fake('parent', case['shares']), 'parameters': [fake(oracle.code_at(case['grid'], o)) for o in range(1, total + 1)],
            'folds': [{'selection': fake('s', i), 'training': fake('t', i), 'configuration': fake('c', i), 'values': v}
                      for i, v in enumerate(values)]}
    want = oracle.expected(case, folds, seen)

    def move(tag, t):
        numbers = [t[n] for n in ('status', 'known', 'changed', 'axes', 'manhattan', 'maximum', 'shared', 'left', 'right', 'overlap')]
        return ' '.join(map(str, [tag, *numbers, ratio(t['fraction']), ratio(t['jaccard']), t['rank'], t['executed'], t['rejected']]))
    names = ('scheduled', 'selected', 'missing', 'distinct', 'mode', 'adjacent', 'changes', 'longest')
    out = [' '.join(map(str, ['R', seen['parent'], want['evidence'], want['id'], *(want[n] for n in names), ratio(want['rate']), *want['used']])),
           ' '.join(['P', *seen['parameters']])]
    for f, s, source in zip(want['folds'], seen['folds'], folds):
        out.append(' '.join(map(str, ['F', f['ordinal'], *f['window'], *(f[n] for n in ('raw', 'executed', 'excluded', 'eligible', 'tied')),
                                      int(bool(f['order'])), f['grid'], s['selection'], s['training']])))
        out += [' '.join(map(str, ['O', *f['order']])), ' '.join(['V', *map(show, s['values'])])]
        if f['order']:
            near = [x for x in (f['minimum'], f['maximum']) if x is not None]
            mean = None
            if near:
                mean = next(w for n, w, *_ in oracle.approximate(case, [source], {'folds': [dict(s, change=0, mean=0)], 'parameters': seen['parameters']})
                            if n == 'folds.mean')
            out += [' '.join(map(str, ['W', f['winner'], f['parameter'], s['configuration'], len(f['top']), *f['top']])),
                    ' '.join(map(str, ['H', f['opening'], f['closing'], f['profit'],
                                       ratio(oracle.rounded(Fraction(f['profit'], f['opening'])) if f['opening'] else None)])),
                    ' '.join(map(str, ['L', *(f[n] for n in ('potential', 'near_executed', 'near_eligible', 'available', 'usable', 'meeting')),
                                       show(f['minimum']), show(f['maximum']), ratio(None if mean is None else oracle.rounded(mean)),
                                       show(f['adverse']), ratio(f['meeting_fraction'])])),
                    ' '.join(['D', show(f['runner']), show(f['lead'])]),
                    ' '.join(map(str, ['S', len(f['line']), *f['line'], len(f['plane']), len(f['plane'][0]) if f['plane'] else 0,
                                       *(o for row in f['plane'] for o in row)]))]
    out += [move('T', t) for t in want['edges']]
    out.append(' '.join(map(str, ['Q', len(want['frequency']), *(v for pair in sorted(want['frequency'].items()) for v in pair)])))
    return [*out, move('C', want['compare'])]


CAMPAIGN = oracle.generate()
CLEAN = [render(case) for case in CAMPAIGN]


KNOWN = {}


def remembered(case, block):
    """Judge identical lines of the same case once; every altered record is judged afresh."""
    key = (id(case), tuple(block))
    if key not in KNOWN:
        KNOWN[key] = oracle.judge_case(case, block)
    return KNOWN[key]


def judged(records):
    record = oracle.judge(CAMPAIGN, ''.join('case\n' + '\n'.join(r) + '\n' for r in records), remembered)
    record['uncovered'] = [n for n in oracle.REQUIRED if not record['behaviors'].get(n)]
    code = oracle.status(record)
    return code, json.dumps(record) + f'\nORACLE-COMPLETE {code}\n'


def line_of(record, tag):
    return next((i for i, line in enumerate(record) if line.split()[0] == tag), None)


def first(tag, accept=lambda case, items: True):
    for number, record in enumerate(CLEAN):
        for index, line in enumerate(record):
            if line.split()[0] == tag and accept(CAMPAIGN[number], line.split()):
                return number, index
    raise AssertionError(tag)


def altered(place, change, records=None):
    number, index = place
    records = [list(r) for r in (records or CLEAN)]
    items = records[number][index].split()
    change(items)
    records[number][index] = ' '.join(items)
    return records


def put(position, value):
    def change(items):
        items[position] = str(value(items[position]) if callable(value) else value)
    return change


def up(text):
    return int(text) + 1


COMPARED = first('T', lambda c, t: t[1] == '2' and t[5] != '0' and t[10] == '1')
CHOSEN = first('L', lambda c, t: c['metric'] == 0 and int(t[5]) >= 2 and 0 < int(t[6]) < int(t[5]))
WINNER = first('W')
REPORT = first('R', lambda c, t: t[10] != '0')
GENUINE = {
    'longest run': (REPORT, put(11, lambda v: int(v) - 1 if int(v) > 1 else int(v) + 1), {'longest'}),
    'mode count': (REPORT, put(8, up), {'mode'}),
    'manhattan distance': (COMPARED, put(5, up), {'edges.manhattan'}),
    'shared candidates': (COMPARED, put(7, up), {'edges.shared'}),
    'jaccard last bit': (first('T', lambda c, t: t[1] == '2' and t[10] not in ('0', t[8])),
                         lambda t: t.__setitem__(13, str(int(t[13]) - 1 if int(t[13]) > 2**63 else int(t[13]) + 1)), {'edges.jaccard'}),
    'one more neighbor meets the threshold': (CHOSEN, put(6, up), {'folds.meeting'}),
    'evidence identity': (REPORT, put(2, 'a' * 64), {'evidence'}),
    'report identity': (REPORT, put(3, 'b' * 64), {'id'}),
}
IMPOSSIBLE = {
    'nonnumeric field': (COMPARED, put(5, 'nan')),
    'missing field': (COMPARED, lambda t: t.pop()),
    'surplus field': (COMPARED, lambda t: t.append('0')),
    'leading zero': (COMPARED, put(5, lambda v: '0' + v)),
    'maximum above total movement': (COMPARED, put(6, 99)),
    'overlap above both top sets': (COMPARED, put(10, 9)),
    'unnormalized ratio': (REPORT, put(12, 1)),
    'rounded decimal ratio': (REPORT, put(12, '0.5')),
    'rate without adjacent pairs': (REPORT, put(9, 0)),
    'fold counts': (REPORT, put(5, up)),
    'usable above eligible': (CHOSEN, put(5, 99)),
    'crossed extrema': (CHOSEN, put(7, 10**15)),
    'uppercase digest': (WINNER, put(2, 'A' * 64)),
    'ordinal outside the grid': (WINNER, put(1, 10**4)),
    'held-out equation': (first('H'), put(3, up)),
    'repeated rank': (first('O', lambda c, t: len(t) > 2), put(2, lambda v: 0)),
    'excluded row counted': (first('F'), put(9, up)),
}


class Controls(unittest.TestCase):
    def test_prediction_is_clean(self):
        code, text = judged(CLEAN)
        self.assertEqual(code, 0, text[:2000])
        detection.oracle_clean(code, text)
        with self.assertRaises(detection.NotDetected):
            detection.oracle_detection(code, text, {'mode'})

    def test_reuse_changes_nothing(self):
        place, change, _ = GENUINE['mode count']
        for records in (CLEAN, altered(place, change), CLEAN[:-1]):
            text = ''.join('case\n' + '\n'.join(r) + '\n' for r in records)
            self.assertEqual(oracle.judge(CAMPAIGN, text), oracle.judge(CAMPAIGN, text, remembered))

    def test_genuine_discrepancies_name_their_field(self):
        for name, (place, change, kinds) in GENUINE.items():
            with self.subTest(name):
                code, text = judged(altered(place, change))
                detection.oracle_detection(code, text, kinds)
                with self.assertRaises(detection.NotDetected):
                    detection.oracle_detection(code, text, kinds | {'folds.top'})
                with self.assertRaises(detection.NotDetected):
                    detection.oracle_clean(code, text)

    def rejected(self, records):
        code, text = judged(records)
        self.assertEqual(code, 4, text[:500])
        for kinds in (set(), {'mode'}):
            with self.assertRaises(detection.NotDetected):
                detection.oracle_detection(code, text, kinds)
            #  A driver that reports status 3 for the same evidence earns nothing either.
            with self.assertRaises(detection.NotDetected):
                detection.oracle_detection(3, text.replace('COMPLETE 4', 'COMPLETE 3'), kinds)

    def test_impossible_evidence_is_never_a_detection(self):
        place, change, _ = GENUINE['mode count']
        for name, (where, corruption) in IMPOSSIBLE.items():
            with self.subTest(name):
                self.rejected(altered(where, corruption))
                other = where if where[0] != place[0] else None
                genuine = altered(place, change)
                self.rejected(altered(where, corruption, genuine) if other else
                              [*genuine[:-1], altered(first('R'), put(1, 'x'), None)[first('R')[0]]])

    def test_incomplete_campaigns(self):
        place, change, _ = GENUINE['mode count']
        genuine = altered(place, change)
        self.rejected(genuine[:-1])
        self.rejected([*genuine, genuine[0]])
        self.rejected([['N'] if i == place[0] + 1 and r != ['N'] else r for i, r in enumerate(genuine)])
        self.rejected([r[:-1] if i == WINNER[0] else r for i, r in enumerate(genuine)])

    def test_exit_statuses_and_summaries(self):
        place, change, kinds = GENUINE['mode count']
        code, text = judged(altered(place, change))
        for wrong in (0, 1, 4, -9, 'timeout', None, True):
            with self.assertRaises(detection.NotDetected):
                detection.oracle_detection(wrong, text, kinds)
        record = json.loads(text.splitlines()[0])
        for name, value in (('cases', 599), ('reports', record['reports'] - 1), ('identities', True), ('evidence_errors', 1),
                            ('uncovered', ['gap']), ('mismatches', 2), ('first_error', 'case 1'), ('behaviors', {})):
            with self.assertRaises(detection.NotDetected):
                detection.oracle_detection(code, json.dumps(dict(record, **{name: value})) + '\nORACLE-COMPLETE 3\n', kinds)
        for output in ('', text.splitlines()[0], text + text, 'Traceback (most recent call last):\n' + text):
            with self.assertRaises(detection.NotDetected):
                detection.oracle_detection(code, output, kinds)

    def test_assertions(self):
        good = '\nraised ADA.ASSERTIONS.ASSERTION_ERROR : A modes\n'
        reason = (detection.ASSERTION, 'A modes')
        detection.assertion(1, good, reason)
        for code, text in ((0, good), (-11, good), ('timeout', ''), (1, good.replace('modes', 'mode')), (1, good + good),
                           (1, '\nraised CONSTRAINT_ERROR : A modes\n'), (1, 'error: A modes')):
            with self.assertRaises(detection.NotDetected):
                detection.assertion(code, text, reason)


if __name__ == '__main__':
    unittest.main()
