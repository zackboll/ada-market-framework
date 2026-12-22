# SPDX-License-Identifier: Apache-2.0
"""VALIDATION-014 mutation campaign.

Each fault must compile and be detected for its named reason, as judged by
minute_statistics_detection: exactly the expected exception and message; a changed
golden plus an identity reconstruction naming exactly the expected components;
or an oracle discrepancy of the expected kind inside complete, valid evidence.
An event fault must be caught twice, by the directed recount's named assertion and
by the oracle reporting exactly the named accounting fields and nothing else.
Anything else aborts the campaign. Before the first and after every fault a clean
control checks the golden, every identity and the full oracle. Usage:
[NAME_SUBSTRING ...] restricts the faults run; --list prints them.
"""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).parent))
from minute_statistics_detection import (  # noqa: E402
    ASSERTION, NotDetected, assertion, identity_clean, identity_detection, oracle_clean, oracle_detection)

ROOT = Path(__file__).resolve().parents[2]
I = 'validation/src/market-validation-statistics-intraday.adb'
S = 'validation/src/market-validation-statistics.adb'
B = 'validation/src/market-validation-statistics-bootstrap.adb'
A = 'validation/src/market-validation-intraday-holdouts-continuous-sources.adb'
C = 'validation/src/market-validation-intraday-holdouts-continuous-benchmarks-sources.adb'
ORACLE, GOLDEN, EVENT = 'oracle', 'golden', 'event'
SOURCE = 'MARKET.VALIDATION.STATISTICS.'
NONCHRONOLOGICAL = (SOURCE + 'INVALID_SOURCE', 'nonchronological_equity')
STALE = (SOURCE + 'STALE_SOURCE', 'retained_marks')
MARK = '            return (Cursor, V.Timing.Day, V.Timing.Available_At, V.Account.Equity, V.Stale_Held);\n'
DAYS = ('            Day : constant Collection.Date := P.Valuation_At (Item, I).Timing.Day;\n',
        '            if I = 1 or else Day /= Prior then\n')
NEXT = '                  exit when Next.Timing.Day /= V.Timing.Day;\n'
ANALYZE = 'V := Analyze (W.Data, W.Path, E.Paired, Annualizer, C.Periods);'
OVERRUN = '(if C.Horizon mod C.Block_Length = 0 then C.Horizon else C.Horizon + 1)'


def marked(equity='V.Account.Equity', stale='V.Stale_Held'):
    return f'            return (Cursor, V.Timing.Day, V.Timing.Available_At, {equity}, {stale});\n'


