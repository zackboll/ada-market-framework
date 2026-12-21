# SPDX-License-Identifier: Apache-2.0
"""Offline Linux benchmark for VALIDATION-013, three fresh O2 processes per row.

Varies folds, evaluation length (minutes per day), passive instrument width
and passive policy. Phase timings come from the comparison's own measured
Timings (outside every identity). Retained bytes and the admission charge
are deterministic and asserted identical across processes; peak RSS comes
from wait4. Reported medians are hardware-dependent; nothing here asserts
a time limit.
"""
import os
from pathlib import Path
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]

PROBE = r'''with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Intraday.Holdouts.Continuous.Benchmarks;
with Market.Backtest.Intraday.Benchmarks;
with Market.Validation.Windows; use Market.Validation.Windows;
with Market.Replay.Intraday;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Sweeps;
with Market.Optimization.Intraday_Analysis; use Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Strategies.Intraday;
with Market.Storage;
with Market.Bars;
procedure Bench is
   package M renames Market.Replay.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package S renames Market.Strategies;
   package B renames Market.Backtest.Intraday.Benchmarks;
   use type Market.Replay.Phase, Market.Backtest.Money.Amount;
   Folds : constant Positive := Positive'Value (Argument (1));
   Minutes : constant Positive := Positive'Value (Argument (2));
   Passive_Width : constant Positive := Positive'Value (Argument (3));
   Policy : constant Natural := Natural'Value (Argument (4));
   Grid : constant Positive := 2;
   Days : constant Positive := Folds + 2;
   function Date (D : Positive) return String is
      Day : constant String := Integer'Image (100 + (D - 1) mod 28 + 1);
      Month : constant String := Integer'Image (100 + (D - 1) / 28 + 1);
   begin
      return "2024-" & Month (3 .. 4) & "-" & Day (3 .. 4);
   end Date;
   --  Minute I counts from 14:00 UTC; 30 + Minutes stays within one day.
   function Stamp (D, I : Positive) return String is
      H : constant String := Integer'Image (100 + 14 + I / 60);
      N : constant String := Integer'Image (100 + I mod 60);
   begin
      return Date (D) & "T" & H (3 .. 4) & ":" & N (3 .. 4) & ":00Z";
   end Stamp;
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed, Market.Bars.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Date (1)));
   procedure Read (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
                   Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is
      Sent : Natural := 0;
   begin
      for D in 1 .. Days loop
         for I in 30 .. 29 + Minutes loop
            if Stamp (D, I) >= First and Stamp (D, I) <= Last then
               declare
                  X : constant Market.Bars.Price := Market.Bars.Price (10 + (D * 7 + I * 3) mod 5);
               begin
                  Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (D, I), X, X, X, X, 1.0,
                         Series.Provider, Series.Feed, Series.Adjustment));
                  Sent := Sent + 1;
                  if Sent = Limit then
                     return;
                  end if;
               end;
            end if;
         end loop;
      end loop;
   end Read;
   function Fixture (Evaluation : Positive; Width : Positive) return M.Snapshot is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
      Keys : Market.Replay.Series_List (1 .. Width);
      Names : constant array (1 .. 8) of String (1 .. 1) := ["A", "B", "C", "D", "E", "F", "G", "H"];
   begin
      for K in Keys'Range loop
         Keys (K) := Key (Names (K));
      end loop;
      for D in 1 .. Days loop
         Spans.Append (Market.Collection.Intraday.Interval'(Date (D), Stamp (D, 30), Stamp (D, 30 + Minutes)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (Evaluation, 30), Stamp (Days, 29 + Minutes), 0, Stamp (Days, 30 + Minutes),
                          Market.Replay.Allow_Missing),
                  Market.Collection.Intraday.Create ("bench", "UTC", Date (1), Date (Days), Spans), Keys, Read'Access);
      end return;
   end Fixture;
   function Shape (Size : Natural) return O.Extents is ([Size]);
   function Field (Size : Natural; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "rule" else Index'Image);
   function Build (Size : Natural; Indices : O.Coordinates) return Positive is (Indices (1));
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is (True);
   package Sweep is new O.Intraday_Sweeps (Positive, Natural, Shape, Field, Build, Encode, Admit);
   package Validation is new Market.Validation.Intraday.Holdouts (Sweep);
   package Live is new Validation.Continuous;
   package Bench is new Live.Benchmarks;
   type Rule is limited new S.Intraday.Strategy with record
      Shares : Positive;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
      Clock : constant M.Release := M.Information (Batch);
   begin
      if Clock.Stage = Market.Replay.Evaluation then
         for K in 1 .. M.Series_Count (Batch) loop
            S.Intraday.Set_Target (Decisions, K, M.Key_At (Batch, K),
                                   S.Quantity ((Self.Shares + Clock.Sequence + K) mod 3));
         end loop;
      end if;
   end On_Release;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      return R : Rule do
         R.Shares := Item;
      end return;
   end Create;
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("bench"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : constant P.Configuration :=
     (10_000 * Market.Backtest.Money.Scale, 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Input : constant M.Snapshot := Fixture (1, 1);
   Passive_Input : aliased constant M.Snapshot := Fixture (1 + 2, Passive_Width);
   Split : constant Configuration := (Rolling, 1, Days * Minutes, 2, 1, 1, 0, 0, Reject);
   Run : constant Live.Result := Live.Run_Fixed
     (Input, Split, Grid, Source, Config, 250, [others => <>], [(Final_Equity, Maximize)], Create'Access);
   Choice : constant B.Definition :=
     (case Policy is when 0 => (Mode => B.Cash), when 1 => (B.Fixed_Shares, Key ("A"), 100.0),
                     when others => (B.Allocated_Capital, Key ("A"), 10_000));
   Started : constant Bench.Work_Count := Bench.Passive_Executions;
   X : constant Bench.Comparison :=
     Bench.Compare (Run, Passive_Input'Access, Choice, (Config with delta Ceiling => 1000.0), 250, Measure => True);
   T : constant Bench.Timings := Bench.Timings_Of (X);
   U : constant Bench.Charge := Bench.Charge_Of (X);
begin
   if Bench.Passive_Executions /= Started + 1 or else Bench.Count (X) /= Live.Count (Run) then
      raise Program_Error with "one passive execution";
   end if;
   Put_Line (T.Admission'Image & T.Passive_Execution'Image & T.Analysis'Image & T.Attribution'Image &
             Bench.Retained_Bytes (X)'Image & U.Folds'Image & U.Slots'Image & U.Pairs'Image &
             U.Report_Bytes'Image & " " & Bench.Identity (X));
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

# Representative matrix: (folds, minutes per day, passive width, policy).
MATRIX = [(4, 5, 1, 0), (4, 5, 1, 1), (4, 5, 1, 2), (16, 5, 1, 1), (64, 5, 1, 1), (250, 5, 1, 1),
          (16, 60, 1, 1), (16, 240, 1, 1), (16, 60, 4, 1), (16, 60, 8, 2), (64, 60, 4, 2), (250, 30, 2, 2)]


def sample(binary, row):
    with tempfile.TemporaryFile() as output:
        args = [binary, *map(str, row)]
        with subprocess.Popen(args, stdout=output) as process:
            _, status, usage = os.wait4(process.pid, 0)
        if os.waitstatus_to_exitcode(status):
            raise RuntimeError(args)
        output.seek(0)
        *values, identity = output.read().split()
        return [float(v) for v in values[:4]], [int(v) for v in values[4:]], usage.ru_maxrss, identity


def main():
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        (work / 'bench.adb').write_text(PROBE)
        (work / 'bench.gpr').write_text(PROJECT)
        env = dict(os.environ, GPR_PROJECT_PATH=str(ROOT / 'gpr'))
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', work / 'bench.gpr'], env=env, check=True)
        print('folds minutes width policy | admit_ms passive_ms analysis_ms attribution_ms | '
              'retained_B folds slots pairs report_B | peak_KiB')
        for row in MATRIX:
            runs = [sample(work / 'bench', row) for _ in range(3)]
            assert len({r[3] for r in runs}) == 1, ('nondeterministic identity', row)
            assert len({tuple(r[1]) for r in runs}) == 1, ('nondeterministic storage', row)
            times = [statistics.median(col) * 1000 for col in zip(*(r[0] for r in runs))]
            print(*row, '|', *(f'{t:.3f}' for t in times), '|', *runs[0][1], '|', max(r[2] for r in runs), flush=True)
        print('identities and storage identical across three fresh processes per row')


if __name__ == '__main__':
    main()
