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
    timing = 'with Ada.Real_Time; use Ada.Real_Time;\nwith Ada.Text_IO;\n'
    body = work / 'validation/src/market-validation-intraday-holdouts-continuous.adb'
    source = timing + body.read_text()
    for anchor, label in [('Criteria : constant', 'Begin_Run'), ('History : aliased', 'Begin_Train'),
                          ('Ranked : constant', 'Begin_Select')]:
        assert source.count(anchor) == 1
        source = source.replace(anchor, f'{label} : constant Time := Clock;\n      ' + anchor)
    for anchor in ('Output.Rate := Rate;', '               end;\n            exception',
                   "         Write_Trace (Output, Feed'Access);"):
        assert source.count(anchor) == 1, anchor
    source = source.replace('Output.Rate := Rate;', '''Ada.Text_IO.Put (To_Duration (Clock - Begin_Run)'Image);
         Output.Rate := Rate;''').replace('               end;\n            exception', '''                  Ada.Text_IO.Put (To_Duration (Begin_Select - Begin_Train)'Image);
                  Ada.Text_IO.Put (To_Duration (Clock - Begin_Select)'Image);
               end;
            exception''').replace('         Write_Trace (Output, Feed\'Access);', '''         declare
            Started : constant Time := Clock;
         begin
            Write_Trace (Output, Feed'Access);
            Ada.Text_IO.Put (To_Duration (Clock - Started)'Image);
         end;''')
    body.write_text(source)
    portfolio = work / 'backtest/src/market-backtest-intraday-portfolios.adb'
    source = timing + portfolio.read_text()
    for anchor in ('Warm : Account_Snapshot (Width);', 'Stage := Settlement;', 'Stage := Starting;'):
        assert source.count(anchor) == 1, anchor
    source = source.replace('Warm : Account_Snapshot (Width);', '''Warm : Account_Snapshot (Width);
                  Started : Time;
                  Measured : Boolean := False;''').replace('Stage := Settlement;', '''if Segmented and not Measured then
                        Ada.Text_IO.Put (To_Duration (Clock - Started)'Image);
                        Measured := True;
                     end if;
                     Stage := Settlement;''').replace('Stage := Starting;', 'Started := Clock; Stage := Starting;')
    portfolio.write_text(source)
    example = ROOT / 'examples/ada/example_minute_continuous.adb'
    text = 'with Ada.Command_Line; with Ada.Real_Time; use Ada.Real_Time;\n' + example.read_text()
    for anchor in ('   function Date', '   function Stamp', '   Split :', "Positive'Value (First (9 .. 10))",
                   'Stamp (3, 34)', 'Stamp (3, 35)', 'Date (3)', '1 .. 3 loop', 'Create ("A", Stamp', '[Key ("A")], Read'):
        assert text.count(anchor) == 1, anchor
    text = text[:text.index('   function Date')] + '''   F : constant Positive := Positive'Value (Ada.Command_Line.Argument (1));
   N : constant Positive := Positive'Value (Ada.Command_Line.Argument (2));
   Workers : constant Natural := Natural'Value (Ada.Command_Line.Argument (3));
   Kind : constant Market.Validation.Windows.Mode := Market.Validation.Windows.Mode'Value (Ada.Command_Line.Argument (4));
   Width : constant Positive := Positive'Value (Ada.Command_Line.Argument (5));
   function Date (D : Positive) return String is
      Day : constant String := Integer'Image (100 + (D - 1) mod 28 + 1);
      Month : constant String := Integer'Image (100 + (D - 1) / 28 + 1);
   begin
      return "2024-" & Month (3 .. 4) & "-" & Day (3 .. 4);
   end Date;
''' + text[text.index('   function Stamp'):]
    text = text.replace("Positive'Value (First (9 .. 10))", "Positive'Value (First (9 .. 10)) + 28 * (Positive'Value (First (6 .. 7)) - 1)")
    for minute in (34, 35):
        text = text.replace(f'Stamp (3, {minute})', f'Stamp (F + 2, {minute})')
    text = text.replace('Date (3)', 'Date (F + 2)').replace('1 .. 3 loop', '1 .. F + 2 loop')
    text = text.replace('Create ("A", Stamp', 'Create (To_String (Series.Symbol), Stamp')
    text = text.replace('[Key ("A")], Read', '(if Width = 1 then [Key ("A")] else [Key ("A"), Key ("B")]), Read')
    text = text[:text.index('   Split :')] + '''   Split : constant Configuration := (Kind, 1, (F + 2) * 5, 2, 1, 1, 0, 1, Reject);
   Started : constant Time := Clock;
   R : constant Live.Result := Live.Run_Fixed
     (Input, Split, N, Source, Config, 250, [others => <>], Goals, Create'Access,
      Execution => (if Workers = 0 then O.Sequential else O.Parallel (Workers)));
   Before : constant Time := Clock;
   Stats : constant Live.Summary := Live.Describe (R);
   Finished : constant Time := Clock;
   Bytes, Financial : Long_Long_Integer := 0;
   procedure Inspect (Ledger : P.Result) is
   begin
      Financial := P.Retained_Bytes (Ledger);
   end Inspect;
begin
   pragma Assert (Stats.Folds = F);
   Live.Visit_Portfolio (R, Inspect'Access);
   for I in 1 .. F loop
      declare
         Row : constant Live.Fold := Live.Fold_At (R, I);
      begin
         pragma Assert (Row.Workers = Workers);
         Bytes := Bytes + Row'Size / 8 + Retained_Bytes (Row.Ranking) +
           Long_Long_Integer (Width) * 2 * Live.State'Object_Size / 8;
      end;
   end loop;
   Put_Line (To_Duration (Finished - Before)'Image & To_Duration (Finished - Started)'Image &
             Live.Workload (R).Slot_Releases'Image & Financial'Image & Long_Long_Integer'Image (Bytes + Financial) & " " & Live.Identity (R));
end Example_Minute_Continuous;
'''
    tests = work / 'validation/tests'
    (tests / example.name).write_text(text)
    project = tests / 'minute_continuous_tests.gpr'
    config = project.read_text()
    for field in ('Source_Files', 'Main'):
        anchor = f'for {field} use ("test_minute_continuous.adb");'
        assert config.count(anchor) == 1, anchor
        config = config.replace(anchor, f'for {field} use ("{example.name}");')
    project.write_text(config)
    subprocess.run(['gprbuild', '-q', '-p', '-j6', '-P', project, '-cargs:Ada', '-O2', '-gnata', '-gnato'],
                   cwd=work, check=True)
    return work / 'build/bin' / example.stem


