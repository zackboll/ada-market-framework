# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the VALIDATION-015 oracle and classifier.

The oracle's own prediction is written in the program's output format, then altered: genuine
wrong values must be reported as exactly their field, and malformed, incomplete, contradictory
or unrepresentable evidence must be rejected alone and beside a genuine discrepancy.
"""
from fractions import Fraction
import json
from pathlib import Path
import sys
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).parent))
import minute_stability_detection as detection  # noqa: E402
import minute_stability_oracle as oracle  # noqa: E402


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
    metric = case['metric']
    show = ratio if metric in oracle.RATIO else lambda v: '-' if v is None else str(v)
    seen, want = oracle.foresee(case, folds)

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


def altered(edits, records=None):
    """Copies of RECORDS, by default the clean ones, with each (place, change) applied."""
    records = [list(r) for r in (records or CLEAN)]
    for (number, index), change in edits:
        items = records[number][index].split()
        change(items)
        records[number][index] = ' '.join(items)
    return records


def put(position, value):
    def change(items):
        items[position] = str(value(items[position]) if callable(value) else value)
    return change


def swap(i, j):
    def change(items):
        items[i], items[j] = items[j], items[i]
    return change


def up(text):
    return int(text) + 1


def down(text):
    return int(text) - 1


def last_bit(position):
    """Move a normalized ratio by one unit in the last place, away from the binade's ends."""
    return put(position, lambda v: int(v) - 1 if int(v) > 2**63 else int(v) + 1)


def total(case):
    return oracle.size(case['grid'])


def number(items, *positions):
    return [int(items[p]) for p in positions]


def spare_movement(case, t):
    """Whether one more step is still a possible Manhattan distance."""
    axes, manhattan, maximum = number(t, 4, 5, 6)
    return manhattan < min(axes * maximum, sum(case['grid']['shape']) - len(case['grid']['shape']))


def lose_winner(place):
    """Remove the first winner's value from its V record."""
    case, record = CAMPAIGN[place[0]], CLEAN[place[0]]
    winner = int(record[line_of(record, 'W')].split()[1])

    def change(items):
        step, index = 2 if case['metric'] in oracle.RATIO else 1, 1
        for _ in range(winner - 1):
            index += 1 if items[index] == '-' else step
        items[index:index + step] = ['-']
    return change


def foreign_key(items):
    items[2] = 'f' * 64


def repeated_key(items):
    items[4] = items[2]


MONEY, FALLS = (lambda c: c['metric'] == 0), (lambda c: c['metric'] in (7, 8))
COMPARED = first('T', lambda c, t: t[1] == '2' and t[5] != '0' and t[10] == '1')
REPORT = first('R', lambda c, t: t[10] != '0')
CHOSEN = first('L', lambda c, t: MONEY(c) and int(t[5]) >= 2 and 0 < int(t[6]) < int(t[5]))
WINNER, RANKED = first('W'), first('O', lambda c, t: len(t) > 2)
TOP = first('W', lambda c, t: int(t[4]) > 1)
LINE = first('S', lambda c, t: int(t[1]) > 1)
PAIR = first('Q', lambda c, t: t[1] == '2' and t[3] != t[5])
RATE = first('R', lambda c, t: t[9] != '0' and 0 < int(t[10]) < int(t[9]))
LEAD = first('D', lambda c, t: MONEY(c) and t[1] != '-')
FALL = first('V', lambda c, t: FALLS(c) and '-' not in t)
CASE_1 = (0, line_of(CLEAN[0], 'T')), (0, line_of(CLEAN[0], 'C'))
CASE_2, CASE_7 = (1, 0), (6, line_of(CLEAN[6], 'V'))

