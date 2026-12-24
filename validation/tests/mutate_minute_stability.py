# SPDX-License-Identifier: Apache-2.0
"""VALIDATION-015 mutation campaign in a disposable copy of the sources.

Every fault must compile and fail for its declared reason: one named exception of the directed
program, or exactly the declared discrepancies in complete, valid oracle evidence. A clean
control (golden and full oracle) runs before the campaign and after every fault.
Arguments select faults by substring; --list prints the inventory.
"""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).parent))
from minute_stability_detection import ASSERTION, FAILURE, NotDetected, assertion, oracle_clean, oracle_detection  # noqa: E402

V = 'validation/src/market-validation-intraday-'
B, S, C = V + 'stability_builder.adb', V + 'stability.adb', V + 'holdouts-continuous-stability.adb'
N = 'optimization/src/market-optimization-intraday_analysis.adb'


def moves(*names):
    return 'oracle', [f'{where}.{name}' for where in ('edges', 'compare') for name in names]


IDENTITY = 'oracle', ['evidence', 'id']
COORDINATES = 'O.At_Ordinal (Grid, {})'
REVERSED = ('O.At_Ordinal (O.Create_Grid ([for I in 1 .. O.Shape_Of (Grid)\'Length =>\n'
            '                       O.Shape_Of (Grid) (O.Shape_Of (Grid)\'Length + 1 - I)]), {})')
NEAR = '''         for Axis of Near loop
            Include (Result, Adjacent (Item, Axis.Before, Target.Name));
            Include (Result, Adjacent (Item, Axis.After, Target.Name));
         end loop;
'''
FAR = '''         for Axis in Near'Range loop
            Include (Result, Adjacent (Item, Near (Axis).Before, Target.Name));
            declare
               Next : Natural := Near (Axis).After;
            begin
               while Next /= 0 and then not Status_At (Item, Next).Executed loop
                  Next := Grid_Walk.Around (Grid_Of (Item), Next) (Axis).After;
               end loop;
               Include (Result, Adjacent (Item, Next, Target.Name));
            end;
         end loop;
'''
BRIDGE = '''                     function Chosen return Positive is
                     begin
                        for J in reverse 1 .. Index - 1 loop
                           if R.Rows (J).Selected then
                              return J;
                           end if;
                        end loop;
                        return Index - 1;
                     end Chosen;
                     Prior : Fold renames R.Rows (Chosen);
'''

SAME_GRID = 'if F.Selected and then F.Grid_ID = Base.Grid_ID then'
ENDS = "Boolean'Pos (Chosen = 1 or else Chosen = Last);"
ADVERSE = '(if Target.Prefer = Maximize then Result.Minimum else Result.Maximum)', 'Result.Minimum'

