#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Require compiled runtime failures for six deliberately broken implementations."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile


root = Path(__file__).resolve().parents[2]
ledger = "backtest/src/market-backtest-portfolios.adb"
driver = "backtest/src/market-backtest-portfolios-segmented.adb"
continuous = "validation/src/market-validation-continuous.adb"
mutations = (
    ("reset cash", ledger, "            procedure Retire is\n            begin",
     "            procedure Retire is\n            begin\n               Account.Cash := Settings.Starting_Capital;",
     "portfolio_accounting_identity", "phase=EXECUTING cause=MARKET.BACKTEST.EXECUTION_FAILURE"),
    ("reset basis", ledger, "                  Pos.Origin := 0;\n               end loop;\n            end Retire;",
     "                  Pos.Origin := 0;\n                  Pos.Basis := 0;\n               end loop;\n            end Retire;",
     "portfolio_accounting_identity", "phase=EXECUTING cause=MARKET.BACKTEST.EXECUTION_FAILURE"),
    ("keep obsolete targets", driver, "               Retire.all;", "               null;",
     "first callback sees cleared desired state", "fold=2 phase=EXECUTING cause=PROGRAM_ERROR"),
    ("replay warm-up into ledger", driver, "                  if Replay.Information (Batch).Stage = Replay.Evaluation then",
     "                  if Replay.Information (Batch).Occurred then", "unexpected_portfolio_release",
     "fold=1 phase=EXECUTING cause=MARKET.BACKTEST.EXECUTION_FAILURE"),
    ("rank held-out results", continuous,
     "                  Ranking : constant A.Selection := Selection_Evidence.Rank (Experiment, Filters, Objectives, Raw);",
     """                  function Rank_On_Test return A.Selection is
                     Test_First : constant Positive := Window.Testing.First.Sequence;
                     Test_Last : constant Positive := Window.Testing.Last.Sequence;
                     Test : aliased constant Replay.Snapshot := Replay.Slice (Input, Test_First, Test_First, Test_Last);
                     Held_Out : constant Sweep.Experiment := Train
                       (Test'Access, Openings (Test_First, Test_Last), (Raw, Raw * Slots * (Test_Last - Test_First + 1)));
                  begin
                     return Selection_Evidence.Rank (Held_Out, Filters, Objectives, Raw);
                  end Rank_On_Test;
                  Ranking : constant A.Selection := Rank_On_Test;""",
     "held-out changes cannot affect training evidence", "later bars and opens cannot change earlier evidence"),
    ("reset drawdown at fold", ledger, "               Stats.Metrics := Performance.Analyze (Settings.Starting_Capital, Initial_At, Observations, Settings.Periods);",
     """               Stats.Metrics := Performance.Analyze (Settings.Starting_Capital, Initial_At, Observations, Settings.Periods);
               if Segmented and then Observations'Length = 8 then
                  Stats.Metrics.Maximum_Drawdown := Performance.Analyze
                    (Observations (4).Equity, Data.Times (5).Opening.Opens_At,
                     Observations (5 .. 8), Settings.Periods).Maximum_Drawdown;
               end if;""", "drawdown spans two folds", "drawdown spans two folds"),
)

files = subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode().split("\0")
with tempfile.TemporaryDirectory(prefix="market-continuous-mutations-") as directory:
    work = Path(directory)
    for name in filter(None, files):
        if (root / name).is_file():
            (work / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(root / name, work / name)

    def build_and_run(*args):
        build = subprocess.run([os.environ.get("GPRBUILD", "gprbuild"), "-p", "-j4", "-P",
                                "validation/tests/validation_tests.gpr", "test_continuous.adb"],
                               cwd=work, capture_output=True, text=True, timeout=120)
        if build.returncode:
            raise RuntimeError("Mutation did not compile:\n" + build.stdout + build.stderr)
        return subprocess.run([work / "build/bin/test_continuous", *args], cwd=work, capture_output=True,
                              text=True, timeout=30)

    baseline = build_and_run()
    if baseline.returncode:
        raise SystemExit(baseline.stdout + baseline.stderr)
    for name, path, before, after, intended, expected in mutations:
        target = work / path
        original = target.read_text()
        if original.count(before) != 1:
            raise SystemExit(f"Mutation anchor not unique: {name}")
        try:
            target.write_text(original.replace(before, after))
            result = build_and_run(*(["selection"] if name == "rank held-out results" else []))
            if result.returncode == 0 or expected not in result.stderr:
                raise SystemExit(f"Mutation not detected: {name}:\n{result.stdout}{result.stderr}")
            print(f"Compiled and failed: {name} ({intended}): {result.stderr.strip()}")
        finally:
            target.write_text(original)