# (name, unit, [(anchor, replacement), ...], reason)
FAULTS = [
    ('releases captured instead of sessions', I, [(DAYS[1], '            if True then\n'),
                                                  (NEXT, '                  exit when True;\n')], NONCHRONOLOGICAL),
    ('first valuation of each session', I,
     [(MARK, marked('P.Valuation_At (Item, G.First_Evaluation).Account.Equity'))], (ASSERTION, 'session equity a')),
    ('sessions grouped by UTC date', I,
     [(DAYS[0], '            Day : constant Collection.Date := P.Valuation_At (Item, I).Timing.Available_At (1 .. 10);\n'),
      (NEXT, '                  exit when Next.Timing.Available_At (1 .. 10) /= V.Timing.Available_At (1 .. 10);\n')],
     NONCHRONOLOGICAL),
    ('refunded at every fold', I,
     [(MARK, marked('Backtest.Money."-" (V.Account.Equity, (if G.First_Evaluation = 1 then 0 else\n'
                    '              Backtest.Money."-" (P.Valuation_At (Item, G.First_Evaluation - 1).Account.Equity,\n'
                    '                                  P.Initial_Balances (Item).Equity)))'))],
     (ASSERTION, 'session equity a')),
    ('original funding as every denominator', S, [('               Prior_S := S.Equity;\n', '')],
     (ASSERTION, 'session equity a')),
    ('passive warm-up counted in the session ordinal', I,
     [('            return (Cursor, Pair.Strategy.Last.Timing.Day,',
       '            return (Pair.Benchmark.Last.Timing.Sequence, Pair.Strategy.Last.Timing.Day,')],
     (ASSERTION, 'warm-up excluded')),
    ('last session dropped', I, [('           (Days, P.Initial_Balances', '           (Positive\'Max (1, Days - 1), P.Initial_Balances')],
     (ASSERTION, 'session count a')),
    ('strategy and benchmark reversed', I,
     [("            Read_Strategy'Access, Read_Benchmark'Access)\n",
       "            Read_Benchmark'Access, Read_Strategy'Access)\n")], (ASSERTION, 'session statistics agree: mean')),
    ('each side resampled independently', B, [
        ('Periods : Performance.Periods_Per_Year) return Metrics',
         'Periods : Performance.Periods_Per_Year; Other : access constant Indices := null) return Metrics'),
        ("First : Prepared renames Data (Path (Path'First));",
         "First : Prepared renames Data (Path (Path'First));\n"
         "      First_B : Prepared renames Data (if Other = null then Path (Path'First) else Other (Other'First));"),
        ('X : Prepared renames Data (I);', 'X : Prepared renames Data (I);\n'
         "            Y : Prepared renames Data (if Other = null then I else Other (Other'First + K));"),
        ('Advance (B, X.Log_B, X.Zero_B);', 'Advance (B, Y.Log_B, Y.Zero_B);'),
        ('First.B.Value + Mean_B', 'First_B.B.Value + Mean_B'),
        ('V : Metrics;', "V : Metrics;\n                     Other : aliased Indices := (W.Path'Range => 1);"),
        (ANALYZE, 'Generate (Stream, C.Method, E.Count, C.Block_Length, Other);\n'
         "                     V := Analyze (W.Data, W.Path, E.Paired, Annualizer, C.Periods, Other'Access);")],
     (ASSERTION, 'paired sampling')),
    ('annualization convention changed', A, [('Item.Rate,', '252,')],
     (SOURCE + 'BOOTSTRAP.INVALID_CONFIGURATION', 'sampling_configuration')),
    ('stale-flat mark treated as stale-held', I, [(MARK, marked(stale='V.Stale_Held + V.Stale_Flat'))], STALE),
    ('stale-held endpoint ignored', I, [(MARK, marked(stale='0'))],
     ('PROGRAM_ERROR', 'stale endpoint accepted LAST_GAPFALSE 2')),
    ('benchmark stale-held endpoint ignored', I, [('                    Point.Stale_Held);\n', '                    0);\n')],
     (ASSERTION, 'stale counts LAST_GAPFALSE')),
    ('interior staleness treated as endpoint staleness', I, [(MARK, marked(stale='G.Strategy.Held_Releases'))], STALE),
]
FAULTS += [
    ('zero-equity observation dropped', S,
     [('               if Paired then\n                  Output.Data.Append',
       '               if Paired and then B.Equity = 0 then\n                  null;\n'
       '               elsif Paired then\n                  Output.Data.Append')],
     ('PROGRAM_ERROR', 'missing session row zero RECOVERS active')),
    ('unavailable return converted to zero', S,
     [('B.Equity, Performance.Period_Return (Prior_B, B.Equity), B.Stale);',
       'B.Equity,\n                 (if Prior_B = 0 then (True, 0.0) else Performance.Period_Return (Prior_B, B.Equity)), B.Stale);')],
     (ASSERTION, 'return availability zero RECOVERS passive')),
    ('valid final-only zero rejected', S,
     [('(Paired and then not BR.Change.Available));',
       '(Paired and then (not BR.Change.Available or else (I = Count and then B.Equity = 0))));')],
     (ASSERTION, 'undefined rows zero FINAL_ONLY')),
    ('benchmark ruin treated as strategy ruin', B,
     [('(if S.Ruined then 1.0 else 0.0));', '(if S.Ruined or else B.Ruined then 1.0 else 0.0));')],
     (ASSERTION, 'benchmark ruin is not strategy ruin')),
    ('unavailable paired statistic counted as available', B,
     [('                        if V (K).Available then\n', '                        if V (K).Available or else K = Information_Ratio then\n'),
      ('W.Samples (K, Available (K)) := V (K).Value;',
       'W.Samples (K, Available (K)) := (if V (K).Available then V (K).Value else 0.0);')],
     (ASSERTION, 'information ratio coverage')),
    ('circular block does not wrap', B,
     [('if Index = Source_Count then 1 else Index + 1', 'if Index = Source_Count then Source_Count else Index + 1')],
     (ASSERTION, 'block index identity')),
    ('final block not truncated', B, [
        ('new Workspace (Item.Info.Count, Settings.Horizon, Settings.Replicates)',
         'new Workspace (Item.Info.Count, Settings.Horizon + 1, Settings.Replicates)'),
        ('Generate (Stream, C.Method, E.Count, C.Block_Length, W.Path);',
         f'Generate (Stream, C.Method, E.Count, C.Block_Length, W.Path (1 ..\n                       {OVERRUN}));'),
        ('for I of W.Path loop', f'for I of W.Path (1 ..\n                       {OVERRUN}) loop'),
        (ANALYZE, f'V := Analyze (W.Data, W.Path (1 ..\n                       {OVERRUN}), E.Paired, Annualizer, C.Periods);')],
     (ASSERTION, 'final block truncated')),
    ('percentile taken at half its rank', B, [('2 * C.Percentiles (I)', 'C.Percentiles (I)')], (ORACLE, 'ratio')),
    ('validation provenance omitted', A, [(', Item.ID)', ')')], (ASSERTION, 'validation provenance')),
    ('enclosing comparison provenance omitted', C, [(', Item.ID)', ')')], (ASSERTION, 'enclosing comparison provenance')),
    ('passive policy provenance omitted', I, [('Policy, Log.Comparison_ID, Origin,', 'Policy, Log.Strategy_Trace, Origin,')],
     (ASSERTION, 'comparison provenance')),
    ('scenario commission omitted from alignment', I, [("      Frame (Hash, Settings.Commission.Fixed'Image);\n", '')],
     (ASSERTION, 'scenario cost convention 3')),
    ('publication time omitted from alignment', I, [('      Frame (Hash, T.Available_At);\n', '')],
     (GOLDEN, lambda name: name.endswith(' alignment'))),
    ('standalone source count not admitted', I, [('Check_Count (Days, Max_Source);', "Check_Count (Days, Natural'Last);")],
     ('PROGRAM_ERROR', 'source count accepted FALSE 2')),
    ('paired source count not admitted', I,
     [('Check_Count (Whole.Sessions.Count, Max_Source);', "Check_Count (Whole.Sessions.Count, Natural'Last);")],
     ('PROGRAM_ERROR', 'source count accepted TRUE 2')),
]