#  Name, source, unique edits, declared reason. Each fault is one defect; a fault with two
#  edits applies the same defect to both operands.
FAULTS = [
    ('winner ordinals compared instead of parameter identities', B,
     [('T.Known and then Before /= After', 'T.Known and then Old /= Current')],
      (ASSERTION, 'same parameter at another ordinal')),
    ('missing fold bridged', B, [('                     Prior : Fold renames R.Rows (Index - 1);\n', BRIDGE)],
     (ASSERTION, 'reconcile walk')),
    ('run not reset at a missing fold', B, [('                  Run := 0;\n', '')], (ASSERTION, 'C longest run')),
    ('run not reset at a change', B, [('(if T.Changed then 1 else Run + 1)', 'Run + 1')], (ASSERTION, 'A longest run')),
    ('change rate over scheduled folds', B, [('/ Real (R.Adjacent)', '/ Real (R.Scheduled)')], (ASSERTION, 'A change rate')),
    ('zero change rate without coverage', B,
     [('Real (R.Adjacent));\n', 'Real (R.Adjacent));\n         else\n            R.Change_Rate := (True, 0.0);\n')],
     (ASSERTION, 'C coverage')),
    ('one mode instead of all tied modes', S,
     [('= Item.Mode_Count);', '= Item.Mode_Count and then Item.Frequency.First_Key = Parameter_ID);')], (ASSERTION, 'A modes')),
    ('mode count of the last winner', B, [("Natural'Max (R.Mode_Count, Total)", 'Total')], ('oracle', ['mode'])),
    ('axis names omitted from the grid', B, [('for Index in 0 .. Shape (Axis)', 'for Index in 1 .. Shape (Axis)')],
     (ASSERTION, 'changed axis names')),
    ('parameter mapping omitted from the grid', B, [('         Frame (Hash, A.Parameter_At (List, Ordinal));', '         null;')],
     (ASSERTION, 'changed mapping')),
    ('unverified import compared', B, [('if Same and then T.Known then', 'if Same then')], (ASSERTION, 'unverified import')),
    ('first axis varies fastest', B, [(COORDINATES.format(x), REVERSED.format(x)) for x in ('Old', 'Current')],
     moves('axes', 'manhattan', 'maximum')),
    ('largest step reported as Manhattan distance', B, [('T.Manhattan + Steps', "Natural'Max (T.Manhattan, Steps)")],
     (ASSERTION, 'E total distance')),
    ('total movement reported as largest step', B, [("Natural'Max (T.Maximum, Steps)", 'T.Maximum + Steps')],
     (ASSERTION, 'E largest step')),
    ('requested K used as the overlap denominator', B, [("Real (Natural'Min (L, R))", 'Real (K)')],
     (ASSERTION, 'actual top sizes')),
    ('intersection over the whole current ranking', B, [('Position <= R and then In_Top (Ordinal)', 'In_Top (Ordinal)')],
     (ASSERTION, 'A top one 1')),
    ('Jaccard over summed sizes', B, [('Real (L + R - T.Overlap)', 'Real (L + R)')], (ASSERTION, 'A top two 1')),
    ('currently eligible counted as jointly eligible', B,
     [("Boolean'Pos (A.Eligible (A.Status_At (Left, Ordinal)))", '1')], moves('shared')),
    ('excluded previous winner reported as executed', B,
     [('T.Decision := A.Status_At (Right, Old);', 'T.Decision := (A.Status_At (Right, Old) with delta Executed => True);')],
     (ASSERTION, 'excluded previous winner')),
    ('worst rank invented for an unranked winner', B,
     [('                  T.Fraction :=', "                  T.Rank := (if T.Rank = 0 then A.Count (Right) + 1 else T.Rank);\n                  T.Fraction :=")],
     (ASSERTION, 'rank of an excluded previous winner')),
    ('excluded immediate neighbor skipped', N, [(NEAR, FAR)], (ASSERTION, 'excluded neighbor')),
    ('unavailable difference counted as zero', B,
     [('         return (Kind => A.Absent);\n      end if;', '         return (A.Approximate, 0.0);\n      end if;')],
     (ASSERTION, 'unavailable metric')),
    ('threshold direction ignored', N,
     [('if not Worse (Compare (Neighbor.Value, Threshold), Target.Prefer) then',
       'if not Worse (Compare (Neighbor.Value, Threshold), Maximize) then')], (ASSERTION, 'minimize threshold')),
    ('adverse movement direction ignored', N, [ADVERSE], ('oracle', ['folds.adverse'])),
    ('threshold exclusive', N,
     [('if not Worse (Compare (Neighbor.Value, Threshold), Target.Prefer) then',
       'if Worse (Compare (Threshold, Neighbor.Value), Target.Prefer) then')], (ASSERTION, 'E neighborhood')),
    ('runner-up minus winner', B, [('Money_Change (X.Amount) - Money_Change (Y.Amount)', 'Money_Change (Y.Amount) - Money_Change (X.Amount)')],
     (ASSERTION, 'A local surface')),
    ('release drawdown reported for the session clock', B,
     [('A.Value_At (F.Ranking, F.Winner, Name);',
       'A.Value_At\n           (F.Ranking, F.Winner, (if A."=" (Name, A.Session_Maximum_Drawdown) then A.Release_Maximum_Drawdown else Name));')],
     (ASSERTION, 'metric SESSION_MAXIMUM_DRAWDOWN')),
    ('winner omitted from its ties', B, [('         F.Tied := F.Tied + 1;', "         F.Tied := F.Tied + Boolean'Pos (Position > 1);")],
     (ASSERTION, 'ties before ordinal')),
    ('continuous funding reset', C, [('Opening_Equity => L.Opening.Equity', 'Opening_Equity => Item.Data (1).Opening.Equity')],
     (ASSERTION, 'D uninterrupted equity')),
    ('return invented at zero entry equity', C,
     [('Change => L.Period_Return', 'Change => (if L.Period_Return.Available then L.Period_Return else (True, 0.0))')],
     (ASSERTION, 'zero entry equity')),
    ('foreign frozen schedule accepted', C, [('if Schedule_Digest (Item) /= Base.Schedule_ID then', 'if Count (Item) = 0 then')],
     (FAILURE, 'foreign schedule accepted')),
    ('parent omitted from the identity', B, [('      Frame (Hash, Parent);\n', '')], (ASSERTION, 'scenario provenance')),
    ('funding mode omitted from the identity', B, [("      Frame (Hash, Funding'Image);\n", '')], ('oracle', ['id'])),
    ('winning parameter omitted from the identity', B, [('                  Frame (Hash, F.Parameter_ID);\n', '')], IDENTITY),
    ('selection identity omitted', B, [('               Frame (Hash, F.Selection_ID);\n', '')], IDENTITY),
    ('threshold rounded in the identity', B,
     [('Ratio_Field (Hash, Rules.Threshold.Value)', "Frame (Hash, Rules.Threshold.Value'Image)")], IDENTITY),
    ('line axis omitted from the identity', B, [('      Number (Hash, Long_Long_Integer (Rules.Axis));\n', '')], IDENTITY),
    ('plane axis omitted from the identity', B, [('      Number (Hash, Long_Long_Integer (Rules.Second));\n', '')], IDENTITY),
    ('axis value counted over other grids', S, [(SAME_GRID, 'if F.Selected then')], (ASSERTION, 'selections of other grids')),
    ('axis value counted over grids of the same size', S, [(SAME_GRID, 'if F.Selected and then F.Raw = Base.Raw then')],
     (ASSERTION, 'selections of other grids')),
    ('axis value counted over other mappings of the same shape', S,
     [(SAME_GRID, 'if F.Selected and then O."=" (O.Shape_Of (A.Grid_Of (F.Ranking)), O.Shape_Of (A.Grid_Of (Base.Ranking))) then')],
     (ASSERTION, 'selections of other grids')),
    ('every selection counted as an endpoint', S, [(ENDS, '1;')], (ASSERTION, 'interior and end positions')),
    ('last position not counted as an endpoint', S, [(ENDS, "Boolean'Pos (Chosen = 1);")], (ASSERTION, 'interior and end positions')),
    ('singleton axis counted as two endpoints', S, [(ENDS, "Boolean'Pos (Chosen = 1) + Boolean'Pos (Chosen = Last);")],
     (ASSERTION, 'singleton axis endpoints')),
    ('annualized Sharpe reported for the session clock', B,
     [('A.Value_At (F.Ranking, F.Winner, Name);',
       'A.Value_At\n           (F.Ranking, F.Winner, (if A."=" (Name, A.Session_Sharpe) then A.Annualized_Sharpe else Name));')],
     (ASSERTION, 'available SESSION_SHARPE')),
    ('cumulative commissions reported for a fold', C, [('Commissions => L.Changes.Commissions', 'Commissions => L.Closing.Commissions')],
     (ASSERTION, 'charged commissions')),
    ('cumulative slippage reported for a fold', C, [('Slippage => L.Changes.Slippage', 'Slippage => L.Closing.Slippage')],
     (ASSERTION, 'charged slippage')),
    ('Pareto frontier compared as a ranking', B,
     [('A.Method (Left) /= A.Lexicographic or else A.Method (Right) /= A.Lexicographic', 'A.Method (Right) /= A.Lexicographic')],
     (FAILURE, 'frontier compared')),
    ('fold ceiling ignored', B,
     [('Charge (Used.Folds, Bounds.Folds, 1, Folds, "folds");\n      Charge (Used.Trans',
       'Charge (Used.Folds, Work_Count\'Last, 1, Folds, "folds");\n      Charge (Used.Trans')], (FAILURE, 'admitted folds')),
    ('candidate ceiling ignored', B, [('Bounds.Candidates,', "Work_Count'Last,")], (FAILURE, 'admitted candidates')),
    ('transition ceiling ignored', B, [('Bounds.Transitions,', "Work_Count'Last,")], (FAILURE, 'admitted transitions')),
    ('query ceiling ignored', B, [('Bounds.Queries,', "Work_Count'Last,")], (FAILURE, 'admitted queries')),
    ('cell ceiling ignored', B, [('Bounds.Cells, Cells,', "Work_Count'Last, Cells,")], (FAILURE, 'admitted cells')),
    ('scenario fold ceiling ignored', B,
     [('Charge (Used.Folds, Bounds.Folds, 1, Folds, "folds");\n         Charge (Used.Cells',
       'Charge (Used.Folds, Work_Count\'Last, 1, Folds, "folds");\n         Charge (Used.Cells')],
     (FAILURE, 'scenario admitted folds')),
    ('scenario cell ceiling ignored', B, [('Bounds.Cells, 2 *', "Work_Count'Last, 2 *")], (FAILURE, 'scenario admitted cells')),
    ('admission overflow unchecked', B,
     [('if Copies > 0 and then Units > (Limit - Total) / Copies then', 'if Units * Copies > Limit - Total then')],
     (FAILURE, 'unchecked overflow')),
]
PROJECT = 'validation/tests/minute_stability_tests.gpr'
BIN = 'build/bin/test_minute_stability'
TREES = ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization', 'validation',
         'indicators', 'filesystem')


