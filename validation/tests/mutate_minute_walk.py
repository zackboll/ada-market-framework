# SPDX-License-Identifier: Apache-2.0
"""Build each single edit in isolation; accept only its named runtime failure."""
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
W, H, R = 'windows', 'holdouts', 'holdouts-walk_forward'
FAULTS = [
    (W, 'Available_At >', 'Available_At >=', 'availability'),
    (H, 'Frame (Hash, M.Digest (History));', 'Frame (Hash, M.Digest (Input));', 'future'),
    (W, 'if Split.Kind = Rolling then', 'if False then', 'eviction'),
    (H, 'A.Ordinal_At (Ranked, 1)', 'A.Ordinal_At (Ranked, A.Count (Ranked))', 'account reset'),
    (R, 'return P.Run (Data, Self, Finance);\n      end Test;',
     'return P.Run (Data, Self, (Finance with delta Starting_Capital => 9_000_000_000));\n      end Test;',
     'holdout parity'),
    (R, 'if Evaluated /= 0 then', 'Stats.Mean_Return := (True, 0.0); if Evaluated /= 0 then', 'absence'),
    (R, 'Used := Used + Reserve +', 'Used := Used +', 'workload'),
    (H, "Frame (Hash, Objective.Name'Image);", 'null;', 'selection v2'),
    (R, 'Total := Total + Test.Total_Return;', 'Total := Total + Train.Total_Return;', 'aggregate'),
    (R, 'Have_Previous := Have_Current;', 'Have_Previous := Have_Previous or Have_Current;', 'adjacency'),
]


def build(work):
    subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', 'validation/tests/minute_walk_tests.gpr',
                    '-cargs:Ada', '-O0', '-gnata', '-gnato'], cwd=work, check=True)
    return subprocess.run([work / 'build/bin/test_minute_walk'], cwd=work, input='',
                          capture_output=True, text=True, timeout=60)


with tempfile.TemporaryDirectory() as directory:
    work = Path(directory)
    for name in ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization', 'validation',
                 'indicators', 'filesystem'):
        shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
    build(work).check_returncode()
    for unit, old, new, message in FAULTS:
        path = work / f'validation/src/market-validation-intraday-{unit}.adb'
        source = path.read_text()
        if old not in source:
            raise ValueError(old)
        path.write_text(source.replace(old, new, 1))
        result = build(work)
        if result.returncode <= 0 or f'ASSERTION_ERROR : {message}' not in result.stderr:
            raise AssertionError((message, result))
        print(message, result.stderr.strip(), flush=True)
        path.write_text(source)
        build(work).check_returncode()
    print('clean controls passed')