def sample(program, folds, size, workers, kind, width):
    with tempfile.TemporaryFile() as output:
        args = [program, str(folds), str(size), str(workers), kind, str(width)]
        with subprocess.Popen(args, stdout=output) as process:
            _, status, usage = os.wait4(process.pid, 0)
            process.returncode = os.waitstatus_to_exitcode(status)
            if process.returncode:
                raise RuntimeError((args, process.returncode))
        output.seek(0)
        plan, *times, trace, analysis, total, slots, financial, retained, identity = output.read().split()
        assert len(times) == 3 * folds
        phases = [float(plan), *(sum(map(float, times[i::3])) for i in range(3)), float(trace), float(analysis)]
        # Residual includes slice creation, dispatch, settlement and result ownership.
        phases.insert(4, float(total) - sum(phases))
        phases.append(float(total))
        return [t * 1000 for t in phases], int(slots), int(financial), int(retained), usage.ru_maxrss, identity


with tempfile.TemporaryDirectory() as directory:
    binary = compile_probe(Path(directory))
    print('mode folds raw width workers plan train select warm live trace analysis total slots journal retained peak_KiB')
    for kind in ('Rolling', 'Expanding'):
        for folds, size, width in ((4, 64, 1), (16, 64, 1), (64, 64, 1), (16, 64, 2), (4, 4096, 2)):
            identities = set()
            for workers in (0, 4):
                runs = [sample(binary, folds, size, workers, kind, width) for _ in range(3)]
                identities.update(row[-1] for row in runs)
                medians = [f'{statistics.median(col):.4f}' for col in zip(*(r[0] for r in runs))]
                print(kind, folds, size, width, workers, *medians, *runs[0][1:4], max(r[4] for r in runs), flush=True)
            if len(identities) != 1:
                raise AssertionError((size, identities))
