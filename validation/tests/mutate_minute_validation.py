# SPDX-License-Identifier: Apache-2.0
"""Build isolated single faults and require failing assertions between clean controls."""
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
FAULTS = {
    'training sees future': ('W.Training_First, W.Training_Last);', 'W.Training_First, M.Totals (Input).Releases);'),
    'selection uses spare budget': ('(N, N * Cost)', '(N, Limits.Slot_Releases - Reserve)'),
    'last instead of first': ('A.Ordinal_At (Ranked, 1)', 'A.Ordinal_At (Ranked, A.Count (Ranked))'),
    'missing reserve': ("Positive'Max (N, 1) > (Limits.Slot_Releases - Reserve) / Cost", 'N > Limits.Slot_Releases / Cost'),
    'skip warm-up': ('Input, W.Replay_First, W.Holdout_First,', 'Input, W.Holdout_First, W.Holdout_First,'),
    'omit objective': ("Frame (Hash, Objective.Name'Image);", 'null;'),
    'no test run': ('if A.Count (Ranked) = 0 then', 'if A.Count (Ranked) >= 0 then'),
}


def build(work):
    subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', 'validation/tests/validation_minute_tests.gpr',
                    '--subdirs=mutation', '-cargs:Ada', '-O0', '-gnata', '-gnato'], cwd=work, check=True)
    return subprocess.run([work / 'build/bin/mutation/test_validation_minute'], cwd=work,
                          capture_output=True, text=True, timeout=60)


with tempfile.TemporaryDirectory() as directory:
    work = Path(directory)
    for name in ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization', 'validation',
                 'indicators', 'filesystem'):
        shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
    source = work / 'validation/src/market-validation-intraday-holdouts.adb'
    original = source.read_text()
    build(work).check_returncode()
    for label, (old, new) in FAULTS.items():
        if original.count(old) != 1:
            raise ValueError(label)
        source.write_text(original.replace(old, new))
        result = build(work)
        if result.returncode <= 0 or 'raised ' not in result.stderr:
            raise AssertionError((label, result))
        print(label, result.returncode, result.stderr.strip(), flush=True)
        source.write_text(original)
        build(work).check_returncode()
    print('clean controls passed')
