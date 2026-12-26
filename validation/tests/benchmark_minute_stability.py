# SPDX-License-Identifier: Apache-2.0
"""Offline Linux benchmark for VALIDATION-015, three fresh O2 processes per row.

Only Describe is measured, in wall and in task CPU time; CPU time is the one to compare on a
shared host. The validation (sweeps, training and held-out runs) is completed first and
reported separately. Retained bytes are the report's own estimate; peak RSS covers the whole
process, including the validation. Charges, bytes and identities must repeat exactly, analysis
must call no factory, and retained bytes must not depend on the number of releases per session,
which would reveal a retained portfolio journal. Timings are observations; none is asserted.
"""
import os
from pathlib import Path
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]

PROBE = r'''with Ada.Calendar; with Ada.Calendar.Formatting;
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Execution_Time;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Analysis; use Market.Optimization.Intraday_Analysis;
with Market.Optimization.Intraday_Sweeps;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;
with Market.Validation.Intraday.Holdouts.Continuous.Stability;
with Market.Validation.Intraday.Holdouts.Walk_Forward.Stability;
with Market.Validation.Intraday.Stability;
with Market.Validation.Windows; use Market.Validation.Windows;
procedure Bench is
   package M renames Market.Replay.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package St renames Market.Validation.Intraday.Stability;
   use type Market.Replay.Phase, Money.Amount;
   Folds : constant Positive := Positive'Value (Argument (1));
   Extent : constant Positive := Positive'Value (Argument (2));
   Rank : constant Positive := Positive'Value (Argument (3));
   Top : constant Positive := Positive'Value (Argument (4));
   Slices : constant Natural := Natural'Value (Argument (5));
   Sparse : constant Boolean := Argument (6) = "1";
   Funded : constant Boolean := Argument (7) = "1";
   Minutes : constant Positive := Positive'Value (Argument (8));
   Days : constant Positive := Folds + 1;
   Origin : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of (2020, 1, 1);
   Calls : Natural := 0;
   function Date (D : Positive) return String is
     (Ada.Calendar.Formatting.Image (Ada.Calendar."+" (Origin, Duration (86_400 * (D - 1)))) (1 .. 10));
   function Stamp (D, I : Positive) return String is
      H : constant String := Integer'Image (114 + (I + 29) / 60);
      N : constant String := Integer'Image (100 + (I + 29) mod 60);
   begin
      return Date (D) & "T" & H (3 .. 4) & ":" & N (3 .. 4) & ":00Z";
   end Stamp;
   Key : constant Market.Storage.Series :=
     (Market.Bars.Synthetic, To_Unbounded_String ("A"), Market.Bars.Synthetic_Feed, Market.Bars.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Date (1)));
   procedure Read (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
                   Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is
      Sent : Natural := 0;
   begin
      for D in 1 .. Days loop
         if Date (D) >= First (1 .. 10) and Date (D) <= Last (1 .. 10) then
            for I in 1 .. Minutes loop
               if Stamp (D, I) >= First and Stamp (D, I) <= Last then
                  declare
                     --  Odd sessions gain and even sessions lose from the fifth release.
                     X : constant Market.Bars.Price := (if I < 5 then 10.0 elsif D mod 2 = 1 then 12.0 else 9.0);
                  begin
                     Visit (Series, Market.Bars.Create ("A", Stamp (D, I), X, X, X, X, 1.0, Series.Provider,
                            Series.Feed, Series.Adjustment));
                     Sent := Sent + 1;
                     if Sent = Limit then
                        return;
                     end if;
                  end;
               end if;
            end loop;
         end if;
      end loop;
   end Read;
   function Fixture return M.Snapshot is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
   begin
      for D in 1 .. Days loop
         Spans.Append (Market.Collection.Intraday.Interval'(Date (D), Stamp (D, 1), Stamp (D, Minutes + 1)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 1), Stamp (1, 1), Stamp (Days, Minutes), 0, Stamp (Days, Minutes + 1),
                          Market.Replay.Allow_Missing),
                  Market.Collection.Intraday.Create ("bench", "UTC", Date (1), Date (Days), Spans), [Key], Read'Access);
      end return;
   end Fixture;
   function Shape (Size : Positive) return O.Extents is ([for I in 1 .. Rank => Size]);
   function Field (Size : Positive; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "axis" & Axis'Image else Index'Image);
   function Build (Size : Positive; Indices : O.Coordinates) return Positive is
      Offset : Natural := 0;
   begin
      for I of Indices loop
         Offset := Offset * Size + I - 1;
      end loop;
      return Offset + 1;
   end Build;
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is (True);
   package Sweep is new O.Intraday_Sweeps (Positive, Positive, Shape, Field, Build, Encode, Admit);
   package Validation is new Market.Validation.Intraday.Holdouts (Sweep);
   package Walk is new Validation.Walk_Forward;
   package Live is new Validation.Continuous;
   package Walk_St is new Walk.Stability;
   package Live_St is new Live.Stability;
   type Rule is limited new S.Intraday.Strategy with record
      Item : Positive;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
      Clock : constant M.Release := M.Information (Batch);
      Step : constant Natural := (Clock.Sequence - 1) mod Minutes;
   begin
      if Clock.Stage = Market.Replay.Evaluation and Step in 0 | 2 then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1),
                                (if Step = 0 then S.Quantity (1 + (Self.Item * 7) mod 97) else 0.0));
      end if;
   end On_Release;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      Calls := Calls + 1;
      return R : Rule do
         R.Item := Item;
      end return;
   end Create;
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("bench"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : constant P.Configuration :=
     (100_000 * Money.Scale, 100.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Split : constant Configuration := (Rolling, 1, Days * Minutes, 1, 1, 1, 0, 0, Reject);
   Filter : constant Filters :=
     (if Sparse then [Net_Profit => (Maximize, (Monetary, Money.Scale)), others => <>] else [others => <>]);
   Rules : constant St.Policy := (Top, (Net_Profit, Maximize), (Monetary, 0), Boolean'Pos (Slices > 0),
                                  (if Slices > 1 then 2 else 0));
   Goals : constant Objectives := [(Final_Equity, Maximize)];
   procedure Show (T0, T1, T2 : Time; C1, C2 : Ada.Execution_Time.CPU_Time; Before : Natural; R : St.Report) is
   begin
      if Calls /= Before then
         raise Program_Error with "analysis executed a strategy";
      end if;
      Put_Line (To_Duration (T1 - T0)'Image & To_Duration (T2 - T1)'Image &
                To_Duration (Ada.Execution_Time."-" (C2, C1))'Image & St.Retained_Bytes (R)'Image &
                R.Selected'Image & R.Used.Candidates'Image & R.Used.Queries'Image & R.Used.Cells'Image & " " & R.ID);
   end Show;
   Input : constant M.Snapshot := Fixture;
   T0 : constant Time := Clock;
begin
   if Funded then
      declare
         Run : constant Live.Result :=
           Live.Run_Fixed (Input, Split, Extent, Source, Config, 250, Filter, Goals, Create'Access);
         Before : constant Natural := Calls;
         T1 : constant Time := Clock;
         C1 : constant Ada.Execution_Time.CPU_Time := Ada.Execution_Time.Clock;
         X : constant Live_St.Analysis := Live_St.Describe (Run, Rules);
      begin
         Show (T0, T1, Clock, C1, Ada.Execution_Time.Clock, Before, X.Report);
      end;
   else
      declare
         Run : constant Walk.Result :=
           Walk.Run_Fixed (Input, Split, Extent, Source, Config, 250, Filter, Goals, Create'Access);
         Before : constant Natural := Calls;
         T1 : constant Time := Clock;
         C1 : constant Ada.Execution_Time.CPU_Time := Ada.Execution_Time.Clock;
         X : constant Walk_St.Analysis := Walk_St.Describe (Run, Rules);
      begin
         Show (T0, T1, Clock, C1, Ada.Execution_Time.Clock, Before, X.Report);
      end;
   end if;
end Bench;
'''

