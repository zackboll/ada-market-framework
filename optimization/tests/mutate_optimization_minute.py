# SPDX-License-Identifier: Apache-2.0
"""Build isolated variants. Only named runtime failures count."""
from pathlib import Path
import resource
import shutil
import subprocess
import tempfile

FIXED = 'build/bin/test_optimization_minute'
ACCOUNT = 'build/bin/test_sweep_allocation'
IDS = ['python3', '-B', 'optimization/tests/check_minute_ids.py', FIXED]
CASES = [
    ('raw candidates', 'Size > Limits.Candidates or else ', '', 'PROGRAM_ERROR : raw candidate budget'),
    ('Cartesian', 'At_Ordinal (Shape, Ordinal)', 'At_Ordinal (Shape, Count (Shape) + 1 - Ordinal)', 'Cartesian'),
    ('discount exclusions', 'Size > Limits.Slot_Releases / Cost', 'Size > Limits.Slot_Releases / Cost + 1', 'raw workload'),
    ('discount warmup', 'Cost : constant Positive := Total.Expected;',
     'Cost : constant Positive := Positive\'Max (1, Total.Expected - 1);', 'raw workload'),
    ('capture', 'Ready > Capture.Max_Cells / Total.Releases', 'Ready > Capture.Max_Cells / Total.Releases + 1', 'capture budget'),
    ('double dispatch', 'Run_Sequential (Item);', 'Run_Sequential (Item); Run_Sequential (Item);', 'once'),
    ('previous funding', 'Run_One (Row.Settings, Settings)',
     'Run_One (Row.Settings, (Settings with delta Starting_Capital => '
     '(if Row.Ordinal = 1 then Settings.Starting_Capital else 10_500_000_000)))', 'FUNDING_LEAK'),
    ('account', 'return P.Run_With_Account (Input, Self, Finance);',
     'return P.Run (Input, Self, Finance);', 'ACCOUNT_FEEDBACK_REQUIRED'),
    ('clocks', 'Lap (Timing.Summary);', 'Result.Performance.Releases := Result.Performance.Sessions; Lap (Timing.Summary);', 'clocks'),
    ('stale', 'V.Stale_Held, V.Stale_Flat', '0, V.Stale_Flat', 'stale'),
    ('policy', 'Frame (Definition, Checked (Source.Policy));', 'null;', 'AssertionError: definition'),
    ('execution hash', 'Frame (Run_Hash, Trace);', 'null;', 'AssertionError: execution'),
    ('cleanup', 'Finish (Self, Failed);', 'null;', 'cleanup'),
]


def cap():
    resource.setrlimit(resource.RLIMIT_AS, (64000000, 64000000))


def build(root):
    subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', 'optimization/tests/optimization_minute_tests.gpr',
                    '-cargs:Ada', '-O0'], cwd=root, check=True)


def controls(root):
    build(root)
    for cmd in (IDS, [ACCOUNT]):
        subprocess.run(cmd, cwd=root, check=True, stdout=subprocess.DEVNULL)
    print('clean passed', flush=True)


def run(root):
    for folder in ('gpr', 'src', 'backtest', 'storage/interface', 'replay/src', 'replay/tests/sqlite', 'strategies/src',
                   'sync/planner', 'filesystem', 'optimization'):
        shutil.copytree(folder, root/folder)
    body = root/'optimization/src/market-optimization-intraday_sweeps.adb'
    runner = root/'strategies/src/market-strategies-intraday-runner.adb'
    controls(root)
    for name, old, new, reason in CASES:
        unit = runner if name == 'cleanup' else body
        source = unit.read_text()
        assert source.count(old) == 1, name
        unit.write_text(source.replace(old, new))
        build(root)
        cmd = IDS if reason.startswith('AssertionError') else [ACCOUNT if name == 'account' else FIXED]
        proc = subprocess.run(cmd, cwd=root, capture_output=True, text=True, timeout=30)
        assert proc.returncode > 0 and reason in proc.stderr, (name, proc.stderr)
        print(name, 'detected:', reason, flush=True)
        unit.write_text(source)
    for stage, marker, condition in [('extraction', 'Lap (Timing.Trace_Hashing);', 'Row.Ordinal = 3'),
                                     ('partial capture', 'Curve.Append', 'Row.Ordinal = 3 and I = 4')]:
        source = body.read_text()
        assert source.count(marker) == 1
        body.write_text(source.replace(marker, f'if {condition} then raise Constraint_Error; end if; {marker}'))
        build(root)
        out = subprocess.check_output([FIXED, 'fault'], cwd=root, text=True, preexec_fn=cap, timeout=60)
        assert out.strip() == 'fault cleanup passed'
        print(stage, '1000 bounded rejections passed', flush=True)
        body.write_text(source)
    controls(root)


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as directory:
        run(Path(directory))
