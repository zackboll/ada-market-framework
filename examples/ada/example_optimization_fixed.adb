--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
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
   Workers : constant Integer := (if Ada.Command_Line.Argument_Count = 0 then 0
                                  else Integer'Value (Ada.Command_Line.Argument (1)));
   Values : constant Axes := ([2, 5], [4, 8], [10.0, 25.0]);
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("Market.Reference.Dual_SMA"), To_Unbounded_String ("1"),
      To_Unbounded_String ("fast<slow-and-target-within-ceiling-v1"));
   Limits : constant O.Budget := (8, 480);
   Policy : constant O.Execution_Policy := (if Ada.Command_Line.Argument_Count = 0 then O.Sequential
                                           else O.Parallel (Workers));
begin
   Optimization_Data.Generate (Input, Openings, 2, Reads, Missing => True);
   declare
      Experiment : constant Sweep.Experiment := Sweep.Run_Fixed
         (Values, Source, Limits, Input'Access, Openings, Optimization_Data.Finance,
          Create'Access, Execution => Policy, Measure => Workers /= 0);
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
      if Workers /= 0 then
         declare
            Baseline : constant Sweep.Experiment := Sweep.Run_Fixed
              (Values, Source, Limits, Input'Access, Openings, Optimization_Data.Finance, Create'Access);
            Stats : constant Sweep.Wall_Timings := Sweep.Execution_Statistics (Experiment);
         begin
            if Sweep.Result_ID (Experiment) /= Sweep.Result_ID (Baseline) then
               raise Program_Error with "parallel identity mismatch";
            end if;
            Put_Line ("Sequential identity matches; effective workers=" & Stats.Effective_Workers'Image &
                      " wall_s=" & Stats.Total'Image & " candidates_per_s=" & Stats.Candidates_Per_Second'Image);
         end;
      end if;
   end;
end Example_Optimization_Fixed;
