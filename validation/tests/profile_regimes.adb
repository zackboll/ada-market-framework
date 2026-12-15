--  SPDX-License-Identifier: Apache-2.0
--  Bounded synthetic profile, 252|1260 sessions and 4|64 candidates.
--  No defaults. Exits zero on success. See docs/market-regimes.md.

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Continuous_Data;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Continuous.Sensitivity;
with Market.Validation.Regimes.Analysis;
with Market.Validation.Stability;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;
with System;

procedure Profile_Regimes is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package V renames Market.Validation;
   package W renames V.Windows;
   package G renames V.Regimes;
   package F renames G.Analysis;
   function Shape (N : Positive) return O.Extents is ([N]);
   function Field (N, Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "synthetic-lots" else Index'Image);
   function Decode (N : Positive; Index : O.Coordinates) return Positive is (Index (1));
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Finance : P.Configuration) return Boolean is (True);
   package Sweep is new O.Sweeps (Positive, Positive, Shape, Field, Decode, Encode, Admit);
   package C is new V.Continuous (Sweep);
   package Reset is new V.Walk_Forward (Sweep);
   package St is new V.Stability (Sweep, Reset, C);
   package Runs is new C.Sensitivity;
   type Rule is limited new S.Strategy with record
      Lots : Positive;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Rule; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure On_Release (Self : in out Rule; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      for I in 1 .. R.Series_Count (Batch) loop
         S.Set_Target (Decisions, I, R.Key_At (Batch, I),
                       (if R.Information (Batch).Sequence mod 7 = 0 then 0.0 else S.Target_Quantity (Self.Lots)));
      end loop;
   end On_Release;
   Calls : Natural := 0;
   function Create (Item : Positive; Finance : P.Configuration) return S.Strategy'Class is
   begin
      Calls := Calls + 1;
      return Rule'(S.Strategy with Lots => Item);
   end Create;

   procedure Measure (N, K : Positive) is
      Start : constant Time := Clock;
      Training : constant := 21;
      Last : constant Positive := N + Training;
      Folds : constant Positive := N / 63;
      Raw : constant Long_Long_Integer := Long_Long_Integer (Folds * K);
      Life : constant Long_Long_Integer := Long_Long_Integer (Folds * 2);
      Input : R.Snapshot;
      Schedule : BT.Execution_Schedule (1 .. Last);
      Data : Continuous_Data.Quotes (1 .. Last, 1 .. 2);
      Settings : constant P.Configuration := (M.Parse ("10000"), 64.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252);
      Budget : constant F.Limits := (N, N, 7, N);
      Classification, Stability, Attribution, Paired : Duration := 0.0;
      Bytes : Long_Long_Integer := 0;
      Unit : constant := System.Storage_Unit;
   begin
      for I in 1 .. Last loop
         for J in 1 .. 2 loop
            Data (I, J) := (10.0, Market.Bars.Price (7 + (I + J) mod 9));
         end loop;
      end loop;
      Continuous_Data.Generate (Input, Schedule, Data);
      declare
         Evaluation : aliased constant R.Snapshot := R.Slice (Input, Training + 1, Training + 1, Last);
         Item : constant Runs.Experiment := Runs.Run_Fixed
           (Input, Schedule, (W.Rolling, 1, Last, Training, 63, 63, 0, 0, W.Reject), K,
            (To_Unbounded_String ("synthetic"), To_Unbounded_String ("1"), To_Unbounded_String ("all")),
            Settings, Runs.Scenarios.Grid ([0, M.Parse ("1")], [0], [0], 1, 2),
            [others => <>], [(A.Net_Profit, A.Maximize)],
            (2, Raw, Life, (Folds, Raw, Raw + Life, Raw * Training * 2, 5040, Raw + Life, 5400, 2 * N)), Create'Access);
         Before : constant Natural := Calls;
         function Classify return G.Timeline is
           (G.Classify (Input, 2, Schedule, Training + 1, (10, 500, 20, 500, 252), (Last, N, N, 7, 49)));
         Stamp : constant Time := Clock;
         Labels : aliased constant G.Timeline := Classify;
         After : constant Time := Clock;
         procedure Retained (Result : F.Report) is
         begin
            Bytes := Bytes + Long_Long_Integer (Result'Size / Unit) +
              Long_Long_Integer (Result.Scheduled) * (F.Assignment'Object_Size / Unit) +
              Long_Long_Integer (Result.Drawdowns.Last_Index) * (F.Episode'Object_Size / Unit);
         end Retained;
         procedure Inspect (Ledger : P.Result) is
            T : constant Time := Clock;
            Result : constant F.Report := F.Attribute (Ledger, Labels, Budget);
         begin
            Attribution := Attribution + To_Duration (Clock - T);
            Retained (Result);
            pragma Assert (F.Attribute (Ledger, Labels, Budget).ID = Result.ID);
         end Inspect;
         procedure Match (Ledger : P.Result) is
            Comparison : constant BT.Benchmarks.Result := BT.Benchmarks.Compare
              (Ledger, Evaluation'Access, Schedule (Training + 1 .. Last),
               (BT.Benchmarks.Fixed_Shares, R.Key_At (Evaluation, 1), 2.0), Settings, (N, 2 * N, N));
            T : constant Time := Clock;
            Result : constant F.Report := F.Attribute (Comparison, Labels, Budget);
         begin
            Paired := To_Duration (Clock - T);
            Retained (Result);
            pragma Assert (F.Attribute (Comparison, Labels, Budget).ID = Result.ID);
         end Match;
         procedure Visit (Run : C.Result) is
         begin
            C.Visit_Portfolio (Run, Inspect'Access);
         end Visit;
         procedure Baseline (Run : C.Result) is
            function Analyze return St.Report is
              (St.Describe (Run, (3, (A.Net_Profit, A.Maximize), (A.Monetary, 0), 1, 0),
                            (Folds, Natural (Raw), 2 * Folds, N, Folds - 1), Labels'Access));
            T : constant Time := Clock;
            H : constant St.Report := Analyze;
         begin
            Stability := To_Duration (Clock - T);
            pragma Assert (Analyze.ID = H.ID);
            Bytes := Bytes + Long_Long_Integer (H'Size / Unit) + Long_Long_Integer (Folds - 1) * (St.Transition'Size / Unit);
            for Row of H.Rows loop
               Bytes := Bytes + Long_Long_Integer (Row'Size / Unit) + A.Retained_Bytes (Row.Ranking) +
                 Long_Long_Integer (Row.Line.Element'Size / Unit);
            end loop;
            C.Visit_Portfolio (Run, Match'Access);
            Visit (Run);
         end Baseline;
      begin
         Classification := To_Duration (After - Stamp);
         Bytes := Long_Long_Integer (Labels'Size / Unit) + Long_Long_Integer (N) * (G.Classification'Object_Size / Unit);
         pragma Assert (G.Identity (Classify) = G.Identity (Labels));
         Runs.Visit (Item, 1, Baseline'Access);
         Runs.Visit (Item, 2, Visit'Access);
         pragma Assert (Calls = Before and Before = Natural (Raw + Life));
         Put_Line ("Synthetic evaluation=" & N'Image & " grid=" & K'Image & " folds=" & Folds'Image &
                   " classify_s=" & Classification'Image & " stability_s=" & Stability'Image &
                   " scenarios_s=" & Attribution'Image & " paired_s=" & Paired'Image &
                   " wall_s=" & To_Duration (Clock - Start)'Image & " retained_payload_bytes=" & Bytes'Image);
      end;
   end Measure;
begin
   if Argument_Count /= 2 or else Argument (1) not in "252" | "1260" or else Argument (2) not in "4" | "64" then
      raise Constraint_Error;
   end if;
   Measure (Positive'Value (Argument (1)), Positive'Value (Argument (2)));
end Profile_Regimes;
