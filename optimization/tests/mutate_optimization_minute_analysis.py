# SPDX-License-Identifier: Apache-2.0
"""Disposable compiled mutants of the intraday analysis (OPTIMIZATION-006).

usage: mutate_optimization_minute_analysis.py [MUTANT ...]

Copies the sources into a temporary tree, builds a clean control, then
applies one mutant at a time to the analysis bodies. Every mutant must
compile and then be detected for its intended reason: a named Ada assertion
in the actual-simulation or fabricated test, or a named oracle discrepancy.
A compile error, a timeout or detection for another reason fails the
campaign. A second clean control runs after the last mutant. No production
source contains a mutation hook.
"""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ANALYSIS = 'optimization/src/market-optimization-intraday_analysis.adb'
SWEEPS = 'optimization/src/market-optimization-intraday_analysis-from_sweeps.adb'
ORDER = 'optimization/src/market-optimization-selection_order.adb'
WALK = 'optimization/src/market-optimization-grid_walk.adb'
ACTUAL = 'build/bin/minute-analysis-mut/test_optimization_minute_analysis'
FABRICATED = 'build/bin/minute-analysis-mut/test_minute_analysis_fabricated'
ORACLE = ['python3', '-B', 'optimization/tests/minute_analysis_oracle.py', 'minute-analysis-mut', '--scenarios', '400']

# (name, unit, old text, new text, program, expected reason in output)
CASES = [
    ('reversed objective direction', ANALYSIS,
     'return (if Order = Equal then 0 elsif Worse (Order, Normal (Index).Prefer) then 1 else -1);',
     'return (if Order = Equal then 0 elsif Worse (Order, Normal (Index).Prefer) then -1 else 1);',
     ACTUAL, 'equity ranking'),
    ('ordinal tie-break', ORDER, 'return Left < Right;', 'return Left > Right;', ACTUAL, 'equity ranking'),
    ('missing value as zero', ANALYSIS,
     '''         return (Kind => Absent);
      elsif Nonnegative then''',
     '''         return (Approximate, 0.0);
      elsif Nonnegative then''', ACTUAL, 'single session'),
    ('exclusive threshold', ANALYSIS,
     'elsif Worse (Compare (Row.Values (Name), Rules (Name).Bound), Rules (Name).Prefer) then',
     'elsif Compare (Row.Values (Name), Rules (Name).Bound) = Equal or else '
     'Worse (Compare (Row.Values (Name), Rules (Name).Bound), Rules (Name).Prefer) then',
     ACTUAL, 'deferral filter'),
    ('filter eligibility', ANALYSIS,
     'not (Status.Rejected (Name) or Status.Missing_Filter (Name) or Status.Missing_Objective (Name))));',
     'not (Status.Missing_Filter (Name) or Status.Missing_Objective (Name))));',
     ACTUAL, 'deferral filter'),
    # An excluded row has no values to order; the realistic fault is marking
    # it executed, which exposes it to ranking eligibility and diagnostics.
    ('excluded row admitted to ranking', ANALYSIS,
     'Status : Decision := (Executed => Row.Executed, others => <>);',
     'Status : Decision := (Executed => True, others => <>);', ACTUAL, 'exclusion'),
    ('drawdown clocks exchanged', ANALYSIS,
     "when Release_Maximum_Drawdown => (Approximate, Magnitude (R.Maximum_Drawdown.Magnitude)),",
     "when Release_Maximum_Drawdown => (Approximate, Magnitude (S.Maximum_Drawdown.Magnitude)),",
     ACTUAL, 'release clock'),
    ('annualized projection', ANALYSIS,
     'when Annualized_Sharpe => Optional (Performance.Annualized_Sharpe),',
     'when Annualized_Sharpe => Optional (S.Sharpe),', FABRICATED, 'annualized projection'),
    ('dropped cash deferrals', ANALYSIS,
     'when Cash_Deferrals => Count_Of (Report.Cash_Deferrals),',
     'when Cash_Deferrals => Count_Of (0),', ACTUAL, 'cash deferrals'),
    ('Pareto dominance', ORDER,
     '''                     if Left_Better and not Right_Better then''',
     '''                     if Left_Better then''', ACTUAL, 'frontier'),
    ('identical tuples eliminated', ORDER,
     '''                     elsif Right_Better and not Left_Better then''',
     # First detected by the four identical complete rows of the 30-objective frontier.
     '''                     elsif not Left_Better then''', FABRICATED, 'maximum objective count'),
    ('neighbor wrapping', WALK,
     '''            if Indices (Axis) < Shape (Axis) then
               Result (Axis).After := Center + Step (Axis);
            end if;''',
     '''            if Indices (Axis) < Shape (Axis) then
               Result (Axis).After := Center + Step (Axis);
            else
               Result (Axis).After := Center - (Shape (Axis) - 1) * Step (Axis);
            end if;''', FABRICATED, 'boundary without wrapping'),
    ('excluded cells skipped', ANALYSIS,
     '(if Ordinal = 0 then (others => <>) else Cell_At (Item, Ordinal, Name));',
     '(if Ordinal = 0 then (others => <>) elsif not Status_At (Item, Ordinal).Executed '
     'and then Ordinal < Market.Optimization.Count (Grid_Of (Item)) then Cell_At (Item, Ordinal + 1, Name) '
     'else Cell_At (Item, Ordinal, Name));', FABRICATED, 'excluded neighbor reported'),
    ('neighborhood denominator', ANALYSIS,
     'Result.Fraction_Meeting := (True, Ratio (Result.Meeting) / Ratio (Result.Usable));',
     'Result.Fraction_Meeting := (True, Ratio (Result.Meeting) / Ratio (Result.Potential));',
     FABRICATED, 'usable denominator'),
    ('float money comparison', ANALYSIS,
     '''         when Monetary => (if Left.Amount < Right.Amount then Less
                           elsif Left.Amount > Right.Amount then Greater else Equal),''',
     '''         when Monetary => (if Long_Long_Float (Left.Amount) < Long_Long_Float (Right.Amount) then Less
                           elsif Long_Long_Float (Left.Amount) > Long_Long_Float (Right.Amount) then Greater
                           else Equal),''', FABRICATED, 'one quantum'),
    ('configuration identity', SWEEPS,
     'Data.Configurations.Append (Sweep.Configuration_At (Item, Ordinal));',
     'Data.Configurations.Append (Sweep.Parameter_At (Item, Ordinal));', ACTUAL, 'configuration identity'),
]


