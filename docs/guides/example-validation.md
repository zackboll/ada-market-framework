# Chronological strategy validation example

Run `make demo-validation` with no credentials or network. The fixed holdout
picks candidate 1 from rising training prices and loses on the following
falling prices. Rolling and expanding windows show both repeated winners and
changes in the winner. The account-aware case uses the existing allocation
and sizing helpers, with separate initial cash for testing. These invented
prices establish no real-world profitability.

Complete main program [`examples/ada/example_validation.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_validation.adb).
See the [validation guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/validation.md).

```ada
--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Reference.Dual_SMA;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Analysis;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;
with Optimization_Allocation;
with Optimization_Data;
with Validation_Data;

procedure Example_Validation is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   package V renames Market.Validation;
   package W renames V.Windows;
   package SMA renames Market.Reference.Dual_SMA;
   package Allocation renames Optimization_Allocation;
   use type Market.Strategies.Target_Quantity;

   type Axis_Values is array (Positive range <>) of SMA.Parameters;
   function Shape (Values : Axis_Values) return O.Extents is ([Values'Length]);
   function Canonical (Item : SMA.Parameters) return String is
     ("sma-v1/" & Item.Fast'Image & "/" & Item.Slow'Image & "/" & Item.Long_Target'Image);
   function Field (Values : Axis_Values; Axis : Positive; Index : Natural) return String is
     (if Axis /= 1 then raise Program_Error elsif Index = 0 then "configuration" else Canonical (Values (Index)));
   function Build (Values : Axis_Values; Index : O.Coordinates) return SMA.Parameters is (Values (Index (1)));
   function Admit (Item : SMA.Parameters; Finance : P.Configuration) return Boolean is
     (Item.Fast < Item.Slow and then Item.Long_Target <= Finance.Ceiling);
   function Create (Item : SMA.Parameters; Finance : P.Configuration) return Market.Strategies.Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      return Self : SMA.Instance do
         SMA.Configure (Self, Item);
      end return;
   end Create;
   function Create_Account (Item : Allocation.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      return Self : Allocation.Instance do
         Allocation.Configure (Self, Item, Finance);
      end return;
   end Create_Account;

   package Sweep is new O.Sweeps (SMA.Parameters, Axis_Values, Shape, Field, Build, Canonical, Admit);
   package Fixed_Share is new V.Walk_Forward (Sweep);
   package Account_Aware is new V.Walk_Forward (Allocation.Sweep);
   package Summary is new V.Analysis (Fixed_Share);
   use type Fixed_Share.Fold_Status;
   use type Account_Aware.Fold_Status;

   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("Market.Reference.Dual_SMA"), To_Unbounded_String ("1"), To_Unbounded_String ("fast<slow-v1"));
   Account_Source : constant Allocation.Sweep.Provenance :=
     (To_Unbounded_String ("Optimization_Allocation"), To_Unbounded_String ("1"), To_Unbounded_String ("fast<slow-v1"));
   Filters : constant A.Filters := [others => <>];
   By : constant A.Objectives := [(A.Net_Profit, A.Maximize), (A.Maximum_Drawdown, A.Minimize)];
   Settings : constant P.Configuration := Optimization_Data.Finance;
   Benchmark : constant Boolean := Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--benchmark";
   Sessions : constant Positive := (if Benchmark then 600 else 120);
   Openings : BT.Execution_Schedule (1 .. Sessions);
   Input : Market.Replay.Snapshot;
   Plan : W.Configuration := (W.Fixed_Holdout, 1, Sessions, 20, 20, 20, 0, 8, W.Reject);
   Values : constant Axis_Values := [(1, 3, 20.0), (2, 5, 10.0), (4, 8, 20.0), (1, 4, 15.0)];
   Wide : Axis_Values (1 .. 32);
   Limits : constant Fixed_Share.Budget := (30, 1_000, 200_000, 1_000);
begin
   Validation_Data.Generate (Input, Openings);
   if Benchmark then
      Plan.Kind := W.Rolling;
      Plan.Training := 100;
      for Index in Wide'Range loop
         Wide (Index) := (1, 3, Market.Strategies.Target_Quantity (Index));
      end loop;
      for Workers in 1 .. 2 loop
         declare
            Started : constant Time := Clock;
            Item : constant Fixed_Share.Result := Fixed_Share.Run_Fixed
              (Input, Openings, Plan, Wide, Source, Settings, Filters, By, Limits, Create'Access,
               (if Workers = 1 then O.Sequential else O.Parallel (4)), Measure => True);
            Elapsed : constant Duration := To_Duration (Clock - Started);
            Completed : constant Natural := Fixed_Share.Count (Item) * Wide'Length;
         begin
            Put_Line ((if Workers = 1 then "sequential" else "parallel-4") &
                      " sessions=" & Sessions'Image & " folds=" & Fixed_Share.Count (Item)'Image &
                      " training_candidates=" & Completed'Image & " runtime_s=" & Elapsed'Image &
                      " training_candidates_per_s=" & Long_Float'Image (Long_Float (Completed) / Long_Float (Elapsed)));
         end;
      end loop;
      return;
   end if;

   Put_Line ("Invented rising, falling and sideways regimes; no profitability inference.");
   for Mode in W.Mode loop
      Plan.Kind := Mode;
      declare
         Item : constant Fixed_Share.Result :=
           Fixed_Share.Run_Fixed (Input, Openings, Plan, Values, Source, Settings, Filters, By, Limits, Create'Access);
         Parallel : constant Fixed_Share.Result := Fixed_Share.Run_Fixed
           (Input, Openings, Plan, Values, Source, Settings, Filters, By, Limits, Create'Access, O.Parallel (4));
         Stats : constant Summary.Summary := Summary.Describe (Item);
      begin
         pragma Assert (Fixed_Share.Identity (Item) = Fixed_Share.Identity (Parallel));
         Put_Line (Mode'Image & ": folds=" & Stats.Scheduled'Image & " configurations=" & Stats.Distinct'Image &
                   " changes=" & Stats.Parameter_Changes'Image & " (sequential = parallel)");
         for Index in 1 .. Fixed_Share.Count (Item) loop
            declare
               Fold : constant Fixed_Share.Fold_Report := Fixed_Share.Fold_At (Item, Index);
            begin
               if Fold.Status = Fixed_Share.Evaluated then
                  Put_Line ("  fold" & Index'Image & " candidate" & Fold.Runs.Selected.Ordinal'Image &
                            " train P/L=" & BT.Money.Image (Fold.Runs.Selected.Result.Report.Metrics.Net_Profit) &
                            " test P/L=" & BT.Money.Image (Fold.Runs.Testing.Report.Metrics.Net_Profit));
               end if;
            end;
         end loop;
      end;
   end loop;

   Plan.Kind := W.Fixed_Holdout;
   declare
      Item : constant Account_Aware.Result := Account_Aware.Run_Account
        (Input, Openings, Plan, (2, 2, 2, 1, [1, 2], [3, 5], [1_000, 3_000], [1_000], 4_000, 5_000),
         Account_Source, Settings, Filters, By, (1, 9, 1_000, 9), Create_Account'Access, O.Parallel (4));
      Fold : constant Account_Aware.Fold_Report := Account_Aware.Fold_At (Item, 1);
   begin
      pragma Assert (Fold.Status = Account_Aware.Evaluated);
      Put_Line ("Account-sized candidate" & Fold.Runs.Selected.Ordinal'Image &
                " test P/L=" & BT.Money.Image (Fold.Runs.Testing.Report.Metrics.Net_Profit));
   end;
end Example_Validation;
```

```text
Invented rising, falling and sideways regimes; no profitability inference.
FIXED_HOLDOUT: folds= 1 configurations= 1 changes= 0 (sequential = parallel)
  fold 1 candidate 1 train P/L=319.22190100 test P/L=-22.02000300
ROLLING: folds= 5 configurations= 2 changes= 2 (sequential = parallel)
  fold 1 candidate 1 train P/L=319.22190100 test P/L=-22.02000300
  fold 2 candidate 1 train P/L=0.00000000 test P/L=-193.28402700
  fold 3 candidate 2 train P/L=72.59396550 test P/L=168.48195200
  fold 4 candidate 1 train P/L=319.22190100 test P/L=-22.02000300
  fold 5 candidate 1 train P/L=0.00000000 test P/L=-193.28402700
EXPANDING: folds= 5 configurations= 3 changes= 3 (sequential = parallel)
  fold 1 candidate 1 train P/L=319.22190100 test P/L=-22.02000300
  fold 2 candidate 1 train P/L=278.22004200 test P/L=-193.28402700
  fold 3 candidate 2 train P/L=181.44598200 test P/L=168.48195200
  fold 4 candidate 3 train P/L=475.91792500 test P/L=-61.98800900
  fold 5 candidate 1 train P/L=401.69606300 test P/L=-193.28402700
Account-sized candidate 2 test P/L=-66.37756019
```
