#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Build isolated deliberate faults; only the expected runtime failure counts."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile


root = Path(__file__).resolve().parents[2]
experiment = "validation/src/market-validation-continuous-sensitivity.adb"
ledger = "backtest/src/market-backtest-portfolios.adb"
segmented = "backtest/src/market-backtest-portfolios-segmented.adb"
example = "examples/ada/example_continuous_sensitivity.adb"

mutations = (
    ("train every scenario", experiment,
     "new Result'(Stress (Effective (I), Item.Data (Base).Run.all))",
     "new Result'(Original (Effective (Base)))", "four training factories plus six evaluation factories"),
    ("reset cash each fold", ledger, "            procedure Retire is\n            begin",
     "            procedure Retire is\n            begin\n               Account.Cash := Settings.Starting_Capital;",
     "fold=2 phase=EXECUTING cause=MARKET.BACKTEST.EXECUTION_FAILURE"),
    ("carry baseline settings into stress", experiment,
     "new Result'(Stress (Effective (I), Item.Data (Base).Run.all))",
     "new Result'(Stress (Effective (Base), Item.Data (Base).Run.all))", "exact final equity and non-monotonic costs"),
    ("freeze baseline target quantities", example,
     'Decide (Self.Item, Batch, Decisions, (if Balance.Cash >= M.Parse ("60") then 3.0 else 2.0));',
     "Decide (Self.Item, Batch, Decisions, 3.0);", "exact final equity and non-monotonic costs"),
    ("leave old targets active", segmented, "               Retire.all;", "               null;",
     "fold=2 phase=EXECUTING cause=PROGRAM_ERROR"),
    ("reset carried basis", ledger, "                  Pos.Origin := 0;\n               end loop;\n            end Retire;",
     "                  Pos.Origin := 0;\n                  Pos.Basis := 0;\n               end loop;\n            end Retire;",
     "fold=2 phase=EXECUTING cause=MARKET.BACKTEST.EXECUTION_FAILURE"),
    ("replace actual equity with a fee subtraction", experiment, "                  Reconcile (Run, Report);",
     """                  if I /= Base then
                     Report.Final.Equity := Backtest.Money.Amount
                       (Cost_Analysis.Exact_Change (Base_Report.Final.Equity) -
                        Cost_Analysis.Exact_Change (Report.Final.Commissions));
                  end if;
                  Reconcile (Run, Report);""", "exact final equity and non-monotonic costs"),
    ("reset drawdown per fold", ledger,
     "               Stats.Metrics := Performance.Analyze (Settings.Starting_Capital, Initial_At, Observations, Settings.Periods);",
     """               Stats.Metrics := Performance.Analyze (Settings.Starting_Capital, Initial_At, Observations, Settings.Periods);
               if Segmented and then Observations'Length = 8 then
                  Stats.Metrics.Maximum_Drawdown := Performance.Analyze
                    (Observations (4).Equity, Data.Times (5).Opening.Opens_At,
                     Observations (5 .. 8), Settings.Periods).Maximum_Drawdown;
               end if;""", "cross-fold drawdown and optional metrics"),
    ("rerun active strategy while benchmarking", example,
     '            Check (Calls.Count = Before, "post-processing must not rerun strategies");',
     """            declare
               Rerun : constant Costs.Experiment := Run (O.Sequential, Definitions, Bounds);
            begin
               Check (Costs.Count (Rerun) = 3, "unexpected synthetic rerun size");
            end;
            Check (Calls.Count = Before, "post-processing must not rerun strategies");""",
     "post-processing must not rerun strategies"),
)

# The generic parameter type is opaque to the engine. Model leakage explicitly
# at the synthetic factory, where a held-out cost decision substitutes candidate 2.
extra = (
    ("substitute parameters using stressed held-out data", example,
     "return Account_Rule'(P.Account_Strategy with Item => Item, Finance => Finance);",
     """return Account_Rule'(P.Account_Strategy with
        Item => (if Finance.Commission.Fixed /= 0 and then Calendar (12).Day > Calendar (9).Day then 2 else Item),
        Finance => Finance);""", "scenario=1 continuous fold=2 phase=EXECUTING cause=PROGRAM_ERROR"),
    ("share baseline portfolio across scenarios", experiment,
     "               declare\n                  Run : Result renames Item.Data (I).Run.all;",
     "               declare\n                  Run : Result renames Item.Data (Base).Run.all;",
     "exact final equity and non-monotonic costs"),
)

with tempfile.TemporaryDirectory(prefix="market-continuous-cost-mutations-") as directory:
    work = Path(directory)
    files = subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode().split("\0")
    for name in filter(None, files):
        if (root / name).is_file():
            (work / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(root / name, work / name)

    def build_and_run():
        build = subprocess.run([os.environ.get("GPRBUILD", "gprbuild"), "-p", "-j4", "-P",
                                "examples/ada/api_examples.gpr", "example_continuous_sensitivity.adb"],
                               cwd=work, capture_output=True, text=True, timeout=120)
        if build.returncode:
            raise RuntimeError("Mutation did not compile:\n" + build.stdout + build.stderr)
        return subprocess.run([work / "build/bin/example_continuous_sensitivity"], cwd=work,
                              capture_output=True, text=True, timeout=30)

    control = build_and_run()
    if control.returncode:
        raise SystemExit(control.stdout + control.stderr)
    for name, path, before, after, expected in (*mutations, *extra):
        target = work / path
        original = target.read_text()
        if original.count(before) != 1:
            raise SystemExit(f"Mutation anchor not unique: {name}")
        try:
            target.write_text(original.replace(before, after))
            result = build_and_run()
            if result.returncode == 0 or expected not in result.stderr:
                raise SystemExit(f"Mutation not detected: {name}:\n{result.stdout}{result.stderr}")
            print(f"Compiled and failed: {name}: {result.stderr.strip()}", flush=True)
        finally:
            target.write_text(original)