def build(root):
    proc = subprocess.run(
        ['gprbuild', '-q', '-p', '-j8', '-P', 'optimization/tests/optimization_minute_analysis_tests.gpr',
         '--subdirs=minute-analysis-mut', 'test_optimization_minute_analysis.adb',
         'test_minute_analysis_fabricated.adb', 'minute_analysis_oracle_driver.adb', '-cargs:Ada', '-O0'],
        cwd=root, capture_output=True, text=True, timeout=600)
    assert proc.returncode == 0, ('build', proc.stdout, proc.stderr)


def controls(root, label):
    build(root)
    for cmd in ([ACTUAL], [FABRICATED], ORACLE):
        subprocess.run(cmd, cwd=root, check=True, stdout=subprocess.DEVNULL, timeout=600)
    print(label, 'clean control passed', flush=True)


def main():
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        for folder in ('gpr', 'src', 'backtest', 'storage/interface', 'replay/src', 'strategies/src',
                       'sync/planner', 'filesystem', 'optimization', 'indicators/src'):
            shutil.copytree(folder, root / folder, ignore=shutil.ignore_patterns('build'))
        controls(root, 'before')
        detected = 0
        only = sys.argv[1:]
        for name, unit, old, new, program, reason in CASES:
            if only and name not in only:
                continue
            path = root / unit
            source = path.read_text()
            assert source.count(old) == 1, ('anchor', name)
            path.write_text(source.replace(old, new))
            try:
                build(root)
                proc = subprocess.run(ORACLE if program == 'oracle' else [program], cwd=root,
                                      capture_output=True, text=True, timeout=600)
                output = proc.stdout + proc.stderr
                assert proc.returncode != 0 and reason in output, (name, reason, output[-800:])
            finally:
                path.write_text(source)
            detected += 1
            print(f'{name}: detected ({reason})', flush=True)
        controls(root, 'after')
        assert only or detected == len(CASES)
        print(f'minute analysis mutants: {detected}/{len(CASES)} compiled and detected')


if __name__ == '__main__':
    main()
