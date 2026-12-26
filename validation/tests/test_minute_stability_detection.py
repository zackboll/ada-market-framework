# SPDX-License-Identifier: Apache-2.0
"""Negative controls for the VALIDATION-015 oracle and classifier.

The oracle's own prediction is written in the program's output format, then altered: genuine
wrong values must be reported as exactly their field, and malformed, incomplete, contradictory
or unrepresentable evidence must be rejected alone and beside a genuine discrepancy.
"""
from fractions import Fraction
import itertools
import json
from pathlib import Path
import subprocess
import sys
import tempfile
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


def render(case, adjust=None):
    """One record of a correct program. ADJUST may change its metric values, which the rest then follows."""
    folds = oracle.model(case)
    if folds is None:
        return ['N']
    metric = case['metric']
    show = ratio if metric in oracle.RATIO else lambda v: '-' if v is None else str(v)
    seen, want = oracle.foresee(case, folds)
    if adjust:
        for fold, printed in zip(folds, seen['folds']):
            adjust(fold, printed['values'])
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


def command_line(records):
    """The real oracle command, judging a stand-in program that prints RECORDS."""
    with tempfile.TemporaryDirectory() as directory:
        program = Path(directory) / 'program'
        (Path(directory) / 'output').write_text(''.join('case\n' + '\n'.join(r) + '\n' for r in records))
        program.write_text('#!/bin/sh\ncat > /dev/null\ncat "${0%/*}/output"\n')
        program.chmod(0o755)
        return subprocess.run([sys.executable, '-B', oracle.__file__, str(program)], capture_output=True, text=True, timeout=300)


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


def lay(position, *values):
    """Replace consecutive fields."""
    def change(items):
        items[position:position + len(values)] = map(str, values)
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

#  Declared monetary bounds, stated apart from the oracle's.
B = 10**37 - 1
EQUITY = first('V', lambda c, t: c['metric'] == 1 and t[1] != '-')
EQUITY_LINE = first('L', lambda c, t: c['metric'] == 1 and t[5] != '0')
EQUITY_LEAD = first('D', lambda c, t: c['metric'] == 1 and t[1] != '-')
HELD, ADVERSE_3 = first('H'), (2, line_of(CLEAN[2], 'L'))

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
    'smallest representable change rate': ((0, 0), lay(12, 2**63, -16381), {'rate'}),
}

#  Every monetary field: place, position, the range of its Ada type, the ends that valid evidence can show
#  with nothing else changed, and the discrepancy they are. The other ends need related fields to change
#  too, or are possible for the type but for no experiment, which the oracle's narrower rules refuse.
BOUNDS = {
    'metric value': (EQUITY, 1, -2 * B, 2 * B, (2 * B,), 'folds.values'),
    'training profit': (first('V', lambda c, t: MONEY(c) and t[1] != '-'), 1, -2 * B, 2 * B, (2 * B,), 'folds.values'),
    'opening equity': (HELD, 1, 0, B, (), None),
    'closing equity': (HELD, 2, 0, B, (), None),
    'held-out profit': (HELD, 3, -B, B, (), None),
    'neighborhood minimum': (EQUITY_LINE, 7, -2 * B, 2 * B, (), None),
    'neighborhood maximum': (EQUITY_LINE, 8, -2 * B, 2 * B, (), None),
    'adverse movement': (ADVERSE_3, 11, 0, 4 * B, (0, 4 * B), 'folds.adverse'),
    'runner-up': (EQUITY_LEAD, 1, -2 * B, 2 * B, (2 * B,), 'folds.runner'),
    'lead': (EQUITY_LEAD, 2, -4 * B, 4 * B, (-4 * B, 4 * B), 'folds.lead'),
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
                                         and int(t[5]) < sum(c['grid']['shape']) - len(c['grid']['shape'])), put(5, up))], 'movement between'),
    'two axes by two steps in all, one of them two': ([(place, lay(4, 2, 2, 2)) for place in CASE_1], 'movement between'),
    'axes without steps': ([(CASE_1[0], lay(4, 1, 0, 0))], 'movement between'),
    'steps without axes': ([(CASE_1[0], lay(4, 0, 1, 1))], 'movement between'),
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
    'negative adverse movement': ([(CHOSEN, put(11, -1))], 'domain -1'),
    'meeting fraction above one': ([(CHOSEN, lambda t: t.__setitem__(slice(12, 14), [str(2**63), '2']))], 'fraction range'),
    'runner-up without a lead': ([(LEAD, put(2, '-'))], 'runner-up availability'),
    'line repeats a cell': ([(LINE, lambda t: t.__setitem__(3, t[2]))], 'slice members'),
    'line of another length': ([(LINE, lambda t: (t.__setitem__(1, str(int(t[1]) - 1)), t.pop(2)))], 'slice size'),
    #  Frequencies.
    'frequency of an unknown parameter': ([(PAIR, foreign_key)], 'frequencies'),
    'repeated frequency key': ([(PAIR, repeated_key)], 'frequencies'),
    'frequencies above the selections': ([(PAIR, put(3, up))], 'frequencies'),
}