def checked(command, work, timeout):
    try:
        run = subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return 'timeout', '', ''
    return run.returncode, run.stdout, run.stderr


def build(work):
    """A build failure propagates and is never a detection."""
    subprocess.run(['gprbuild', '-q', '-p', '-m2', '-j8', '-P', PROJECT, '-cargs:Ada', '-O0', '-gnata', '-gnato'],
                   cwd=work, check=True, stderr=subprocess.PIPE, text=True)
    return checked([work / BIN], work, 300)


def oracle(work):
    return checked(['python3', '-B', 'validation/tests/minute_stability_oracle.py', work / BIN], work, 900)[:2]


def invalidate(work, path):
    for stale in [*(work / 'build/obj').rglob(path.stem + '.o'), *(work / 'build/lib').glob('*.a')]:
        stale.unlink()
    (work / BIN).unlink(missing_ok=True)


def judge(work, result, reason):
    code, _, stderr = result
    if reason[0] != 'oracle':
        return 'raised: ' + assertion(code, stderr, reason)
    if code != 0:
        raise NotDetected(f'directed checks failed first: {code} {stderr[-200:]!r}')
    return 'oracle: ' + oracle_detection(*oracle(work), reason[1])


def main():
    if sys.argv[1:] == ['--list']:
        print('\n'.join(name for name, *_ in FAULTS))
        return
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        for name in TREES:
            shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
        golden = (work / 'validation/tests/minute_stability_golden.txt').read_text()

        def control():
            code, stdout, stderr = build(work)
            assert code == 0 and stdout == golden, ('clean control', code, stderr[-200:])
            record = oracle_clean(*oracle(work))
            return f"{record['reports']} reports, {record['exact values']} exact, {record['ratios']} ratios"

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
                print(f'{name}: detected ({judge(work, build(work), reason)})', flush=True)
            except NotDetected as error:
                raise SystemExit(f'{name}: NOT DETECTED ({error})') from error
            except subprocess.CalledProcessError as error:
                raise SystemExit(f'{name}: DOES NOT BUILD ({error.stderr[-900:]})') from error
            path.write_text(source)
            invalidate(work, path)
            control()
        print(len(selected), 'mutations detected; clean controls (golden and full oracle) passed')


if __name__ == '__main__':
    main()
