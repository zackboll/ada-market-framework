# SPDX-License-Identifier: Apache-2.0
"""Qualify four deliberately incorrect implementations in a disposable checkout."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile


root = Path(__file__).resolve().parents[2]
runner = Path("validation/src/market-validation-sensitivity-runs.adb")
portfolio = Path("backtest/src/market-backtest-portfolios.adb")
actual = "(if I = Base then Baseline_Run else Run_One (Input, Schedule, Item, Effective, I, 0));"
portfolio_price = "Costs.Execution_Price (Open, Direction, Settings.Slippage);"
dispatch = """      function Simulate (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
                         Item : Sweep.Parameters; Finance : P.Configuration) return P.Result is
         Self : Strategies.Strategy'Class := Create (Item, Finance);
      begin
         return P.Run (Input, Self, Schedule, Finance);
      end Simulate;"""


def replace(text, old, new):
    assert old in text, old
    return text.replace(old, new, 1)


def hypothetical(text):
    text = replace(text, "      begin\n         return Report : Result do", """         function Fees_Only (Effective : P.Configuration) return Sweep.Outcome is
            Copy : Sweep.Outcome := Baseline_Run;
            use type Backtest.Money.Amount;
            Charge : constant Backtest.Money.Amount := 2 * Effective.Commission.Fixed;
         begin
            Copy.Report.Final.Equity := Copy.Report.Final.Equity - Charge;
            Copy.Report.Metrics.Net_Profit := Copy.Report.Metrics.Net_Profit - Charge;
            return Copy;
         end Fees_Only;
      begin
         return Report : Result do""")
    return replace(text, actual, "(if I = Base then Baseline_Run else Fees_Only (Effective));")


def double_slip(text):
    return replace(text, portfolio_price,
                   "Costs.Execution_Price (Costs.Execution_Price (Open, Direction, Settings.Slippage),"
                   " Direction, Settings.Slippage);")


def held_out_selection(text):
    start = text.index("   function Walk_Fixed\n")
    new = dispatch.replace("         Self : Strategies.Strategy'Class := Create (Item, Finance);", """         Held_Out : constant Sweep.Experiment := Sweep.Run_Fixed
           (Values, Source, (O.Max_Candidates, O.Max_Workload), Input, Schedule, Finance, Create);
         Winner : Sweep.Candidate := Sweep.Candidate_At (Held_Out, 1);
         use type Backtest.Money.Amount;""")
    new = new.replace("         return P.Run (Input, Self, Schedule, Finance);", """         for I in 2 .. Sweep.Count (Held_Out) loop
            declare
               Alternative : constant Sweep.Candidate := Sweep.Candidate_At (Held_Out, I);
            begin
               if Alternative.Result.Report.Metrics.Net_Profit > Winner.Result.Report.Metrics.Net_Profit then
                  Winner := Alternative;
               end if;
            end;
         end loop;
         declare
            Self : Strategies.Strategy'Class := Create (Winner.Settings, Finance);
         begin
            return P.Run (Input, Self, Schedule, Finance);
         end;""")
    return text[:start] + replace(text[start:], dispatch, new)


def reused_strategy(text):
    shared = "      Self : Strategies.Strategy'Class := Create (Item, Scenarios.Apply (Costs, Scenarios.Baseline_Of (Costs), Settings));\n"
    return replace(text, dispatch, shared + dispatch.replace("         Self : Strategies.Strategy'Class := Create (Item, Finance);\n", ""))


mutations = (
    ("hypothetical cost deduction", runner, hypothetical, "independent rounded combined oracle"),
    ("double slippage", portfolio, double_slip, "independent rounded combined oracle"),
    ("held-out reselection", runner, held_out_selection, "frozen winner financial oracle"),
    ("strategy state reuse", runner, reused_strategy, "sensitivity fold=0 scenario=1 cause=PROGRAM_ERROR"),
)

files = subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode().split("\0")
with tempfile.TemporaryDirectory(prefix="market-sensitivity-mutations-") as scratch:
    work = Path(scratch)
    # Copy tracked sources only, with current working bytes. No local settings,
    # build products, credentials or external datasets are needed.
    for name in filter(None, files):
        if (root / name).is_file():
            (work / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(root / name, work / name)

    def build_and_run():
        build = subprocess.run([os.environ.get("GPRBUILD", "gprbuild"), "-p", "-j4", "-P",
                                "validation/tests/validation_tests.gpr", "test_sensitivity.adb"],
                               cwd=work, capture_output=True, text=True, timeout=120)
        if build.returncode:
            raise RuntimeError(build.stdout + build.stderr)
        return subprocess.run([work / "build/bin/test_sensitivity"], cwd=work,
                              capture_output=True, text=True, timeout=30)

    clean = build_and_run()
    assert clean.returncode == 0, clean.stderr
    for label, path, mutate, diagnostic in mutations:
        file = work / path
        original = file.read_text()
        file.write_text(mutate(original))
        outcome = build_and_run()
        assert outcome.returncode != 0 and diagnostic in outcome.stderr, (label, outcome.stdout, outcome.stderr)
        file.write_text(original)
        print(f"mutation rejected: {label}: {diagnostic}", flush=True)