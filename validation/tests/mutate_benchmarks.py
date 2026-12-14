#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Compile and reject eight deliberate defects in a disposable source copy."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
RELATIVE = 'backtest/src/market-backtest-performance-relative.adb'
CONTINUOUS = 'validation/src/market-validation-benchmarks.adb'
MUTATIONS = [
    ('shifted returns', RELATIVE,
     [('NB : constant Big.Valid_Big_Integer := BN - DB;',
       "NB : constant Big.Valid_Big_Integer := Q (Benchmark (Benchmark'First + Natural'Min (K + 1, N - 1)).Equity) - DB;")],
     'period diagnostics', False),
    ('truncated range', RELATIVE,
     [("N : constant Natural := Strategy'Length;", "N : constant Natural := Natural'Min (Strategy'Length, Benchmark'Length);"),
      ("N /= Benchmark'Length or else Strategy_Periods", 'Strategy_Periods')],
     'range mismatch accepted', False),
    ('wrong beta denominator', RELATIVE,
     [('R.Beta := Finite (SB / BB);', 'R.Beta := Finite (SB / (if SS > 0.0 then SS else BB));')],
     "'beta'", False),
    ('population tracking error', RELATIVE, [('Math.Sqrt (AA / Divisor)', 'Math.Sqrt (AA / Ratio (N))')],
     "'tracking'", False),
    ('incorrect IR annualization', RELATIVE,
     [('R.Mean_Active.Value / Sigma * Annualizer', 'R.Mean_Active.Value / Sigma * Ratio (Strategy_Periods)')],
     "'information'", False),
    ('subtracted absolute drawdowns', RELATIVE,
     [('(True, Worst, Worst_From, Worst_To, Worst_To.Session - Worst_From.Session,',
       '(True, R.Strategy.Maximum_Drawdown.Magnitude - R.Benchmark.Maximum_Drawdown.Magnitude,\n'
       '                              Worst_From, Worst_To, Worst_To.Session - Worst_From.Session,')],
     "'drawdown'", False),
    ('reset at fold boundary', CONTINUOUS,
     [('Prior := Ending;', 'Prior := P.Initial_Balances (Passive);')],
     'exact continuous benchmark funding and costs', True),
    ('unavailable treated as zero', RELATIVE, [('R.Undefined := R.Undefined + 1;', 'R.Ties := R.Ties + 1;')],
     'undefined is not zero', False),
]

with tempfile.TemporaryDirectory(prefix='benchmark-mutants-') as scratch:
    target = Path(scratch)
    files = subprocess.check_output(['git', 'ls-files', '-zco', '--exclude-standard'], cwd=ROOT)
    for name in set(os.fsdecode(files).split('\0')) - {''}:
        source = ROOT / name
        if source.is_file():
            destination = target / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, destination)

    for label, path, changes, expected, example in MUTATIONS:
        source = target / path
        pristine = source.read_text()
        modified = pristine
        for before, after in changes:
            assert modified.count(before) == 1, (label, before)
            modified = modified.replace(before, after)
        source.write_text(modified)
        main = 'example_benchmarks' if example else 'test_benchmarks'
        project = 'examples/ada/api_examples.gpr' if example else 'validation/tests/validation_tests.gpr'
        build = subprocess.run(['gprbuild', '-p', '-j4', '-P', project, main + '.adb'], cwd=target,
                               text=True, capture_output=True, timeout=180)
        assert build.returncode == 0, (label, build.stdout, build.stderr)
        executable = target / 'build/bin' / main
        command = [str(executable)] if example else [
            'python3', '-B', str(target / 'validation/tests/benchmark_oracle.py'), str(executable)]
        run = subprocess.run(command, cwd=target, text=True, capture_output=True, timeout=60)
        assert run.returncode != 0 and expected in run.stderr, (label, run.stdout, run.stderr)
        print(f'compiled and rejected: {label} ({expected})', flush=True)
        source.write_text(pristine)