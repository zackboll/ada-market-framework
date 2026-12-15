#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Compile isolated incorrect implementations and require specific runtime checks."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[2]
CLOCK = "validation/src/market-validation-regimes.adb"
FINANCE = "validation/src/market-validation-regimes-analysis.adb"
STABILITY = "validation/src/market-validation-stability.adb"
OPT = "optimization/src/market-optimization-analysis.adb"
LEAK = """function Leaked (Sequence : Positive) return Units is
               Value : Units := Price (Sequence - 1);
               procedure Read (Item : Bars.Bar) is
               begin
                  Value := Units'Integer_Value (Bars.Close_Price (Item));
               end Read;
            begin
               if Sequence <= N then
                  Replay.Visit_Observation (Input, Sequence, Slot, Read'Access);
               end if;
               return Value;
            end Leaked;
            procedure Evaluate (I : Positive) is"""

CASES = [
    ("own close", CLOCK, [("procedure Evaluate (I : Positive) is", LEAK),
                           ("Price (Last) - Base", "Leaked (I) - Base")], "direction boundary"),
    ("future volatility", CLOCK, [("procedure Evaluate (I : Positive) is", LEAK),
                                  ("Real (Price (J) - Price (J - 1))", "Real (Leaked (J + 2) - Price (J - 1))")],
     "prior volatility"),
    ("forward fill", CLOCK, [("Last_Missing := I;", "Close := Price (I - 1);")], "missing prior"),
    ("classify unknown", CLOCK, [("Record_Row (Result, C);", "if C.Label = Unknown then C.Label := Sideways_Low; end if; Record_Row (Result, C);")],
     "unknown and recovery"),
    ("population", CLOCK, [("Real (Rules.Window - 1)", "Real (Rules.Window)")], "sample volatility"),
    ("incompatible ordinals", STABILITY, [("Geometry (Left) = Geometry (Right)", "True")], "incompatible grids"),
    ("bridge missing winner", STABILITY, [("Run := 0;", "null;")], "selection gap"),
    ("count exclusion", OPT, [("if not Neighbor.Filter_Eligible or else Neighbor.Value.Kind = Absent then",
                              "if not Neighbor.Executed then Result.Meeting := Result.Meeting + 1; return; end if;\n"
                              "         if not Neighbor.Filter_Eligible or else Neighbor.Value.Kind = Absent then")],
     "excluded neighbor"),
    ("omit unknown P&L", FINANCE, [("C.Profit := C.Profit + Change;", "if T.Label /= Unknown then C.Profit := C.Profit + Change; end if;")],
     "regime reconciliation"),
    ("reset peak", FINANCE, [("Perf.Drawdown_Step (High, Now.Equity, Loss);",
                            "if Now.Ordinal > 1 and then Now.Label /= Row (Clock, Now.Ordinal - 1).Label then\n"
                            "            if Underwater > 0 then Finish (R, Now, False); end if;\n"
                            "            Peak := Now; High := Now.Equity;\n"
                            "         end if; Perf.Drawdown_Step (High, Now.Equity, Loss);")], "uninterrupted drawdown"),
    ("rerank by test", STABILITY, [("Row.Profit := F.Runs.Testing.Report.Metrics.Net_Profit;",
                                 "Row.Profit := F.Runs.Testing.Report.Metrics.Net_Profit;\n"
                                 "               if Wide (Row.Profit) < 0 then\n"
                                 "                  Row.Ranking := A.Rank (A.Assessed (F.Ranking), [(A.Net_Profit, A.Minimize)]);\n"
                                 "               end if;")], "training winner mismatch"),
]

with tempfile.TemporaryDirectory(prefix="market-regime-controls-") as directory:
    work = Path(directory)
    for name in filter(None, os.fsdecode(subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT)).split("\0")):
        target = work / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / name, target)
    for label, path, changes, assertion in CASES:
        source = work / path
        original = mutated = source.read_text()
        for before, after in changes:
            assert mutated.count(before) == 1, (label, before)
            mutated = mutated.replace(before, after)
        # GNAT ALI timestamps have whole-second resolution.
        time.sleep(1.1)
        source.write_text(mutated)
        project, main = (("validation/tests/validation_tests.gpr", "test_regimes") if label in ("own close", "future volatility")
                         else ("validation/tests/validation_tests.gpr", "test_stability") if path in (STABILITY, OPT)
                         else ("examples/ada/api_examples.gpr", "example_regimes"))
        build = subprocess.run(["gprbuild", "-p", "-j4", "-P", project, main + ".adb"], cwd=work,
                               text=True, capture_output=True, timeout=180)
        assert not build.returncode and source.name in build.stdout, (label, build.stdout, build.stderr)
        result = subprocess.run([work / "build/bin" / main], cwd=work, capture_output=True, text=True, timeout=60)
        assert result.returncode and assertion in result.stderr, (label, result.stdout, result.stderr)
        print(f"compiled and rejected: {label}: {assertion}", flush=True)
        source.write_text(original)
