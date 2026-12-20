# SPDX-License-Identifier: Apache-2.0
"""Offline Linux benchmark for VALIDATION-012, three fresh processes per row.

Timings come from the experiment's own measured Profile (wall seconds kept
outside every identity), so production financial code is not instrumented.
Retained bytes are measured from owned storage; peak RSS from wait4.
Reported medians are hardware-dependent; nothing here asserts a time limit.
"""
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]

PROBE = r'''with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis;
with Market.Validation.Sensitivity.Scenarios;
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
   package SC renames Market.Validation.Sensitivity.Scenarios;
   use type Market.Replay.Phase, Market.Backtest.Money.Amount;
   Folds : constant Positive := Positive'Value (Argument (1));
   Grid : constant Positive := Positive'Value (Argument (2));
   Count : constant Positive := Positive'Value (Argument (3));
   Width : constant Positive := Positive'Value (Argument (4));
   Kind : constant Market.Validation.Windows.Mode := Market.Validation.Windows.Mode'Value (Argument (5));
   Workers : constant Natural := Natural'Value (Argument (6));
   Days : constant Positive := Folds + 2;
   function Date (D : Positive) return String is
      Day : constant String := Integer'Image (100 + (D - 1) mod 28 + 1);
      Month : constant String := Integer'Image (100 + (D - 1) / 28 + 1);
   begin
      return "2024-" & Month (3 .. 4) & "-" & Day (3 .. 4);
   end Date;
   function Stamp (D, I : Positive) return String is (Date (D) & "T14:" & I'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed, Market.Bars.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Date (1)));
   procedure Read (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
                   Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is
      Sent : Natural := 0;
   begin
      for D in 1 .. Days loop
         for I in 30 .. 34 loop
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
   function Fixture return M.Snapshot is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
      Keys : Market.Replay.Series_List (1 .. Width);
      Names : constant array (1 .. 4) of String (1 .. 1) := ["A", "B", "C", "D"];
   begin
      for K in Keys'Range loop
         Keys (K) := Key (Names (K));
      end loop;
      for D in 1 .. Days loop
         Spans.Append (Market.Collection.Intraday.Interval'(Date (D), Stamp (D, 30), Stamp (D, 35)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (Days, 34), 0, Stamp (Days, 35),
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
   package Cost is new Live.Sensitivity;
   package Study is new Cost.Analysis;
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
   Side : constant Positive := (if Count = 1 then 1 elsif Count = 4 then 2 elsif Count = 16 then 4 else 6);
   Fees : SC.Fixed_Values (1 .. Side);
   Slips : SC.Slippage_Values (1 .. Count / Side);
   Input : constant M.Snapshot := Fixture;
   Split : constant Configuration := (Kind, 1, Days * 5, 2, 1, 1, 0, 0, Reject);
begin
   for I in Fees'Range loop
      Fees (I) := Market.Backtest.Money.Amount (I - 1) * Market.Backtest.Money.Scale;
   end loop;
   for I in Slips'Range loop
      Slips (I) := (I - 1) * 10;
   end loop;
   declare
      Costs : constant SC.Scenario_Set := SC.Grid (Fees, [0], Slips, 1, Count);
      E : constant Cost.Experiment := Cost.Run_Fixed
        (Input, Split, Grid, Source, Config, 250, [others => <>], [(Final_Equity, Maximize)], Costs, Create'Access,
         Execution => (if Workers = 0 then O.Sequential else O.Parallel (Workers)), Measure => True);
      Started : constant Time := Clock;
      D : constant Study.Description := Study.Describe (E);
      Pairs : constant Study.Relative.Result := Study.Align (E, Cost.Count (E), (100_000, 4096, 104_096));
      Analysis : constant Duration := To_Duration (Clock - Started);
      X : constant Cost.Statistics := Cost.Profile (E);
      pragma Unreferenced (D, Pairs);
      --  Per-result workload: stress results train nothing.
      Stress_Training, Stress_Live : Long_Long_Integer := 0;
      procedure Charge (Run : Live.Result) is
      begin
         Stress_Training := Stress_Training + Long_Long_Integer (Live.Workload (Run).Training);
         Stress_Live := Stress_Live + Long_Long_Integer (Live.Workload (Run).Live);
      end Charge;
   begin
      for I in 2 .. Cost.Count (E) loop
         Cost.Visit (E, I, Charge'Access);
      end loop;
      if Stress_Training /= 0 or else Stress_Live /= Long_Long_Integer (X.Live) * Long_Long_Integer (Count - 1)
        / Long_Long_Integer (Count)
      then
         raise Program_Error with "stress workload";
      end if;
      Put_Line (X.Admission_Seconds'Image & X.Training_Seconds'Image & X.Baseline_Seconds'Image &
                X.Stress_Seconds'Image & X.Evidence_Seconds'Image & Analysis'Image &
                X.Training_Bytes'Image & X.Financial_Bytes'Image & Cost.Factory_Calls (E)'Image &
                X.Live'Image & X.Training'Image & " " & Cost.Identity (E));
   end;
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

# Representative matrix, not a Cartesian product: (folds, grid, scenarios, width, kind, workers).
MATRIX = [(4, 4, 1, 1, 'Rolling', 0), (4, 4, 4, 1, 'Rolling', 0), (4, 4, 16, 1, 'Rolling', 0),
          (4, 4, 36, 1, 'Rolling', 0), (16, 4, 4, 1, 'Rolling', 0), (64, 4, 4, 1, 'Rolling', 0),
          (16, 64, 1, 1, 'Rolling', 0), (16, 64, 16, 1, 'Rolling', 0), (16, 64, 16, 1, 'Rolling', 4),
          (16, 64, 16, 1, 'Expanding', 4), (16, 4, 16, 4, 'Rolling', 0), (64, 64, 36, 2, 'Expanding', 4)]


def sample(binary, row):
    with tempfile.TemporaryFile() as output:
        args = [binary, *map(str, row)]
        with subprocess.Popen(args, stdout=output) as process:
            _, status, usage = os.wait4(process.pid, 0)
        if os.waitstatus_to_exitcode(status):
            raise RuntimeError(args)
        output.seek(0)
        *values, identity = output.read().split()
        return [float(v) for v in values[:6]], [int(v) for v in values[6:]], usage.ru_maxrss, identity


def main():
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        (work / 'bench.adb').write_text(PROBE)
        (work / 'bench.gpr').write_text(PROJECT)
        env = dict(os.environ, GPR_PROJECT_PATH=str(ROOT / 'gpr'))
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', work / 'bench.gpr'], env=env, check=True)
        print('folds grid scenarios width kind workers | admit_ms train_ms base_ms stress_ms evidence_ms '
              'analysis_ms | training_B financial_B factories live_slots training_slots | peak_KiB')
        training = {}
        for row in MATRIX:
            runs = [sample(work / 'bench', row) for _ in range(3)]
            assert len({r[3] for r in runs}) == 1, ('nondeterministic identity', row)
            times = [statistics.median(col) * 1000 for col in zip(*(r[0] for r in runs))]
            counts = runs[0][1]
            peak = max(r[2] for r in runs)
            print(*row, '|', *(f'{t:.3f}' for t in times), '|', *counts, '|', peak, flush=True)
            key = row[:2] + row[3:5]
            training.setdefault(key, set()).add((counts[0], counts[4]))
        # Training work and retained ranking bytes must not depend on scenario count.
        for key, values in training.items():
            assert len(values) == 1, ('training depends on scenarios', key, values)
        print('training evidence and training slot work independent of scenario count')


if __name__ == '__main__':
    main()