for label, (place, position, low, high, *_) in BOUNDS.items():
    for end, value in (('below', low - 1), ('above', high + 1)):
        IMPOSSIBLE[f'{label} {end} its type'] = [(place, put(position, value))], f'domain {value}'
IMPOSSIBLE.update({
    'negative final equity': ([(EQUITY, put(1, -1))], 'metric domain'),
    'negative neighboring equity': ([(EQUITY_LINE, put(7, -1))], 'extrema domain'),
    'negative runner-up equity': ([(EQUITY_LEAD, put(1, -1))], 'runner-up domain'),
})

#  Impossible summaries of the campaign with one genuine discrepancy, 'mode count above'.
SUMMARIES = {
    'more discrepancies than reports': lambda r: r.update(kinds={'mode': 520}, mismatches=520),
    'more discrepancies than comparisons': lambda r: r.update(kinds={'mode': 519}, mismatches=519),
    'case above the campaign': lambda r: r.update(first='case 601 mode: expected 2, observed 3'),
    'case zero': lambda r: r.update(first='case 0 mode: expected 2, observed 3'),
    'case with a leading zero': lambda r: r.update(first='case 03 mode: expected 2, observed 3'),
    'case without a report': lambda r: r.update(first=f"case {CLEAN.index(['N']) + 1} mode: expected 2, observed 3"),
    'expected value of no model': lambda r: r.update(first='case 3 mode: expected 1, observed 3'),
    'observed equals expected': lambda r: r.update(first='case 3 mode: expected 2, observed 2'),
    'observed value refused as evidence': lambda r: r.update(first='case 3 mode: expected 2, observed 99'),
    'observed no number': lambda r: r.update(first='case 3 mode: expected 2, observed many'),
    'text after the discrepancy': lambda r: r.update(first=r['first'] + '\n'),
    'unknown field': lambda r: r.update(kinds={'modes': 1}, first='case 3 modes: expected 2, observed 3'),
    'field that evidence rules settle': lambda r: r.update(kinds={'scheduled': 1}, first='case 3 scheduled: expected 4, observed 3'),
    'one discrepancy, every report tied': lambda r: r['behaviors'].update({'tied modes': 519}),
    'one discrepancy, two behaviors gone': lambda r: r['behaviors'].update({'tied modes': 80}),
    'discrepancy without its effect': lambda r: r['behaviors'].update({'tied modes': 82}),
    'behavior that the field cannot change': lambda r: r['behaviors'].update({'gap': r['behaviors']['gap'] - 1}),
}

