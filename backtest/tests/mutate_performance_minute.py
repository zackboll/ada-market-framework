# SPDX-License-Identifier: Apache-2.0
"""Compile checked variants in a disposable copy. Require exact runtime diagnostics."""
from pathlib import Path
import shutil
import subprocess
import tempfile

FAULTS = [
    ('clock', 'V.Timing.Available_At, V.Equity', 'V.Timing.Label, V.Equity'),
    ('trading day', 'Next.Timing.Day /= V.Timing.Day',
     'Next.Timing.Available_At (1 .. 10) /= V.Timing.Available_At (1 .. 10)'),
    ('warm', 'V : constant Portfolios.Valuation := Portfolios.Valuation_At (Source, Index);',
     '''V : constant Portfolios.Valuation :=
            (if Index = 1 and then Portfolios.Release_Count (Source, Replay.Warm_Up) > 0 then
                (Portfolios.Minute_At (Source, 1), Portfolios.Initial_Balances (Source), 0, 0)
             else Portfolios.Valuation_At (Source, Index));'''),
    ('empty', 'Push (R, Result.Releases, Current, V, I, V.Stale_Held > 0, Row);',
     '''if I = 1 or else V.Stale_Flat = 0 or else V.Equity /= R.Previous then
            Push (R, Result.Releases, Current, V, I, V.Stale_Held > 0, Row); end if;'''),
    ('baseline', 'Base : constant Location := (0, V.Timing, V.Timing.Label, Initial);',
     'Base : constant Location := (1, V.Timing, V.Timing.Available_At, Money.Amount\'Max (1, V.Equity));'),
    ('flat', 'if V.Stale_Held > 0 then', 'if V.Stale_Held + V.Stale_Flat > 0 then'),
    ('carry', 'Close_Group;\n                  First := I;',
     'Close_Group; R.Peak := Base; First := I;'),
    ('ordering', 'Greater (Loss, State.Peak.Equity, Worst.Loss, Worst.Peak.Equity)',
     'Row.Drawdown_Fraction > Worst.Magnitude'),
    ('peak tie', 'Current.Equity > State.Peak.Equity', 'Current.Equity >= State.Peak.Equity'),
    ('trough tie', 'Greater (Loss, State.Peak.Equity, Worst.Loss, Worst.Peak.Equity)',
     'Loss > 0 and then not Greater (Worst.Loss, Worst.Peak.Equity, Loss, State.Peak.Equity)'),
    ('zero', 'Daily.Period_Return (State.Previous, Current.Equity)',
     '(if State.Previous = 0 then (True, 0.0) else Daily.Period_Return (State.Previous, Current.Equity))'),
    ('sample', 'State.M2 / Ratio (N - 1)', 'State.M2 / Ratio (N)'),
    ('per period', 'Stats.Mean.Value / Stats.Deviation.Value',
     'Stats.Mean.Value / Stats.Deviation.Value * Math.Sqrt (390.0)'),
    ('recovery', 'Current.Equity >= Worst.Peak.Equity', 'Current.Equity > Worst.Peak.Equity'),
    ('endpoint', 'Data.Sessions (Result.Sessions.Count) := Row;',
     '''Data.Sessions (Result.Sessions.Count) := Row;
            Data.Sessions (Result.Sessions.Count).Last := Data.Releases (First).Last;'''),
]


def run():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for folder in ('gpr', 'src', 'backtest', 'storage/interface', 'replay/src', 'strategies/src',
                       'sync/planner', 'filesystem'):
            shutil.copytree(folder, root/folder)
        body = root/'backtest/src/market-backtest-intraday-performance.adb'
        source = body.read_text()
        for name, old, new in [('clean', '', ''), *FAULTS, ('clean', '', '')]:
            if old and source.count(old) != 1:
                raise ValueError(name)
            body.write_text(source.replace(old, new) if old else source)
            # Force the changed body to compile even on coarse timestamp filesystems.
            (root/'build/obj/backtest'/body.with_suffix('.o').name).unlink(missing_ok=True)
            subprocess.run(['gprbuild', '-p', '-q', '-j8', '-P', 'backtest/tests/portfolio_minute_tests.gpr',
                            'test_performance_minute.adb'], cwd=root, check=True, timeout=180)
            p = subprocess.run([root/'build/bin/test_performance_minute'], text=True, capture_output=True, timeout=30)
            if old:
                if p.returncode <= 0 or p.stderr.strip() != 'raised PROGRAM_ERROR : performance:'+name:
                    raise RuntimeError(name, p.returncode, p.stdout, p.stderr)
            else:
                p.check_returncode()
                assert p.stdout.strip() == 'minute performance core passed'
            print(name, 'detected' if old else 'passed', flush=True)


if __name__ == '__main__':
    run()
