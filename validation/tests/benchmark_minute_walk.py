# SPDX-License-Identifier: Apache-2.0
"""Fresh Linux processes; time real phases only in a disposable source copy."""
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def compile_probe(work):
    for name in ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization', 'validation',
                 'indicators', 'filesystem'):
        shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
    body = work / 'validation/src/market-validation-intraday-holdouts.adb'
    source = 'with Ada.Real_Time; use Ada.Real_Time;\nwith Ada.Text_IO;\n' + body.read_text()
    for i, marker in enumerate(('History : aliased', 'E : constant Sweep.Experiment', 'Ranked : constant',
                                'Pool : constant', 'Run : constant P.Result', 'Trace, Identity :')):
        assert source.count(marker) == 1
        source = source.replace(marker, f'T{i} : constant Time := Clock;\n         ' + marker)
    output = '\n'.join(f"Ada.Text_IO.Put (To_Duration (T{i+1} - T{i})'Image);" for i in (0, 1, 2, 4))
    body.write_text(source.replace('P.Write_Trace', output + '\n            P.Write_Trace'))
    example = ROOT / 'examples/ada/example_minute_walk.adb'
    text = 'with Ada.Command_Line; with Ada.Real_Time; use Ada.Real_Time;\n' + example.read_text()
    text = text[:text.index('   Changes :')] + '''   F : constant Positive := Positive'Value (Ada.Command_Line.Argument (1));
   N : constant Positive := Positive'Value (Ada.Command_Line.Argument (2));
   Workers : constant Natural := Natural'Value (Ada.Command_Line.Argument (3));
   Kind : constant Market.Validation.Windows.Mode := Market.Validation.Windows.Mode'Value (Ada.Command_Line.Argument (4));
   Changes : array (1 .. F + 2) of Integer := [others => 1];
   function Date (D : Positive) return String is
      Day : constant String := Integer'Image (100 + (D - 1) mod 28 + 1);
      Month : constant String := Integer'Image (100 + (D - 1) / 28 + 1);
   begin
      return "2024-" & Month (3 .. 4) & "-" & Day (3 .. 4);
   end Date;
''' + text[text.index('   function Stamp'):]
    text = text.replace("Positive'Value (First (9 .. 10))", "Positive'Value (First (9 .. 10)) + 28 * (Positive'Value (First (6 .. 7)) - 1)")
    text = text.replace('Stamp (6,', 'Stamp (F + 2,').replace('Date (6)', 'Date (F + 2)')
    text = text[:text.index('   procedure Print')] + '''   Split : constant Configuration := (Kind, 1, (F + 2) * 5, 2, 1, 1, 0, 0, Reject);
   T_Start : constant Time := Clock;
   Plan : constant V.Windows.Plan := V.Windows.Generate (Input, Split, F);
   Planned : constant Time := Clock;
   R : constant Walk.Result := Walk.Run_Fixed
     (Input, Split, N, Source, Config, 250, [others => <>], Goals, Create'Access,
      Execution => (if Workers = 0 then O.Sequential else O.Parallel (Workers)));
   Before : constant Time := Clock;
   Stats : constant Walk.Summary := Walk.Describe (R);
   T_Finish : constant Time := Clock;
   Bytes : Long_Long_Integer := 0;
   procedure Measure (Evidence : Validation.Report) is
   begin
      Bytes := Bytes + Evidence'Size / 8 + Retained_Bytes (Evidence.Ranking);
   end Measure;
begin
   pragma Assert (Stats.Evaluated = F and Plan'Length = F);
   for I in 1 .. F loop
      Walk.Visit (R, I, Measure'Access);
   end loop;
   Put_Line (To_Duration (Planned - T_Start)'Image & To_Duration (T_Finish - Before)'Image &
             Walk.Workload (R)'Image & Bytes'Image & " " & Walk.Identity (R));
end Example_Minute_Walk;
'''
    tests = work / 'validation/tests'
    (tests / example.name).write_text(text)
    project = tests / 'minute_walk_tests.gpr'
    project.write_text(project.read_text().replace('test_minute_walk.adb', example.name))
    subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', project, '-cargs:Ada', '-O2', '-gnata', '-gnato'],
                   cwd=work, check=True)
    return work / 'build/bin' / example.stem


def sample(program, folds, size, workers, kind):
    with tempfile.TemporaryFile() as output:
        with subprocess.Popen([program, str(folds), str(size), str(workers), kind], stdout=output) as process:
            _, status, usage = os.wait4(process.pid, 0)
            process.returncode = os.waitstatus_to_exitcode(status)
            if process.returncode:
                raise RuntimeError((size, workers, process.returncode))
        output.seek(0)
        *times, plan, analysis, slots, retained, identity = output.read().split()
        assert len(times) == 4 * folds
        phases = [float(plan), *(sum(map(float, times[i::4])) for i in range(4)), float(analysis)]
        return [t * 1000 for t in phases], int(slots), int(retained), usage.ru_maxrss, identity


with tempfile.TemporaryDirectory() as directory:
    binary = compile_probe(Path(directory))
    print('mode folds raw workers plan_ms slice_ms train_ms selection_ms test_ms analysis_ms slots bytes peak_KiB')
    for kind in ('Rolling', 'Expanding'):
        for folds, size in ((4, 64), (16, 64), (64, 64), (4, 4096)):
            identities = set()
            for workers in (0, 4):
                runs = [sample(binary, folds, size, workers, kind) for _ in range(3)]
                identities.update(row[-1] for row in runs)
                medians = [f'{statistics.median(col):.4f}' for col in zip(*(r[0] for r in runs))]
                print(kind, folds, size, workers, *medians, *runs[0][1:3], max(r[3] for r in runs), flush=True)
            if len(identities) != 1:
                raise AssertionError((size, identities))