def events(message, fields, *names):
    """Reason of an event fault: directed assertion, and the exact accounting kinds."""
    return EVENT, message, frozenset(f'{name} {field}' for name in names for field in fields)


COUNTED = ('occurrences', 'fraction')
RETURN, DRAWDOWN, FLAT_DRAWDOWN = 'NEGATIVE_RETURN/0', 'DRAWDOWN_ABOVE/1700', 'DRAWDOWN_ABOVE/0'
WEALTH, FLAT_WEALTH = 'WEALTH_BELOW/8700', 'WEALTH_BELOW/10000'
EXCESS, RELATIVE, ACTIVE, ALPHA = 'NEGATIVE_EXCESS/0', 'RELATIVE_BELOW_ONE/0', 'NEGATIVE_ACTIVE/0', 'NEGATIVE_ALPHA/0'
BELOW_ONE = 'when Relative_Below_One => V < 1.0,'
FAULTS += [
    ('event: relative wealth below or equal to one', B, [(BELOW_ONE, BELOW_ONE.replace('<', '<='))],
     events('event RELATIVE_BELOW_ONE occurrences', COUNTED, RELATIVE)),
    ('event: values below or equal to zero', B, [('when others => V < 0.0);', 'when others => V <= 0.0);')],
     events('event NEGATIVE_EXCESS occurrences', COUNTED, RETURN, EXCESS, ACTIVE, ALPHA)),
    ('event: wealth below or equal to its threshold', B,
     [('when Wealth_Below => V < Ratio', 'when Wealth_Below => V <= Ratio')],
     events('event WEALTH_BELOW occurrences', COUNTED, FLAT_WEALTH)),
    ('event: drawdown above or equal to its threshold', B,
     [('when Drawdown_Above => V > Ratio', 'when Drawdown_Above => V >= Ratio')],
     events('event DRAWDOWN_ABOVE occurrences', COUNTED, FLAT_DRAWDOWN)),
    ('event: relative wealth just below one not counted', B, [(BELOW_ONE, BELOW_ONE.replace('1.0,', '1.0 - 2.0 ** (-60),'))],
     #  The supplemental fixtures must show it by themselves, whatever case 701 rounds to.
     (*events('event RELATIVE_BELOW_ONE occurrences', COUNTED, RELATIVE), events('', COUNTED, RELATIVE)[2])),
    ('event: current instead of maximum drawdown', B,
     [('when Drawdown_Above => Maximum_Drawdown', 'when Drawdown_Above => Current_Drawdown')],
     events('event DRAWDOWN_ABOVE occurrences', COUNTED, DRAWDOWN, FLAT_DRAWDOWN)),
    ('event: wealth threshold scaled by 1,000', B,
     [('when Wealth_Below => V < Ratio (Q.Threshold) / 10_000.0', 'when Wealth_Below => V < Ratio (Q.Threshold) / 1_000.0')],
     events('event WEALTH_BELOW occurrences', COUNTED, WEALTH, FLAT_WEALTH)),
    ('event: available replicate excluded', B,
     [('                           if Measure.Available then\n',
       '                           if Measure.Available and then not (R = 1 and then C.Events (J).Event = Negative_Excess) then\n')],
     events('event NEGATIVE_EXCESS valid', ('occurrences', 'valid', 'unavailable', 'fraction'), EXCESS)),
    #  The first recount is of case A1, whose constant benchmark leaves only alpha undefined.
    #  In the generated campaign only alpha is missing from part of an experiment in which
    #  the event also occurs, so only its fraction changes. The directed boundary case
    #  "surviving losses" covers a relative wealth missing from part of an experiment.
    ('event: unavailable replicate counted as valid', B,
     [('F.Unavailable := F.Unavailable + 1;', 'F.Valid := F.Valid + 1;')],
     (EVENT, 'event NEGATIVE_ALPHA valid',
      events('', ('valid', 'unavailable', 'availability'), EXCESS, RELATIVE, ACTIVE, ALPHA)[2]
      | events('', ('fraction',), ALPHA)[2])),
    ('event: one occurrence too many', B,
     [('                  if F.Valid > 0 then\n',
       '                  if F.Occurrences in 1 .. F.Valid - 1 then\n                     F.Occurrences := F.Occurrences + 1;\n'
       '                  end if;\n                  if F.Valid > 0 then\n')],
     events('event NEGATIVE_RETURN occurrences', COUNTED, RETURN, 'RUINED/0', DRAWDOWN, FLAT_DRAWDOWN, WEALTH, FLAT_WEALTH,
            EXCESS, RELATIVE, ACTIVE, ALPHA)),
    ('event: fraction of all replicates', B,
     [('Ratio (F.Occurrences) / Ratio (F.Valid)', 'Ratio (F.Occurrences) / Ratio (C.Replicates)')],
     events('event NEGATIVE_ALPHA fraction', ('fraction',), ALPHA)),
]
PROJECT = 'validation/tests/minute_statistics_tests.gpr'
BIN = 'build/bin/test_minute_statistics'
TREES = ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization', 'validation',
         'indicators', 'filesystem')


