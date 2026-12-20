# SPDX-License-Identifier: Apache-2.0
"""Bounded Linux phase benchmark. Instrument only a disposable build copy."""
from pathlib import Path
import os
import shutil
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def insert(source, marker, code):
    if source.count(marker) != 1:
        raise ValueError(marker)
    return source.replace(marker, code + '\n' + marker)


def compile_probe(work):
    for name in ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization', 'validation',
                 'indicators', 'filesystem'):
        shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
    body = work / 'validation/src/market-validation-intraday-holdouts.adb'
    source = 'with Ada.Real_Time; use Ada.Real_Time;\nwith Ada.Text_IO;\n' + body.read_text()
    for index, marker in enumerate(('History : aliased', 'E : constant Sweep.Experiment', 'Ranked : constant',
                                    'Selection : constant O.Digest', 'Pool : constant', 'Run : constant P.Result',
                                    'Trace, Identity :')):
        indent = ' ' * (9 if index < 5 else 12)
        source = insert(source, indent + marker, indent + f'T{index} : constant Time := Clock;')
    prints = '\n'.join(f'            Ada.Text_IO.Put (To_Duration (T{i+1} - T{i})\'Image);' for i in (0, 1, 2, 3, 5))
    body.write_text(insert(source, '            P.Write_Trace', prints))
    # Reuse the public example's admission, strategy and two-signal axis.
    example = ROOT / 'examples/ada/example_minute_validation.adb'
    text = 'with Ada.Command_Line;\n' + example.read_text()
    text = text[:text.index('      R : constant Validation.Report')] + '''      N : constant Positive := Positive'Value (Ada.Command_Line.Argument (1));
      Workers : constant Natural := Natural'Value (Ada.Command_Line.Argument (2));
      Values : Sizes (1 .. N / 2);
   begin
      for I in Values'Range loop
         Values (I) := I;
      end loop;
      declare
         R : constant Validation.Report := Validation.Run_Fixed
           (Input, (1, 0, 0, 1), Values,
            (To_Unbounded_String ("once"), To_Unbounded_String ("1"), To_Unbounded_String ("omit-3-2")),
            (Money.Parse ("100"), 2048.0, (Money.Parse ("1"), 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open),
            250, [others => <>], [(A.Final_Equity, A.Maximize), (A.Cash_Deferrals, A.Minimize)], Create'Access,
            Execution => (if Workers = 0 then Market.Optimization.Sequential else Market.Optimization.Parallel (Workers)));
         Pair : constant Validation.Comparison := Validation.Compare (R);
         Bytes : constant Long_Long_Integer := R'Size / 8 + A.Retained_Bytes (R.Ranking);
      begin
         pragma Assert (Pair.Raw = N and Pair.Completed = N - 1 and Pair.Available and R.Workers = Workers);
         Put_Line (Bytes'Image & " " & R.Validation_ID);
      end;
   end;
end Example_Minute_Validation;
'''
    tests = work / 'validation/tests'
    (tests / example.name).write_text(text)
    project = tests / 'validation_minute_tests.gpr'
    project.write_text(project.read_text().replace('test_validation_minute.adb', example.name))
    subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', project, '-cargs:Ada', '-O2', '-gnata', '-gnato'],
                   cwd=work, check=True)
    return work / 'build/bin' / example.stem


def sample(program, size, workers):
    with tempfile.TemporaryFile() as output:
        with subprocess.Popen([program, str(size), str(workers)], stdout=output) as process:
            _, status, usage = os.wait4(process.pid, 0)
            process.returncode = os.waitstatus_to_exitcode(status)
            if process.returncode:
                raise RuntimeError((size, workers, process.returncode))
        output.seek(0)
        *times, retained, identity = output.read().split()
        if len(times) != 5:
            raise ValueError(times)
        return [float(t) * 1000 for t in times], int(retained), usage.ru_maxrss, identity


with tempfile.TemporaryDirectory() as directory:
    binary = compile_probe(Path(directory))
    print('raw workers slice_ms train_ms rank_ms evidence_ms test_ms report_bytes peak_KiB')
    for size in (64, 256, 1024, 4096):
        identities = set()
        for workers in (0, 4):
            runs = [sample(binary, size, workers) for _ in range(3)]
            identities.update(row[3] for row in runs)
            medians = [f'{statistics.median(col):.4f}' for col in zip(*(r[0] for r in runs))]
            print(size, workers, *medians, max(r[1] for r in runs), max(r[2] for r in runs), flush=True)
        if len(identities) != 1:
            raise AssertionError((size, identities))