#  A genuine wrong adverse movement of case 7, and texts that the oracle cannot write in its place.
ADVERSE_7 = ((6, line_of(CLEAN[6], 'L')), lay(13, 2**63, 0))
SHOWN = 'case 7 folds.adverse: expected 0, observed 1/2'
UNWRITABLE = {
    'undefined expected fraction': ('1/0', '1/2'),
    'undefined observed fraction': ('0', '1/0'),
    'undefined fraction of zeros': ('0/00', '1/2'),
    'equal as numbers, zero': ('0', '0/1'),
    'equal as numbers, unreduced': ('1/2', '2/4'),
    'equal as numbers, negative zero': ('0', '-0'),
    'equal as numbers, binary exponent': ('0', '0*2**5'),
    'negative expected movement': ('-1', '1/2'),
    'negative observed movement': ('0', '-1/2'),
    'expected value beyond the tolerance': ('1/4', '1/2'),
    'observed value above its domain': ('0', '3/2'),
    'no machine ratio, denominator': ('0', '1/3'),
    'no machine ratio, mantissa': ('0', f'{2**65 - 1}/{2**66}'),
    'no machine ratio, exponent': ('0', f'{2**63}*2**-16446'),
    'unreduced observed fraction': ('0', '2/4'),
    'leading zero': ('0', '01/2'),
    'unnormalized binary exponent': ('0', '1*2**-200'),
    'inexact text': ('0', f'about {2**63}*2**-200'),
    'huge exponent': ('0', '1*2**99999'),
    'huge integer': ('0', '9' * 5000),
    'decimal': ('0', '0.5'),
    'other digits': ('0', '\u0661/2'),
    'expected value absent': ('None', '1/2'),
    'observed value absent': ('0', 'None'),
}

#  Other roundings of a ratio that the oracle admits. In case 556 a value no longer equals the threshold; in
#  case 7 the first of two tied candidates falls below the second. Every dependent field follows.
ROUNDINGS = {
    'boundary': ('boundary value equal to threshold', -1, [
        ((555, line_of(CLEAN[555], 'V')), put(1, 14167099448608935642)),
        ((555, line_of(CLEAN[555], 'L')), lambda t: (put(9, 14167099448608935642)(t), put(11, 14167099448608935642)(t)))]),
    'negative lead': ('negative lead', 1, [
        ((6, line_of(CLEAN[6], 'V')), put(1, 9444732965739290426)),
        ((6, line_of(CLEAN[6], 'D')), lay(3, -2**63, -71))]),
}