def build(work):
    """Compile (a build failure propagates, never a detection) and run the directed checks."""
    subprocess.run(['gprbuild', '-q', '-p', '-m2', '-j8', '-P', PROJECT, '-cargs:Ada', '-O0', '-gnata', '-gnato'],
                   cwd=work, check=True, stderr=subprocess.PIPE, text=True)
    return checked([work / BIN], work, 300)


def checked(command, work, timeout):
    try:
        run = subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return 'timeout', '', ''
    return run.returncode, run.stdout, run.stderr


def oracle(work):
    return checked(['python3', '-B', 'validation/tests/minute_statistics_oracle.py', work / BIN], work, 900)[:2]


def identity(work, stdout):
    (work / 'build/mutant.out').write_text(stdout)
    return checked(['python3', '-B', 'validation/tests/minute_statistics_identity.py', work / 'build/mutant.out'], work, 60)


def invalidate(work, path):
    for stale in [*(work / 'build/obj').rglob(path.stem + '.o'), *(work / 'build/lib').glob('*.a')]:
        stale.unlink()
    (work / BIN).unlink(missing_ok=True)


def judge(work, result, golden, reason):
    code, stdout, stderr = result
    if reason[0] == EVENT:
        raised = assertion(code, stderr, (ASSERTION, reason[1]))
        return f'raised: {raised}; oracle {oracle_detection(*oracle(work), *reason[2:])}'
    if reason[0] not in (GOLDEN, ORACLE):
        return 'raised: ' + assertion(code, stderr, reason)
    if code != 0:
        raise NotDetected(f'directed checks failed first: {code} {stderr[-200:]!r}')
    if (stdout == golden) != (reason[0] == ORACLE):
        raise NotDetected('golden ' + ('unchanged' if stdout == golden else 'changed'))
    if reason[0] == ORACLE:
        return 'oracle ' + oracle_detection(*oracle(work), reason[1])
    return 'golden changed and ' + identity_detection(*identity(work, stdout), reason[1])