#  A wrong but possible value: place, change and the exact fields it must be reported as.
GENUINE = {
    'longest run': (first('R', lambda c, t: int(t[11]) < int(t[5])), put(11, up), {'longest'}),
    'mode count above': (first('R', lambda c, t: int(t[8]) < int(t[5]) - int(t[7]) + 1), put(8, up), {'mode'}),
    'mode count below': (first('R', lambda c, t: int(t[8]) > 1), put(8, down), {'mode'}),
    'change rate last bit': (RATE, last_bit(12), {'rate'}),
    'manhattan distance': (first('T', lambda c, t: t[1] == '2' and spare_movement(c, t)), put(5, up), {'edges.manhattan'}),
    'shared candidates': (first('T', lambda c, t: t[1] == '2' and int(t[7]) < total(c)), put(7, up), {'edges.shared'}),
    'jaccard last bit': (first('T', lambda c, t: t[1] == '2' and t[10] not in ('0', t[8])), last_bit(13), {'edges.jaccard'}),
    'one more neighbor meets the threshold': (CHOSEN, put(6, up), {'folds.meeting'}),
    'top members exchanged': (TOP, swap(5, 6), {'folds.top'}),
    'line members exchanged': (LINE, swap(2, 3), {'folds.line'}),
    'selection counts exchanged': (PAIR, swap(3, 5), {'frequency'}),
    'one quantum of a metric': (first('V', lambda c, t: MONEY(c) and t[1] != '-'), put(1, up), {'folds.values'}),
    'evidence identity': (REPORT, put(2, 'a' * 64), {'evidence'}),
    'report identity': (REPORT, put(3, 'b' * 64), {'id'}),
}