def last_winner_counts():
    """The mutation 'mode count of the last winner': every report shows that count as its mode."""
    edits = []
    for number, record in enumerate(CLEAN):
        winners = [line.split()[2] for line in record if line.startswith('W ')]
        if winners:
            items = record[line_of(record, 'Q')].split()
            edits.append(((number, 0), put(8, dict(zip(items[2::2], items[3::2]))[winners[-1]])))
    return edits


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

    def test_fractional_money(self):
        """Reject fractional quanta without scanning an integer range; ratios can still be fractional."""
        code, text = judged(altered([(ADVERSE_3, put(11, up))]))
        detection.oracle_detection(code, text, {'folds.adverse'})
        needle = 'case 3 folds.adverse: expected 200000000, observed 200000001'
        self.assertIn(needle, text)
        for operand in ('1/2', '-1/2'):
            bad = text.replace(needle, needle.replace('200000001', operand))
            with self.subTest(operand=operand), mock.patch.object(Fraction, '__eq__', side_effect=AssertionError('linear scan')):
                with self.assertRaises(detection.NotDetected):
                    detection.oracle_detection(code, bad, {'folds.adverse'})
        half = Fraction(1, 2)
        self.assertEqual(detection.admitted('1/2', [half]), half)
        self.assertEqual(detection.admitted('1/2', detection.Within(0, 1)), half)

    def test_monetary_ends_are_representable(self):
        for name, (place, position, _, _, ends, kind) in BOUNDS.items():
            for value in ends:
                with self.subTest(name, value=value):
                    self.assertNotEqual(CLEAN[place[0]][place[1]].split()[position], str(value))
                    code, text = judged(altered([(place, put(position, value))]))
                    self.assertEqual(code, 3, text[:900])
                    kinds = set(json.loads(text.splitlines()[0])['kinds'])
                    self.assertIn(kind, kinds)
                    detection.oracle_detection(code, text, kinds)
        #  Opening, closing and profit are bound by their equation, so their ends are read together.
        for opening, closing in ((0, B), (B, 0), (B, B), (0, 0)):
            change = ['-'] if not opening else ratio(oracle.rounded(Fraction(closing - opening, opening))).split()
            record = altered([(HELD, lambda t: t.__setitem__(slice(1, None), map(str, [opening, closing, closing - opening, *change])))])[HELD[0]]
            if opening:
                _, found, _ = oracle.judge_case(CAMPAIGN[HELD[0]], record)
                self.assertLessEqual({'folds.opening', 'folds.profit'} - ({'folds.profit'} if opening == closing else set()),
                                     {name for name, *_ in found})
            else:
                with self.assertRaisesRegex(oracle.Invalid, 'folds.change availability'):
                    oracle.judge_case(CAMPAIGN[HELD[0]], record)
        #  Both extrema at the ends, with a mean between them.
        edit = [(EQUITY_LINE, lambda t: t.__setitem__(slice(7, 11), ['0', str(2 * B), str(2**63), '1']))]
        self.assertEqual(judged(altered(edit))[0], 3)

    def test_movements_against_every_pair_of_positions(self):
        """The feasibility rule and the record reader against exhaustive enumeration."""
        shapes = [s for axes in (1, 2, 3) for s in itertools.product(range(1, 5), repeat=axes)]
        pairs = realizable = 0
        for shape in shapes:
            cells = list(itertools.product(*map(range, shape)))
            real = set()
            for a, b in itertools.product(cells, repeat=2):
                steps = [abs(x - y) for x, y in zip(a, b)]
                real.add((sum(s > 0 for s in steps), sum(steps), max(steps)))
                pairs += 1
            realizable += len(real)
            case, half = {'grid': {'shape': list(shape), 'names': 0, 'turn': 0}}, f'{2**63} 1'
            admitted = set()
            for move in itertools.product(range(5), range(12), range(6)):
                self.assertEqual(oracle.feasible(shape, *move), move in real, (shape, move))
                for tag in 'TC':
                    try:
                        oracle.read_transition(' '.join(map(str, [tag, 2, 1, 0, *move, 1, 1, 1, 1, half, half, 1, 1, 0])), tag, case)
                        admitted.add((tag, move))
                    except oracle.Invalid:
                        pass
            self.assertEqual(admitted, {(tag, move) for tag in 'TC' for move in real}, shape)
        self.assertEqual((len(shapes), pairs, realizable), (84, 27930, 646))

    def test_command_line(self):
        """The oracle command and the classifier together: clean, wrong, extreme and impossible output."""
        run = command_line(CLEAN)
        self.assertEqual((run.returncode, run.stderr), (0, ''))
        detection.oracle_clean(run.returncode, run.stdout)
        genuine = GENUINE['mode count above']
        for place, change, kinds in (genuine, GENUINE['smallest representable change rate']):
            run = command_line(altered([(place, change)]))
            self.assertEqual((run.returncode, run.stderr), (3, ''))
            self.assertLess(len(json.loads(run.stdout.splitlines()[0])['first']), 300)
            detection.oracle_detection(run.returncode, run.stdout, kinds)
        for name in ('two axes by two steps in all, one of them two', 'adverse movement above its type', 'unnormalized ratio'):
            edits, reason = IMPOSSIBLE[name]
            for more in ([], [genuine[:2]]):
                with self.subTest(name, beside=len(more)):
                    run = command_line(altered([*more, *edits]))
                    self.assertEqual((run.returncode, run.stderr), (4, ''))
                    self.assertIn(reason, json.loads(run.stdout.splitlines()[0])['first_error'])
                    for kinds in (genuine[2], {'folds.adverse'}, set()):
                        with self.assertRaises(detection.NotDetected):
                            detection.oracle_detection(run.returncode, run.stdout, kinds)

    def test_command_line_numbers(self):
        """A genuine ratio discrepancy from the oracle command, then the same summary with impossible numbers."""
        run = command_line(altered([ADVERSE_7]))
        self.assertEqual((run.returncode, run.stderr, run.stdout.count(SHOWN)), (3, '', 1))
        detection.oracle_detection(run.returncode, run.stdout, {'folds.adverse'})
        for name, (left, right) in UNWRITABLE.items():
            record = json.loads(run.stdout.splitlines()[0])
            record['first'] = f'case 7 folds.adverse: expected {left}, observed {right}'
            with self.subTest(name), self.assertRaisesRegex(detection.NotDetected, 'cannot report'):
                detection.oracle_detection(3, json.dumps(record) + '\nORACLE-COMPLETE 3\n', {'folds.adverse'})

    def test_command_line_roundings(self):
        """Admitted roundings that change a behavior count: clean, and beside one and all discrepancies of a mutation."""
        mode, every = [GENUINE['mode count above'][:2]], last_winner_counts()
        for names in (['boundary'], ['negative lead'], ['boundary', 'negative lead']):
            edits = [edit for name in names for edit in ROUNDINGS[name][2]]
            for more, count, shown in (([], 0, None), (mode, 1, 'case 3 mode: expected 2, observed 3'),
                                       (every, 34, 'case 16 mode: expected 3, observed 1')):
                with self.subTest(names, discrepancies=count):
                    run = command_line(altered([*more, *edits]))
                    record = json.loads(run.stdout.splitlines()[0])
                    self.assertEqual((run.returncode, run.stderr, record['evidence_errors']), (3 if count else 0, '', 0))
                    self.assertEqual((record['kinds'], record['first']), ({'mode': count} if count else {}, shown))
                    for name in names:
                        behavior, change, _ = ROUNDINGS[name]
                        self.assertEqual(record['behaviors'][behavior], detection.foreseen()[behavior] + change)
                    if count:
                        detection.oracle_detection(run.returncode, run.stdout, {'mode'})
                    else:
                        detection.oracle_clean(run.returncode, run.stdout)

    def test_rounding_bounds_are_attained(self):
        """Programs within the tolerance reach both ends of each derived bound; one report more is refused."""
        def spread(fold, values):
            #  The winner lower and every other candidate higher, by half the tolerance.
            for index, value in enumerate(values):
                if value is not None:
                    step = oracle.TOLERANCE / 2 * (-1 if fold['order'][:1] == [index + 1] else 1)
                    values[index] = oracle.rounded(min(1, max(0, value + step)) if metric in (7, 8) else value + step)
        free, model = detection.roundings(), detection.foreseen()
        records = list(CLEAN)
        for number in set().union(*free.values()):
            metric = CAMPAIGN[number - 1]['metric']
            self.assertIn(metric, (6, 7, 8))
            records[number - 1] = render(CAMPAIGN[number - 1], spread)
        code, text = judged(records)
        self.assertEqual(code, 0, text[:900])
        detection.oracle_clean(code, text)
        behaviors = json.loads(text.splitlines()[0])['behaviors']
        for behavior, numbers in free.items():
            shown = sum(bool(detection.reports()[n].shown[behavior]) for n in numbers)
            low, high = model[behavior] - shown, model[behavior] + len(numbers) - shown
            self.assertEqual(behaviors[behavior], low if shown else high, behavior)
            self.assertIn(shown, (0, len(numbers)))
            for count in (low - 1, low, model[behavior], high, high + 1):
                record = json.loads(text.splitlines()[0])
                record['behaviors'][behavior] = count
                changed = json.dumps(record) + '\nORACLE-COMPLETE 0\n'
                with self.subTest(behavior, count=count):
                    if low <= count <= high:
                        detection.oracle_clean(0, changed)
                    else:
                        with self.assertRaisesRegex(detection.NotDetected, 'differs from the model'):
                            detection.oracle_clean(0, changed)

    def test_expected_value_of_the_program(self):
        """A lead is judged against the printed ratios, so its expected value need not be the model's."""
        code, text = judged(altered([ROUNDINGS['negative lead'][2][0]]))
        first = json.loads(text.splitlines()[0])['first']
        self.assertEqual((code, first), (3, f'case 7 folds.lead: expected -1/{2**72}, observed 0'))
        detection.oracle_detection(code, text, {'folds.lead'})
        for left in ('0', '-1/2', f'-1/{2**72 - 1}'):
            with self.subTest(left), self.assertRaises(detection.NotDetected):
                detection.oracle_detection(code, text.replace(f'-1/{2**72}', left), {'folds.lead'})

    def test_diagnostics_are_bounded(self):
        limit = sys.get_int_max_str_digits()
        for exponent in (-16381, -1000, 0, 1000, 16384):
            for mantissa in (2**63, 2**64 - 1, -2**63):
                value = Fraction(mantissa) * Fraction(2) ** (exponent - 64)
                text = oracle.brief(value)
                self.assertLess(len(text), 80)
                self.assertEqual(detection.number_of(text), value)
        self.assertTrue(oracle.brief(Fraction(3**9000, 7**9000)).startswith('about '))
        self.assertLess(len(oracle.clipped('9' * 10**6)), 200)
        self.assertEqual(sys.get_int_max_str_digits(), limit)

    def test_extreme_ratios_are_reported(self):
        """The ends of the representable range in every ratio field are judged and described, never an exception."""
        tried = 0
        for metric in (0, 6, 7, 8):
            index = next(i for i, c in enumerate(CAMPAIGN) if c['metric'] == metric and line_of(CLEAN[i], 'T')
                         and any(line.startswith('L') and line.split()[5] != '0' for line in CLEAN[i]))
            for row, line in enumerate(CLEAN[index]):
                items = line.split()
                for position in range(1, len(items) - 1):
                    if len(items[position]) == 64 or not items[position].lstrip('-').isdigit() or abs(int(items[position])) < 2**63:
                        continue
                    for pair in ((2**63, -16381), (-2**63, -16381), (2**64 - 1, 16384), (-2**64 + 1, 16384)):
                        changed = altered([((index, row), lay(position, *pair))])[index]
                        record = oracle.judge([CAMPAIGN[index]], 'case\n' + '\n'.join(changed) + '\n')
                        with self.subTest(case=index + 1, line=line[:20], position=position, pair=pair):
                            self.assertEqual(bool(record['evidence_errors']), not record['mismatches'])
                            self.assertLess(len(record['first'] or record['first_error']), 300)
                        tried += 1
        self.assertGreater(tried, 100)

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
        self.assertEqual((len(GENUINE), len(IMPOSSIBLE), len(SUMMARIES)), (15, 75, 17))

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
                #  Another count needs a discrepancy in a field that the behavior reads, or a report whose
                #  behavior depends on an admitted rounding.
                if not (code and behavior == 'tied modes'):
                    free = [bool(detection.reports()[n].shown[behavior]) for n in detection.roundings().get(behavior, ())]
                    wrong += [('behaviors', dict(rest, **{behavior: v})) for v in (count - sum(free) - 1, count + free.count(False) + 1)]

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

    def test_impossible_summaries(self):
        place, change, kinds = GENUINE['mode count above']
        code, text = judged(altered([(place, change)]))
        detection.oracle_detection(code, text, kinds)
        for name, corrupt in SUMMARIES.items():
            record = json.loads(text.splitlines()[0])
            corrupt(record)
            changed = json.dumps(record) + f'\nORACLE-COMPLETE {code}\n'
            self.assertNotEqual(changed, text)
            for declared in (kinds, set(record['kinds'])):
                with self.subTest(name), self.assertRaises(detection.NotDetected):
                    detection.oracle_detection(code, changed, declared)

    def test_repeated_names(self):
        """At every level, whichever value comes last, beside a genuine discrepancy and alone."""
        place, change, kinds = GENUINE['mode count above']
        for records, accept in ((altered([(place, change)]), lambda c, t: detection.oracle_detection(c, t, kinds)),
                                (CLEAN, detection.oracle_clean)):
            code, text = judged(records)
            record = json.loads(text.splitlines()[0])
            names = [*record, *record['behaviors'], *record['kinds']]
            self.assertEqual(len(set(names)), len(names))
            for name in names:
                key = json.dumps(name) + ': '
                value = json.dumps({**record, **record['behaviors'], **record['kinds']}[name])
                self.assertEqual(text.count(key + value), 1, name)
                for pair in (f'{key}0, {key}{value}', f'{key}{value}, {key}0', f'{key}{value}, {key}{value}'):
                    with self.subTest(name, status=code), self.assertRaisesRegex(detection.NotDetected, 'repeated name'):
                        accept(code, text.replace(key + value, pair))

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