PROJECT = '''with "market_validation.gpr";
project Bench is
   for Source_Dirs use (".");
   for Main use ("bench.adb");
   for Object_Dir use "obj";
   for Exec_Dir use ".";
   package Compiler is
      for Default_Switches ("Ada") use ("-gnat2022", "-O2", "-gnata", "-gnato");
   end Compiler;
end Bench;
'''

# folds, positions per axis, axes, K, slices (0 none, 1 line, 2 line and plane), sparse winners,
# continuous funding, releases per session. One property changes at a time.
MATRIX = [(n, 256, 1, 8, 0, 0, 0, 5) for n in (8, 32, 128)]
MATRIX += [(8, n, 1, 8, 0, 0, 0, 5) for n in (64, 1024, 4096)]
MATRIX += [(8, 64, 2, 8, 0, 0, 0, 5), (8, 16, 3, 8, 0, 0, 0, 5), (8, 8, 4, 8, 0, 0, 0, 5), (8, 4, 6, 8, 0, 0, 0, 5)]
MATRIX += [(8, 64, 2, k, 0, 0, 0, 5) for k in (1, 512, 4096)]
MATRIX += [(8, 64, 2, 8, 1, 0, 0, 5), (8, 64, 2, 8, 2, 0, 0, 5)]
MATRIX += [(32, 256, 1, 8, 0, 1, 0, 5), (32, 256, 1, 8, 0, 0, 1, 5)]
MATRIX += [(32, 256, 1, 8, 0, 0, 0, 30), (32, 256, 1, 8, 0, 0, 1, 30)]


def sample(binary, row):
    with tempfile.TemporaryFile() as output:
        with subprocess.Popen([binary, *map(str, row)], stdout=output) as process:
            _, status, usage = os.wait4(process.pid, 0)
            process.returncode = os.waitstatus_to_exitcode(status)
        if process.returncode:
            raise RuntimeError(row)
        output.seek(0)
        run, analysis, cpu, *rest = output.read().decode().split()
        return (float(run), float(analysis), float(cpu)), tuple(rest), usage.ru_maxrss


def main():
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        (work / 'bench.adb').write_text(PROBE)
        (work / 'bench.gpr').write_text(PROJECT)
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', work / 'bench.gpr'],
                       env=dict(os.environ, GPR_PROJECT_PATH=str(ROOT / 'gpr')), check=True, stderr=subprocess.DEVNULL)
        print('folds extent axes K slices sparse continuous releases | validation_ms analysis_ms cpu_ms cpu_us_per_row | '
              'report_B B_per_row selected rows queries cells | peak_KiB')
        held = {}
        for row in MATRIX:
            runs = [sample(work / 'bench', row) for _ in range(3)]
            assert len({r[1] for r in runs}) == 1, ('nondeterministic report', row)
            run, analysis, cpu = (statistics.median(column) * 1000 for column in zip(*(r[0] for r in runs)))
            size, selected, rows, queries, cells, _ = runs[0][1]
            assert held.setdefault(row[:-1], size) == size, ('retention depends on release density', row)
            print(*row, '|', f'{run:.1f} {analysis:.3f} {cpu:.3f} {1000 * cpu / int(rows):.3f}', '|', size,
                  int(size) // int(rows), selected, rows, queries, cells, '|', max(r[2] for r in runs), flush=True)
        print('identities, charges and retained bytes identical across three fresh processes per row;')
        print('no factory call during analysis; retained bytes equal at both release densities')


if __name__ == '__main__':
    main()