#  Evidence that no experiment can produce: edits of one case and the reason it must be refused for.
IMPOSSIBLE = {
    'nonnumeric field': ([(COMPARED, put(5, 'nan'))], "integer 'nan'"),
    'missing field': ([(COMPARED, lambda t: t.pop())], 'missing field'),
    'surplus field': ([(COMPARED, lambda t: t.append('0'))], 'surplus field'),
    'leading zero': ([(COMPARED, put(5, lambda v: '0' + v))], 'integer '),
    'negative zero': ([(COMPARED, put(17, '-0'))], "integer '-0'"),
    'unnormalized ratio': ([(REPORT, put(12, 1))], 'unnormalized ratio'),
    'rounded decimal ratio': ([(REPORT, put(12, '0.5'))], "integer '0.5'"),
    'uppercase digest': ([(WINNER, put(2, 'A' * 64))], 'digest '),
    'ordinal outside the grid': ([(WINNER, put(1, 10**4))], 'domain 10000'),
    #  Report counts and rates.
    'fold counts': ([(REPORT, put(5, up))], 'fold counts'),
    'rate without adjacent pairs': ([(REPORT, lambda t: t.__setitem__(slice(9, 11), ['0', '0']))], 'rate availability'),
    'more pairs than selections allow': ([(REPORT, put(9, lambda v: 9))], 'pair counts'),
    'run longer than the selections': ([(REPORT, lambda t: t.__setitem__(11, str(int(t[5]) + 1)))], 'run length'),
    'mode count 3 of 2 selections': ([(CASE_2, put(8, 3))], 'mode count'),
    'mode count zero with selections': ([(CASE_2, put(8, 0))], 'mode count'),
    'mode count without selections': ([(first('R', lambda c, t: t[5] == '0'), put(8, 1))], 'mode count'),
    'more distinct winners than selections': ([(CASE_2, put(7, 3))], 'distinct count'),
    'no distinct winner with selections': ([(CASE_2, put(7, 0))], 'distinct count'),
    'change rate of two': ([(RATE, lambda t: t.__setitem__(slice(12, 14), [str(2**63), '2']))], 'rate range'),
    'negative change rate': ([(RATE, put(12, lambda v: '-' + v))], 'rate range'),
    #  Transitions.
    'more shared than raw candidates': ([(place, put(7, 7)) for place in CASE_1], 'shared candidates'),
    'fewer shared than overlapping': ([(COMPARED, put(7, 0))], 'shared candidates'),
    'maximum above total movement': ([(COMPARED, put(6, 99))], 'movement outside the grid'),
    'distance beyond its axes': ([(first('T', lambda c, t: t[1] == '2' and t[4] == '1' and len(c['grid']['shape']) > 1
                                         and int(t[5]) < sum(c['grid']['shape']) - len(c['grid']['shape'])), put(5, up))], 'movement'),
    'overlap above both top sets': ([(COMPARED, put(10, 9))], 'overlap size'),
    'fraction above one': ([(COMPARED, lambda t: t.__setitem__(slice(11, 13), [str(2**63), '2']))], 'overlap range'),
    'movement across a gap': ([(first('T', lambda c, t: t[1] == '0'), put(5, 1))], 'movement without comparison'),
    'gap between two winners': ([(COMPARED, lambda t: t.__setitem__(slice(1, None), ['0'] * 10 + ['-', '-'] + ['0'] * 3))], 'gap'),
    'ranked but never executed': ([(first('T', lambda c, t: t[1] == '2' and t[15] != '0'), put(16, 0))], 'previous winner'),
    #  Folds and surfaces.
    'window reversed': ([(first('F'), put(4, 99 % 15 + 31))], 'window order'),
    'excluded row counted': ([(first('F'), put(9, up))], 'counts'),
    'repeated rank': ([(RANKED, lambda t: t.__setitem__(2, t[1]))], 'repeated rank'),
    'repeated top member': ([(TOP, lambda t: t.__setitem__(6, t[5]))], 'top members'),
    'winner without its drawdown': ([(CASE_7, lose_winner(CASE_7))], 'metric availability'),
    'drawdown above one': ([(FALL, lambda t: t.__setitem__(slice(1, 3), [str(2**63), '2']))], 'metric domain'),
    'loss above the capital': ([(first('V', lambda c, t: MONEY(c) and t[1] != '-'), put(1, -10**12))], 'metric domain'),
    'held-out equation': ([(first('H'), put(3, up))], 'held-out'),
    'usable above eligible': ([(first('L', lambda c, t: int(t[3]) < int(t[2]) and MONEY(c)), lambda t: t.__setitem__(5, t[2]))], 'coverage'),
    'more neighbors than axes allow': ([(CHOSEN, put(1, 7))], 'domain 7'),
    'crossed extrema': ([(CHOSEN, put(7, 10**15))], 'extrema'),
    'mean outside its extrema': ([(CHOSEN, lambda t: t.__setitem__(slice(9, 11), [str(2**63), '80']))], 'mean outside extrema'),
    'negative adverse movement': ([(CHOSEN, put(11, -1))], 'adverse domain'),
    'meeting fraction above one': ([(CHOSEN, lambda t: t.__setitem__(slice(12, 14), [str(2**63), '2']))], 'fraction range'),
    'runner-up without a lead': ([(LEAD, put(2, '-'))], 'runner-up availability'),
    'line repeats a cell': ([(LINE, lambda t: t.__setitem__(3, t[2]))], 'slice members'),
    'line of another length': ([(LINE, lambda t: (t.__setitem__(1, str(int(t[1]) - 1)), t.pop(2)))], 'slice size'),
    #  Frequencies.
    'frequency of an unknown parameter': ([(PAIR, foreign_key)], 'frequencies'),
    'repeated frequency key': ([(PAIR, repeated_key)], 'frequencies'),
    'frequencies above the selections': ([(PAIR, put(3, up))], 'frequencies'),
}


