--  SPDX-License-Identifier: Apache-2.0
--  Bounded synthetic Linux workload. Arguments: 252|1260, 1|4|36, seq|par.
--  Exits zero on successful execution; invalid inputs and failures are errors.
--  See docs/continuous-cost-sensitivity.md.

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Continuous_Data;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Continuous.Sensitivity;
with Market.Validation.Windows;
with System;

procedure Profile_Continuous_Sensitivity is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package O renames Market.Optimization;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package W renames Market.Validation.Windows;
   function Shape (N : Positive) return O.Extents is ([N]);
   function Field (N : Positive; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "synthetic-lots" else Index'Image);
   function Decode (N : Positive; Index : O.Coordinates) return Positive is (Index (1));
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Finance : P.Configuration) return Boolean is (True);
   package Sweep is new O.Sweeps (Positive, Positive, Shape, Field, Decode, Encode, Admit);
   package C is new Market.Validation.Continuous (Sweep);
   package Runs is new C.Sensitivity;
   package Scenarios renames Runs.Scenarios;

   type Rule is limited new S.Strategy with record
      Lots : Positive;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Rule; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure On_Release (Self : in out Rule; Batch : R.Batch; Decisions : in out S.Decision_Set) is
      use type R.Phase;
      Info : constant R.Release := R.Information (Batch);
   begin
      if Info.Stage = R.Evaluation then
         for I in 1 .. R.Series_Count (Batch) loop
            if R.Available (Batch, I) and then (Info.Sequence + I) mod 11 = 0 then
               S.Set_Target (Decisions, I, R.Key_At (Batch, I),
                             (if (Info.Sequence + I) mod 22 = 0 then 0.0 else S.Target_Quantity (Self.Lots)));
            end if;
         end loop;
      end if;
   end On_Release;

   protected Counter is
      procedure Add;
      function Total return Natural;
   private
      N : Natural := 0;
   end Counter;
   protected body Counter is
      procedure Add is
      begin
         N := N + 1;
      end Add;
      function Total return Natural is (N);
   end Counter;

   function Create (Item : Positive; Finance : P.Configuration) return S.Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      Counter.Add;
      return Rule'(S.Strategy with Lots => Item);
   end Create;

   function Grid (N : Positive) return Scenarios.Scenario_Set is
     (case N is
         when 1 => Scenarios.Grid ([0], [0], [0], 1, 1),
         when 4 => Scenarios.Grid ([0, M.Parse ("1")], [0], [0, 25], 1, 4),
         when 36 => Scenarios.Grid ([0, M.Parse ("1"), M.Parse ("2"), M.Parse ("3")], [0, 5, 15], [0, 25, 50], 1, 36),
         when others => raise Constraint_Error with "unsupported synthetic grid");

   procedure Run (Evaluation, N : Positive; Parallel : Boolean) is
      Training : constant := 63;
      Slots : constant := 6;
      Candidates : constant := 8;
      Step : constant := 63;
      Warm : constant := 12;
      Sessions : constant Positive := Training + Evaluation;
      Folds : constant Positive := Evaluation / Step;
      Raw : constant Long_Long_Integer := Long_Long_Integer (Folds * Candidates);
      Life : constant Long_Long_Integer := Long_Long_Integer (Folds * N);
      Work : constant Long_Long_Integer := Long_Long_Integer (Slots * Evaluation * N);
      Data : Continuous_Data.Quotes (1 .. Sessions, 1 .. Slots);
      Schedule : BT.Execution_Schedule (1 .. Sessions);
      Input : R.Snapshot;
      Definition : constant Scenarios.Scenario_Set := Grid (N);
      Source : constant Sweep.Provenance :=
        (To_Unbounded_String ("synthetic-cost-profile"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
      Finance : constant P.Configuration := (M.Parse ("1000"), 10.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252);
      Financial_Bytes, Selection_Bytes : Long_Long_Integer := 0;
      Baseline_ID : O.Digest;
      procedure Count_Bytes (Chunk : String) is
      begin
         Financial_Bytes := Financial_Bytes + Chunk'Length;
      end Count_Bytes;
      procedure Visit (Item : C.Result) is
      begin
         C.Write_Trace (Item, Count_Bytes'Access);
      end Visit;
      procedure Visit_Baseline (Item : C.Result) is
      begin
         Baseline_ID := C.Identity (Item);
         for I in 1 .. C.Count (Item) loop
            declare
               Fold : constant C.Fold_Report := C.Fold_At (Item, I);
            begin
               --  Lower bound only: excludes the ranking's private heap rows.
               Selection_Bytes := Selection_Bytes + Fold.Ranking'Size / System.Storage_Unit;
            end;
         end loop;
         Visit (Item);
      end Visit_Baseline;
   begin
      for I in Data'Range (1) loop
         for J in Data'Range (2) loop
            declare
               Price : constant Market.Bars.Price := Market.Bars.Price (10 + J + (I + J) mod 17);
            begin
               Data (I, J) := (Price, Price);
            end;
         end loop;
      end loop;
      Continuous_Data.Generate (Input, Schedule, Data);
      declare
         Started : constant Time := Clock;
         Item : constant Runs.Experiment := Runs.Run_Fixed
           (Input, Schedule, (W.Rolling, 1, Sessions, Training, Step, Step, 0, Warm, W.Reject),
            Candidates, Source, Finance, Definition, [others => <>], [(O.Analysis.Net_Profit, O.Analysis.Maximize)],
            (N, Raw, Life, (Folds, Raw, Raw + Life, Slots * (Training * Raw + Warm * Life), Work,
                            Raw + Long_Long_Integer (Folds), Work + 2 * Slots * Life, Evaluation * N)), Create'Access,
            (if Parallel then O.Parallel (4) else O.Sequential), Measure => True);
         Seconds : constant Duration := To_Duration (Clock - Started);
         Profile : constant Runs.Statistics := Runs.Profile (Item);
      begin
         if Counter.Total /= Natural (Raw + Life) or Profile.Training_Evaluations /= Raw then
            raise Program_Error with "synthetic training count changed with scenario count";
         end if;
         for I in 1 .. Runs.Count (Item) loop
            if I = Runs.Baseline (Item) then
               Runs.Visit (Item, I, Visit_Baseline'Access);
            else
               Runs.Visit (Item, I, Visit'Access);
            end if;
         end loop;
         Put_Line ("historical=" & Sessions'Image & " evaluation=" & Evaluation'Image & " slots=" & Slots'Image &
                   " folds=" & Folds'Image & " scenarios=" & N'Image);
         Put_Line ("training=" & Raw'Image & " lifecycles=" & Life'Image & " training_slots=" &
                   Profile.Training_Work'Image & " warm_slots=" & Profile.Warm_Up_Work'Image &
                   " evaluation_slots=" & Profile.Evaluation_Work'Image);
         Put_Line ("training_s=" & Profile.Training_Seconds'Image & " baseline_s=" & Profile.Baseline_Seconds'Image &
                   " stress_s=" & Profile.Stress_Seconds'Image & " evidence_s=" & Profile.Evidence_Seconds'Image &
                   " total_s=" & Seconds'Image);
         Put_Line ("canonical_financial_bytes=" & Financial_Bytes'Image & " ranking_rows=" & Profile.Ranking_Rows'Image &
                   " ranking_inline_bytes=" & Selection_Bytes'Image);
         Put_Line ("baseline=" & Baseline_ID);
         Put_Line ("experiment=" & Runs.Identity (Item));
      end;
   end Run;
begin
   if Argument_Count /= 3 or else (Argument (1) /= "252" and Argument (1) /= "1260") or else
     (Argument (3) /= "seq" and Argument (3) /= "par")
   then
      raise Constraint_Error with "usage: profile_continuous_sensitivity 252|1260 1|4|36 seq|par";
   end if;
   Run (Positive'Value (Argument (1)), Positive'Value (Argument (2)), Argument (3) = "par");
end Profile_Continuous_Sensitivity;