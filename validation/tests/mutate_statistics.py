#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Require eleven qualified mutants to build and fail their intended assertion."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
BOOT = Path("validation/src/market-validation-statistics-bootstrap.adb")
DIST = Path("validation/src/market-validation-statistics-distributions.adb")
MUTATIONS = [
    ("independently draw paired legs", BOOT, [
        ("Periods : Performance.Periods_Per_Year) return Metrics",
         "Periods : Performance.Periods_Per_Year; Other : access constant Indices := null) return Metrics"),
        ("First : Prepared renames Data (Path (Path'First));",
         "First : Prepared renames Data (Path (Path'First));\n"
         "      First_B : Prepared renames Data (if Other = null then Path (Path'First) else Other (Other'First));"),
        ("X : Prepared renames Data (I);", "X : Prepared renames Data (I);\n"
         "            Y : Prepared renames Data (if Other = null then I else Other (Other'First + K));"),
        ("Advance (B, X.Log_B, X.Zero_B);", "Advance (B, Y.Log_B, Y.Zero_B);"),
        ("First.B.Value + Mean_B", "First_B.B.Value + Mean_B"),
        ("V : Metrics;", "V : Metrics;\n                     Other : aliased Indices := (W.Path'Range => 1);"),
        ("V := Analyze (W.Data, W.Path, E.Paired, Annualizer, C.Periods);",
         "Generate (Stream, C.Method, E.Count, C.Block_Length, Other);\n"
         "                     V := Analyze (W.Data, W.Path, E.Paired, Annualizer, C.Periods, Other'Access);")],
     "paired path', 'BENCHMARK_RETURN'"),
    ("reverse within blocks", BOOT, [("Into (I) := Index;",
      "Into (I) := (Index - 1 + 2 * Remaining - Block_Length - 1) mod Source_Count + 1;")], "ordered wrap/truncation"),
    ("do not wrap", BOOT, [("if Index = Source_Count then 1 else Index + 1",
      "if Index = Source_Count then Source_Count else Index + 1")], "ordered wrap/truncation"),
    ("include final-block overrun", BOOT, [
        ("new Workspace (Item.Info.Count, Settings.Horizon, Settings.Replicates)",
         "new Workspace (Item.Info.Count, Settings.Horizon + 1, Settings.Replicates)"),
        ("Generate (Stream, C.Method, E.Count, C.Block_Length, W.Path);",
         "Generate (Stream, C.Method, E.Count, C.Block_Length, W.Path (1 ..\n"
         "                       (if C.Horizon mod C.Block_Length = 0 then C.Horizon else C.Horizon + 1)));") ,
        ("for I of W.Path loop", "for I of W.Path (1 .. (if C.Horizon mod C.Block_Length = 0 then\n"
         "                       C.Horizon else C.Horizon + 1)) loop"),
        ("V := Analyze (W.Data, W.Path, E.Paired, Annualizer, C.Periods);",
         "V := Analyze (W.Data, W.Path (1 .. (if C.Horizon mod C.Block_Length = 0 then\n"
         "                       C.Horizon else C.Horizon + 1)), E.Paired, Annualizer, C.Periods);")], "ordered index evidence"),
    ("sum rather than compound", BOOT, [("Answer (Total_Return) := Compound (S);",
      "Answer (Total_Return) := (True, Ratio (K) * (First.S.Value + Mean_S));")], "historical', 'TOTAL_RETURN'"),
    ("drop baseline drawdown", BOOT, [("Advance (S, X.Log_S, X.Zero_S);",
      "if K = 0 and then not X.Zero_S then S.Log_Peak := X.Log_S; end if;\n"
      "            Advance (S, X.Log_S, X.Zero_S);")], "MAXIMUM_DRAWDOWN"),
    ("restore wealth after ruin", BOOT, [("if Zero_Factor or else W.Ruined then", "if Zero_Factor then"),
      ("W.Correction := (Next - W.Log_Value) - Adjusted;", "W.Ruined := False;\n            W.Correction := (Next - W.Log_Value) - Adjusted;")],
     "ruin is absorbing"),
    ("population rather than sample variance", BOOT, [("Variance : constant Ratio := SS / Divisor;",
      "Variance : constant Ratio := SS / Ratio (K);")], "historical', 'SAMPLE_VARIANCE'"),
    ("fill unavailable statistics with zero", BOOT, [
        ("if V (K).Available then", "if True then"),
        ("W.Samples (K, Available (K)) := V (K).Value;",
         "W.Samples (K, Available (K)) := (if V (K).Available then V (K).Value else 0.0);")], "coverage"),
    ("compound arithmetic active returns", BOOT, [
        ("S, B, Relative : Wealth_Path;", "S, B, Relative, False_Relative : Wealth_Path;"),
        ("Advance (Relative, X.Log_Relative, S.Ruined);", "Advance (Relative, X.Log_Relative, S.Ruined);\n"
         "                  if X.Active.Value > -1.0 then\n"
         "                     Advance (False_Relative, Log_One_Plus (X.Active.Value, 1.0 + X.Active.Value), False);\n"
         "                  end if;"),
        ("Answer (Relative_Return) := Compound (Relative);", "Answer (Relative_Return) := Compound (False_Relative);")],
     "RELATIVE_RETURN"),
    ("use n instead of n-1 for quantile rank", DIST, [
        ("Long_Long_Integer (Sorted'Length - 1) * Long_Long_Integer (P)",
         "Long_Long_Integer'Min (Long_Long_Integer (Sorted'Length - 1) * 20_000,\n"
         "           Long_Long_Integer (Sorted'Length) * Long_Long_Integer (P))")], "distribution/percentile/interval"),
]

with tempfile.TemporaryDirectory(prefix="market-statistics-mutants-") as scratch:
    target = Path(scratch)
    files = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT)
    for name in filter(None, os.fsdecode(files).split("\0")):
        destination = target / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / name, destination)
    for label, path, edits, assertion in MUTATIONS:
        source = target / path
        original = source.read_text()
        mutated = original
        for before, after in edits:
            assert mutated.count(before) == 1, (label, before)
            mutated = mutated.replace(before, after)
        assert mutated != original
        # GNAT's ALI timestamp has one-second resolution. Fast consecutive
        # mutants in the same file must not reuse the previous object file.
        time.sleep(1.1)
        source.write_text(mutated)
        build = subprocess.run(["gprbuild", "-p", "-j4", "-P", "validation/tests/validation_tests.gpr", "test_statistics.adb"],
                               cwd=target, capture_output=True, text=True, timeout=180)
        assert build.returncode == 0 and path.name in build.stdout, (label, build.stdout, build.stderr)
        binary = str(target / "build/bin/test_statistics")
        run = subprocess.run([binary] if label == "restore wealth after ruin" else
                             ["python3", "-B", "validation/tests/statistics_oracle.py", binary, "oracle-only"],
                             cwd=target, capture_output=True, text=True, timeout=60)
        assert run.returncode and assertion in run.stderr, (label, run.returncode, run.stderr)
        print(f"compiled and rejected: {label} ({assertion})", flush=True)
        source.write_text(original)