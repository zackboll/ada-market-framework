# Fixed-share SMA sweep

Vary ordered fast and slow periods and exact shares over one invented replay. The typed admission rule excludes fast periods that are not shorter than slow periods.

Complete main program [`examples/ada/example_optimization_fixed.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_optimization_fixed.adb). See the [experiment guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/optimization.md).

```ada
--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Indicators;
with Market.Optimization.Sweeps;
with Market.Reference.Dual_SMA;
with Market.Replay;
with Market.Strategies;
with Optimization_Data;

procedure Example_Optimization_Fixed is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package O renames Market.Optimization;
   package R renames Market.Replay;
   package SMA renames Market.Reference.Dual_SMA;
   use type Market.Strategies.Target_Quantity;

   type Periods is array (Positive range <>) of Market.Indicators.Period_Type;
   type Shares is array (Positive range <>) of Market.Strategies.Target_Quantity;
   type Axes is record
      Fast, Slow : Periods (1 .. 2);
      Target : Shares (1 .. 2);
   end record;

   function Shape (Values : Axes) return O.Extents is
     ([Values.Fast'Length, Values.Slow'Length, Values.Target'Length]);

   function Field (Values : Axes; Axis : Positive; Index : Natural) return String is
     (case Axis is
        when 1 => (if Index = 0 then "fast" else Values.Fast (Index)'Image),
        when 2 => (if Index = 0 then "slow" else Values.Slow (Index)'Image),
        when 3 => (if Index = 0 then "target-shares" else Values.Target (Index)'Image),
        when others => raise Program_Error);

   function Build (Values : Axes; At_Index : O.Coordinates) return SMA.Parameters is
     (Values.Fast (At_Index (1)), Values.Slow (At_Index (2)), Values.Target (At_Index (3)));

   function Canonical (Item : SMA.Parameters) return String is
     ("fast" & Item.Fast'Image & "; slow" & Item.Slow'Image & "; shares" & Item.Long_Target'Image);

   function Valid (Item : SMA.Parameters; Settings : P.Configuration) return Boolean is
     (Item.Fast < Item.Slow and then Item.Long_Target <= Settings.Ceiling);

   function Create (Item : SMA.Parameters; Finance : P.Configuration) return Market.Strategies.Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      return Self : SMA.Instance do
         SMA.Configure (Self, Item);
      end return;
   end Create;

   package Sweep is new O.Sweeps (SMA.Parameters, Axes, Shape, Field, Build, Canonical, Valid);
   Input : aliased R.Snapshot;
   Openings : BT.Execution_Schedule (1 .. 30);
   Reads : Natural;
begin
   Optimization_Data.Generate (Input, Openings, 2, Reads, Missing => True);
   declare
      Experiment : constant Sweep.Experiment := Sweep.Run_Fixed
        (([2, 5], [4, 8], [10.0, 25.0]),
         (To_Unbounded_String ("Market.Reference.Dual_SMA"),
          To_Unbounded_String ("1"), To_Unbounded_String ("fast<slow-and-target-within-ceiling-v1")),
         (8, 480), Input'Access, Openings, Optimization_Data.Finance, Create'Access);
   begin
      Put_Line ("Invented prices only; no profitability inference.");
      for Ordinal in 1 .. Sweep.Count (Experiment) loop
         declare
            Candidate : constant Sweep.Candidate := Sweep.Candidate_At (Experiment, Ordinal);
         begin
            Put (Ordinal'Image & " " & Canonical (Candidate.Settings));
            if Candidate.Result.Executed then
               Put_Line (" equity=" & BT.Money.Image (Candidate.Result.Report.Final.Equity) &
                         " net=" & BT.Money.Image (Candidate.Result.Report.Metrics.Net_Profit));
            else
               Put_Line (" excluded");
            end if;
         end;
      end loop;
      Put_Line ("Completed" & Sweep.Completed (Experiment)'Image & " of" & Sweep.Count (Experiment)'Image &
                "; source reads" & Reads'Image);
      Put_Line ("Experiment " & Sweep.Result_ID (Experiment));
   end;
end Example_Optimization_Fixed;
```

```text
Invented prices only; no profitability inference.
 1 fast 2; slow 4; shares 10.00000000 equity=10026.48800450 net=26.48800450
 2 fast 2; slow 4; shares 25.00000000 equity=10069.22001125 net=69.22001125
 3 fast 2; slow 8; shares 10.00000000 equity=9976.49599700 net=-23.50400300
 4 fast 2; slow 8; shares 25.00000000 equity=9944.23999250 net=-55.76000750
 5 fast 5; slow 4; shares 10.00000000 excluded
 6 fast 5; slow 4; shares 25.00000000 excluded
 7 fast 5; slow 8; shares 10.00000000 equity=9826.51997450 net=-173.48002550
 8 fast 5; slow 8; shares 25.00000000 equity=9569.29993625 net=-430.70006375
Completed 6 of 8; source reads 2
Experiment 507802ad5e51789e61539b2b021f4bf9820aa99dc5e0046ff42560857f16b744
```
