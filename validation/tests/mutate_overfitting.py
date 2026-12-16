#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Each isolated compiled fault must fail its specific Ada assertion."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[2]
prefix = 'validation/src/market-validation-statistics-'
inference = prefix + 'inference.adb'
multiple = prefix + 'multiple_testing.adb'
cscv = prefix + 'overfitting-cscv.adb'
sweeps = 'optimization/src/market-optimization-sweeps.adb'
trials = prefix + 'trials.adb'
# Keep denominators, ranks, family membership and the candidate lifecycle
# independently observable. The harness never writes into the source checkout.
cases = [
    (inference, 'S := M.Sharpe.Value;', 'S := M.Annualized.Value;', 'period PSR'),
    (inference, 'M.M4.Value / M.M2.Value ** 2', 'M.M4.Value / M.M2.Value ** 2 - 3.0', 'Pearson'),
    (inference, 'if S.Available then', 'if S.Available and then S.Value > 0.0 then', 'trial burden'),
    (trials, 'C.Executed + Additional;', 'C.Executed + Additional + C.Skipped;', 'trial burden'),
    (inference, 'Real (N) * Ada.Numerics.e', 'Real (N) * 2.0', 'null maximum'),
    (multiple, 'M : constant Real := Real (Declared);', 'M : constant Real := Real (R.Available);', 'missing burden'),
    (multiple, "Real'Max (Running, Real (Declared - I + 1) * X.P)", 'Real (Declared - I + 1) * X.P', 'Holm maximum'),
    (multiple, "Real'Min (Running, Scale * M * X.P / Real (I))", 'Scale * M * X.P / Real (I)', 'BH minimum'),
    (cscv, 'X.Value > D.Training', 'Y.Value > D.Testing', 'training only'),
    (cscv, 'Evaluate (R, Mask);', 'if (Mask and 1) /= 0 then Evaluate (R, Mask); end if;', 'both orientations'),
    (cscv, 'if Y < D.Testing then', 'if Y > D.Testing then', 'worst first'),
    (cscv, 'return (Available => False);', 'return (True, 0.0);', 'undefined split'),
    (sweeps, 'if Curve /= null then', '''if Curve /= null then
                declare
                   Again : constant P.Result := Run_One (Row.Settings, Input, Schedule, Settings);
                begin
                   null;
                end;''', 'factory once'),
    (cscv, 'Anchor : constant Positive := (J - 1) * Width + 1;',
     'Anchor : constant Positive := 1;', 'partition-local Sharpe'),
    (trials, 'or S.Info.Stale /= Base.Info.Stale', '', 'common stale policy'),
    (trials, 'Frame (H, R.Metrics.Maximum_Drawdown.Trough_At);', '', 'drawdown trough identity'),
    (trials, 'Frame (H, R.Metrics.Maximum_Drawdown.Peak_At);', '', 'drawdown peak identity'),
    (trials, "Frame (H, R.Metrics.Maximum_Drawdown.Has_Loss'Image);", '', 'drawdown discriminant'),
]

with tempfile.TemporaryDirectory(prefix='market-qualification-') as directory:
    work = Path(directory)
    for name in filter(None, os.fsdecode(subprocess.check_output(['git', 'ls-files', '-z'], cwd=root)).split('\0')):
        target = work / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / name, target)
    for path, old, new, message in cases:
        file = work / path
        main = 'test_capture' if path == sweeps else 'test_overfitting'
        source = file.read_text()
        assert source.count(old) == 1, old
        time.sleep(1.1)  # GNAT ALI timestamps have one-second resolution.
        file.write_text(source.replace(old, new))
        result = subprocess.run(['gprbuild', '-p', '-j6', '-P', 'validation/tests/validation_tests.gpr',
                                 main + '.adb'], cwd=work, capture_output=True, text=True, timeout=240)
        assert not result.returncode and file.name in result.stdout, (message, result.stdout, result.stderr)
        test = subprocess.run([work / 'build/bin' / main], cwd=work, capture_output=True, text=True, timeout=60)
        assert test.returncode and 'ASSERTION_ERROR : ' + message in test.stderr, (message, test.stderr)
        print('rebuilt and rejected:', message, flush=True)
        file.write_text(source)
        # Ensure that restoring a unit also forces recompilation on the next build.
        time.sleep(1.1)
        file.touch()