def main():
    if sys.argv[1:] == ['--list']:
        print('\n'.join(name for name, *_ in FAULTS))
        return
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        for name in TREES:
            shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
        golden = (work / 'validation/tests/minute_statistics_golden.txt').read_text()

        def control():
            code, stdout, stderr = build(work)
            assert code == 0 and stdout == golden, ('clean control', code, stderr[-200:])
            identity_clean(*identity(work, stdout))
            r, = oracle_clean(*oracle(work))
            return f"{r['executions']} simulations, {r['captures']} captures, {r['exact']} exact, {r['ratios']} ratios"

        assert len({name for name, *_ in FAULTS}) == len(FAULTS)
        for name, unit, edits, _ in FAULTS:
            for anchor, _ in edits:
                assert (work / unit).read_text().count(anchor) == 1, (name, anchor)
        print('clean control:', control(), flush=True)
        selected = [f for f in FAULTS if not sys.argv[1:] or any(k in f[0] for k in sys.argv[1:])]
        assert selected, 'no such fault'
        for name, unit, edits, reason in selected:
            path = work / unit
            source = mutated = path.read_text()
            for anchor, replacement in edits:
                mutated = mutated.replace(anchor, replacement, 1)
            path.write_text(mutated)
            invalidate(work, path)
            try:
                print(f'{name}: detected ({judge(work, build(work), golden, reason)})', flush=True)
            except NotDetected as error:
                raise SystemExit(f'{name}: NOT DETECTED ({error})') from error
            except subprocess.CalledProcessError as error:
                raise SystemExit(f'{name}: DOES NOT BUILD ({error.stderr[-600:]})') from error
            path.write_text(source)
            invalidate(work, path)
            control()
        print(len(selected), 'mutations detected; clean controls (golden, identities and full oracle) passed')


if __name__ == '__main__':
    main()
