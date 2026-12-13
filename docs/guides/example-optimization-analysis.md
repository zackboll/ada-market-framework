# Completed experiment analysis

Run `make demo-optimization-analysis` to filter and rank completed runs from
invented prices, inspect a Pareto frontier, and compare adjacent settings.
The separate fabricated summaries show an isolated peak and a patch of
consistent neighbors; neither is a trading recommendation.

Complete main program [`examples/ada/example_optimization_analysis.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_optimization_analysis.adb). See the [analysis guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/optimization-analysis.md).

```ada
--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Optimization.Analysis.From_Sweeps;
with Market.Optimization.Sweeps;
with Market.Reference.Buy_Hold;
with Market.Replay;
with Market.Strategies;
with Optimization_Data;

procedure Example_Optimization_Analysis is
   package B renames Market.Backtest;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   package S renames Market.Strategies;
   package Buy renames Market.Reference.Buy_Hold;
   use A;
   use type S.Target_Quantity;

   type Shares is array (Positive range <>) of S.Target_Quantity;
   type Scales is array (Positive range <>) of Positive;
   type Axes is record
      Lots : Shares (1 .. 3);
      Multipliers : Scales (1 .. 2);
   end record;
   type Parameters is record
      Lot : S.Target_Quantity;
      Multiplier : Positive;
   end record;

   function Shape (Values : Axes) return O.Extents is ([Values.Lots'Length, Values.Multipliers'Length]);
   function Field (Values : Axes; Axis : Positive; Index : Natural) return String is
     (if Axis = 1 then (if Index = 0 then "lot" else Values.Lots (Index)'Image)
      else (if Index = 0 then "multiplier" else Values.Multipliers (Index)'Image));
   function Build (Values : Axes; At_Index : O.Coordinates) return Parameters is
     (Values.Lots (At_Index (1)), Values.Multipliers (At_Index (2)));
   function Canonical (Item : Parameters) return String is ("lot=" & Item.Lot'Image & " multiplier=" &
                                                           Item.Multiplier'Image);
   function Admit (Item : Parameters; Finance : B.Portfolios.Configuration) return Boolean is
      pragma Unreferenced (Finance);
   begin
      return Item.Lot /= 0.0 or else Item.Multiplier = 1;
   end Admit;
   function Create (Item : Parameters; Finance : B.Portfolios.Configuration) return S.Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      return Instance : Buy.Instance do
         Buy.Configure (Instance, (Long_Target => Item.Lot * Item.Multiplier));
      end return;
   end Create;
   package Sweep is new O.Sweeps (Parameters, Axes, Shape, Field, Build, Canonical, Admit);
   package Capture is new A.From_Sweeps (Sweep);

   type Display_Ratio is delta 0.001 digits 12;
   function Image (Value : Metric_Value) return String is
     (case Value.Kind is
         when Absent => " unavailable", when Counter => Value.Number'Image,
         when Monetary => " " & B.Money.Image (Value.Amount),
         when Approximate => Display_Ratio (Value.Ratio)'Image);

   function Backtest return Assessment is
      Input : aliased Market.Replay.Snapshot;
      Openings : B.Execution_Schedule (1 .. 15);
      Reads : Natural;
   begin
      Optimization_Data.Generate (Input, Openings, 1, Reads);
      declare
         Result : constant Sweep.Experiment := Sweep.Run_Fixed
           (([0.0, 5.0, 15.0], [1, 2]), (To_Unbounded_String ("synthetic-buy-hold"),
             To_Unbounded_String ("1"), To_Unbounded_String ("one-zero-target-v1")),
            (6, 90), Input'Access, Openings, Optimization_Data.Finance, Create'Access);
         Item : constant Assessment := Evaluate (Capture.Capture (Result),
           [Buy_Fills => (Maximize, (Counter, 1)), others => <>]);
         Ranking : constant Selection := Rank (Item, [(Sharpe, Maximize), (Commissions, Minimize)]);
         Front : constant Selection := Pareto (Item, [(Total_Return, Maximize), (Maximum_Drawdown, Minimize)]);
      begin
         Put_Line ("Synthetic backtest on invented prices:");
         for Ordinal in 1 .. Sweep.Count (Result) loop
            declare
               Row : constant Sweep.Candidate := Sweep.Candidate_At (Result, Ordinal);
               Status : constant Decision := Status_At (Ranking, Ordinal);
            begin
               Put (Ordinal'Image & " " & Canonical (Row.Settings) & " Sharpe=" & Image (Value_At (Item, Ordinal, Sharpe)));
               if not Status.Executed then
                  Put (" preflight-excluded");
               end if;
               for Name in Metric_Name loop
                  if Status.Rejected (Name) then
                     Put (" rejected:" & Name'Image);
                  end if;
                  if Status.Missing_Objective (Name) then
                     Put (" missing:" & Name'Image);
                  end if;
               end loop;
               New_Line;
            end;
         end loop;
         for Position in 1 .. A.Count (Ranking) loop
            Put_Line ("rank" & Position'Image & " -> ordinal" & Ordinal_At (Ranking, Position)'Image);
         end loop;
         Put ("Pareto ordinals:");
         for Position in 1 .. A.Count (Front) loop
            Put (Ordinal_At (Front, Position)'Image);
         end loop;
         New_Line;
         return Item;
      end;
   end Backtest;

   function Fixture (Ordinal : Positive) return Summary is
      --  Peak in a corner; the separate 2-by-2 patch at the opposite corner
      --  has the same moderate value. These numbers are not backtest outputs.
      Value : constant B.Performance.Ratio :=
        (if Ordinal = 1 then 0.75 elsif Ordinal in 11 | 12 | 15 | 16 then 0.25 else 0.0);
   begin
      return (True, (Metrics => (Net_Profit => 0, Total_Return => Value, Maximum_Drawdown => <>,
                                 Annualized_Volatility => <>, Sharpe => <>, CAGR => <>, Undefined_Returns => 0,
                                 Stale_Valuations => 0), others => <>));
   end Fixture;

   function Fixture_Field (Axis : Positive; Index : Natural) return String is
     (if Index = 0 then (if Axis = 1 then "setting-A" else "setting-B") else Index'Image);

   Actual : constant Assessment := Backtest;
   Heatmap : constant Rectangle := Slice (Actual, 1, 2, [], Total_Return);
   Invented : constant Assessment := Evaluate
     (Import (O.Create_Grid ([4, 4]), [others => 'f'], Fixture'Access, Fixture_Field'Access), [others => <>]);
begin
   Put_Line ("Total return slice by " & To_String (Heatmap.First_Name) & " x " & To_String (Heatmap.Second_Name));
   for I in Heatmap.Data'Range (1) loop
      for J in Heatmap.Data'Range (2) loop
         Put (" [" & Heatmap.Data (I, J).Ordinal'Image & ":" & Image (Heatmap.Data (I, J).Value) & "]");
      end loop;
      New_Line;
   end loop;

   Put_Line ("Fabricated summaries (not backtests): isolated peak vs. flat patch;");
   Put_Line ("neighbor threshold is a return of 0.250, not an investment criterion.");
   for Center of O.Coordinates'([1, 16]) loop
      declare
         K : constant Local_Statistics := Neighborhood (Invented, Center, (Total_Return, Maximize), (Approximate, 0.25));
         Pair : constant Neighbor_Pair := Neighbors (Invented, Center, 2, Total_Return);
      begin
         Put_Line ("center" & Center'Image & ":" & Image (K.Center_Cell.Value) &
                   " axis-2 before/after" & Pair.Before.Ordinal'Image & "/" & Pair.After.Ordinal'Image & " (0=boundary)");
         Put_Line ("  potential/executed/eligible/available/usable" & K.Potential'Image & "/" & K.Executed'Image &
                   "/" & K.Eligible'Image & "/" & K.Available'Image & "/" & K.Usable'Image &
                   "; min/max" & Image (K.Minimum) & "/" & Image (K.Maximum) &
                   "; mean" & Display_Ratio (K.Mean.Value)'Image & "; worst adverse" &
                   Display_Ratio (K.Maximum_Adverse.Ratio)'Image & "; fraction meeting" &
                   Display_Ratio (K.Fraction_Meeting.Value)'Image);
      end;
   end loop;
end Example_Optimization_Analysis;
```

```text
Synthetic backtest on invented prices:
 1 lot= 0.00000000 multiplier= 1 Sharpe= unavailable rejected:BUY_FILLS missing:SHARPE
 2 lot= 0.00000000 multiplier= 2 Sharpe= unavailable preflight-excluded
 3 lot= 5.00000000 multiplier= 1 Sharpe=-0.066
 4 lot= 5.00000000 multiplier= 2 Sharpe=-0.036
 5 lot= 15.00000000 multiplier= 1 Sharpe=-0.023
 6 lot= 15.00000000 multiplier= 2 Sharpe=-0.004
rank 1 -> ordinal 6
rank 2 -> ordinal 5
rank 3 -> ordinal 4
rank 4 -> ordinal 3
Pareto ordinals: 3
Total return slice by lot x multiplier
 [ 1: 0.000] [ 2: unavailable]
 [ 3: 0.000] [ 4: 0.000]
 [ 5: 0.000] [ 6: 0.000]
Fabricated summaries (not backtests): isolated peak vs. flat patch;
neighbor threshold is a return of 0.250, not an investment criterion.
center 1: 0.750 axis-2 before/after 0/ 2 (0=boundary)
  potential/executed/eligible/available/usable 2/ 2/ 2/ 2/ 2; min/max 0.000/ 0.000; mean 0.000; worst adverse 0.750; fraction meeting 0.000
center 16: 0.250 axis-2 before/after 15/ 0 (0=boundary)
  potential/executed/eligible/available/usable 2/ 2/ 2/ 2/ 2; min/max 0.250/ 0.250; mean 0.250; worst adverse 0.000; fraction meeting 1.000
```