class Controls(unittest.TestCase):
    def test_prediction_is_clean(self):
        code, text = judged(CLEAN)
        self.assertEqual(code, 0, text[:2000])
        detection.oracle_clean(code, text)
        with self.assertRaises(detection.NotDetected):
            detection.oracle_detection(code, text, {'mode'})

    def test_reuse_changes_nothing(self):
        for records in (CLEAN, altered([GENUINE['mode count above'][:2]]), CLEAN[:-1]):
            text = ''.join('case\n' + '\n'.join(r) + '\n' for r in records)
            self.assertEqual(oracle.judge(CAMPAIGN, text), oracle.judge(CAMPAIGN, text, remembered))

    def test_genuine_discrepancies_name_their_field(self):
        for name, (place, change, kinds) in GENUINE.items():
            with self.subTest(name):
                code, text = judged(altered([(place, change)]))
                self.assertEqual(code, 3, text[:900])
                detection.oracle_detection(code, text, kinds)
                with self.assertRaises(detection.NotDetected):
                    detection.oracle_detection(code, text, kinds | {'folds.closing'})
                with self.assertRaises(detection.NotDetected):
                    detection.oracle_clean(code, text)

    def rejected(self, records, kinds, reason=None):
        """Status 4, for REASON if given, and no credit for KINDS under any reported status."""
        code, text = judged(records)
        self.assertEqual(code, 4, text[:900])
        record = json.loads(text.splitlines()[0])
        if reason:
            self.assertEqual(record['evidence_errors'], 1)
            self.assertTrue(record['first_error'].startswith(reason), f"{record['first_error']} for {reason}")
        for declared in (set(), kinds, set(record['kinds'])):
            for status in (3, 4):
                with self.assertRaises(detection.NotDetected):
                    detection.oracle_detection(status, text.replace('COMPLETE 4', f'COMPLETE {status}'), declared)
        with self.assertRaises(detection.NotDetected):
            detection.oracle_clean(0, text.replace('COMPLETE 4', 'COMPLETE 0'))

    def test_impossible_evidence_is_never_a_detection(self):
        for name, (edits, reason) in IMPOSSIBLE.items():
            with self.subTest(name):
                case = edits[0][0][0]
                self.assertEqual({place[0] for place, _ in edits}, {case})
                reason = f'case {case + 1}: {reason}'
                self.rejected(altered(edits), {'mode'}, reason)
                #  The same corruption beside a genuine discrepancy of the same report. The training
                #  identity is wrong in a valid way whatever else the record says.
                genuine = [((case, 0), put(2, 'a' * 64))]
                detection.oracle_detection(*judged(altered(genuine)), {'evidence'})
                self.rejected(altered(genuine + edits), {'evidence'}, reason)
                #  And beside one in another report, which alone would be credited.
                place, change, kinds = next(g for g in GENUINE.values() if g[0][0] != case)
                self.rejected(altered([(place, change), *edits]), kinds, reason)

    def test_every_corrupted_token_is_judged(self):
        """No single-token corruption escapes as an exception, and none is overlooked unless it changes nothing."""
        for number in sorted({1, 6, COMPARED[0], CHOSEN[0], PAIR[0]}):
            case, clean = CAMPAIGN[number], CLEAN[number]
            folds = oracle.model(case)
            for index, line in enumerate(clean):
                items = line.split()
                for position in range(1, len(items)):
                    for value in ('-', '0', '-1', '1', '7', '9' * 30, 'x', None):
                        if value == items[position]:
                            continue
                        changed = [*items[:position], *([] if value is None else [value]), *items[position + 1:]]
                        try:
                            with mock.patch.object(oracle, 'model', return_value=folds):
                                _, found, _ = oracle.judge_case(case, [*clean[:index], ' '.join(changed), *clean[index + 1:]])
                        except oracle.Invalid:
                            continue
                        self.assertTrue(found, (number + 1, line, position, value))

    def test_incomplete_campaigns(self):
        place, change, kinds = GENUINE['mode count above']
        genuine = altered([(place, change)])
        self.rejected(genuine[:-1], kinds)
        self.rejected([*genuine, genuine[0]], kinds)
        self.rejected([['N'] if i == COMPARED[0] else r for i, r in enumerate(genuine)], kinds)
        self.rejected([r[:-1] if i == WINNER[0] else r for i, r in enumerate(genuine)], kinds)
        self.rejected([[*r, r[-1]] if i == WINNER[0] else r for i, r in enumerate(genuine)], kinds)

    def test_expected_totals(self):
        """The derived campaign, stated once so that a change of the generator or model is noticed."""
        self.assertEqual(detection.required(), {
            'cases': 600, 'reports': 519, 'selection failures': 81, 'folds': 1419, 'transitions': 1419, 'identities': 2457,
            'evidence_errors': 0, 'exact values': 9333, 'ratios': 4764})
        self.assertEqual((len(oracle.REQUIRED), set(detection.foreseen())), (22, set(oracle.REQUIRED)))

    def test_corrupted_summaries(self):
        """Beside a genuine discrepancy and in an otherwise clean campaign."""
        place, change, kinds = GENUINE['mode count above']
        for code, text, accept in ((*judged(altered([(place, change)])), lambda c, t: detection.oracle_detection(c, t, kinds)),
                                   (*judged(CLEAN), detection.oracle_clean)):
            accept(code, text)
            record = json.loads(text.splitlines()[0])
            counters = [*detection.required(), 'mismatches']
            wrong = [(name, value) for name in counters
                     for value in (None, True, False, -1, float(record[name]), str(record[name]), record[name] + 1, [], {})]
            wrong += [(name, 0) for name in counters if record[name]] + [(name, record[name] - 1) for name in counters if record[name]]
            wrong += [('uncovered', v) for v in (['gap'], None, 0, {})] + [('first_error', v) for v in ('case 1', '', 0, False)]
            wrong += [('first', v) for v in ('', 0, 'case 1 longest: expected 1, observed 2', 'case x mode: expected 1, observed 2')]
            wrong += [('first', None if code else 'case 1 mode: expected 1, observed 2')]
            wrong += [('kinds', v) for v in (None, [], {'mode': True}, {'mode': 0}, {'mode': -1}, {'mode': 1.0}, {'mode': 2},
                                             {'mode': 1, 'longest': 0}, {} if code else {'mode': 1})]
            wrong += [('behaviors', v) for v in (None, {}, [], dict(record['behaviors'], other=1))]
            for behavior, count in record['behaviors'].items():
                rest = {n: c for n, c in record['behaviors'].items() if n != behavior}
                wrong += [('behaviors', rest)]
                wrong += [('behaviors', dict(rest, **{behavior: v})) for v in (None, True, 0, -1, -count, float(count), str(count), 520)]
                #  Another count needs a discrepancy in a field that the behavior reads.
                if not (code and behavior == 'tied modes'):
                    wrong += [('behaviors', dict(rest, **{behavior: count + 1}))]

            def summary(value):
                return json.dumps(value) + f'\nORACLE-COMPLETE {code}\n'
            accept(code, summary(record))
            for name, value in wrong:
                with self.subTest(status=code, field=name, value=str(value)[:60]), self.assertRaises(detection.NotDetected):
                    accept(code, summary(dict(record, **{name: value})))
            for name in record:
                with self.subTest(status=code, missing=name), self.assertRaises(detection.NotDetected):
                    accept(code, summary({n: v for n, v in record.items() if n != name}))
            with self.assertRaises(detection.NotDetected):
                accept(code, summary(dict(record, surplus=1)))
            for status in (0, 1, 3, 4, -9, 'timeout', None, True, False, float(code)):
                if type(status) is not int or status != code:
                    with self.subTest(status=status), self.assertRaises(detection.NotDetected):
                        accept(status, text)
            for output in ('', text.splitlines()[0], text + text, 'Traceback (most recent call last):\n' + text, '[]\n' + text.splitlines()[1],
                           text.replace(f'COMPLETE {code}', 'COMPLETE 1')):
                with self.assertRaises(detection.NotDetected):
                    accept(code, output)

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
