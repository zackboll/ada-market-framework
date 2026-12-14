--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Strings.Fixed;
with GNAT.SHA256;
with Market.Backtest.Performance;
with Market.Optimization.Analysis.From_Sweeps;

package body Market.Validation.Walk_Forward is
   package O renames Optimization;
   package A renames O.Analysis;
   package Capture is new A.From_Sweeps (Sweep);
   package P renames Backtest.Portfolios;
   package H renames GNAT.SHA256;
   use Ada.Real_Time;
   use type Backtest.Performance.Ratio;
   use type Windows.Mode;

   function Trim (Value : String) return String is
     (Ada.Strings.Fixed.Trim (Value, Ada.Strings.Left));

   procedure Frame (Hash : in out H.Context; Value : String) is
   begin
      H.Update (Hash, Trim (Value'Length'Image) & ":" & Value);
   end Frame;

   procedure Number (Hash : in out H.Context; Value : Long_Long_Integer) is
   begin
      Frame (Hash, Trim (Value'Image));
   end Number;

   --  Preserve every machine digit, unlike an ordinary floating-point Image.
   --  Inputs have already been checked finite by optimization analysis.
   procedure Ratio_Field (Hash : in out H.Context; Value : Backtest.Performance.Ratio) is
      subtype Ratio is Backtest.Performance.Ratio;
      Radix : constant := Ratio'Machine_Radix;
      Fraction : Ratio := abs Ratio'Fraction (Value);
      Digits_Text : String (1 .. Ratio'Machine_Mantissa);
   begin
      if Value = 0.0 then
         Frame (Hash, "zero");
         return;
      end if;
      Frame (Hash, (if Value < 0.0 then "negative" else "positive"));
      Number (Hash, Radix);
      Number (Hash, Long_Long_Integer (Ratio'Exponent (Value)));
      for Ch of Digits_Text loop
         Fraction := Fraction * Ratio (Radix);
         declare
            Digit : constant Integer := Integer (Ratio'Floor (Fraction));
         begin
            Ch := Character'Val (Digit);
            Fraction := Fraction - Ratio (Digit);
         end;
      end loop;
      Frame (Hash, Digits_Text);
   end Ratio_Field;

   procedure Metric_Field (Hash : in out H.Context; Metric : A.Metric_Value) is
   begin
      Frame (Hash, Metric.Kind'Image);
      case Metric.Kind is
         when A.Absent => null;
         when A.Monetary => Frame (Hash, Trim (Metric.Amount'Image));
         when A.Counter => Number (Hash, Metric.Number);
         when A.Approximate => Ratio_Field (Hash, Metric.Ratio);
      end case;
   end Metric_Field;

   procedure Boundary_Field (Hash : in out H.Context; Item : Windows.Boundary) is
   begin
      Number (Hash, Long_Long_Integer (Item.Sequence));
      Frame (Hash, Item.Session.Day);
      Frame (Hash, Item.Session.Label_UTC);
      Frame (Hash, Item.Session.Eligible_UTC);
   end Boundary_Field;

   function Policy_Hash (Filters : A.Filters; Objectives : A.Objectives) return H.Context is
      Hash : H.Context := H.Initial_Context;
   begin
      for Name in A.Metric_Name loop
         Frame (Hash, Name'Image);
         Frame (Hash, (case Filters (Name).Bound.Kind is
                         when A.Absent => "DISABLED", when others => Filters (Name).Prefer'Image));
         Metric_Field (Hash, Filters (Name).Bound);
      end loop;
      Number (Hash, Long_Long_Integer (Objectives'Length));
      for Objective of Objectives loop
         Frame (Hash, Objective.Name'Image);
         Frame (Hash, Objective.Prefer'Image);
      end loop;
      return Hash;
   end Policy_Hash;

   function Testing_Outcome (Run : P.Result; Configuration : O.Digest) return Sweep.Outcome is
      Trace_Hash, Hash : H.Context := H.Initial_Context;
      procedure Write (Bytes : String) is
      begin
         H.Update (Trace_Hash, Bytes);
      end Write;
   begin
      P.Write_Trace (Run, Write'Access);
      declare
         Trace : constant O.Digest := H.Digest (Trace_Hash);
      begin
         Frame (Hash, "market-validation-testing-v1");
         Frame (Hash, Configuration);
         Frame (Hash, P.Replay_Digest (Run));
         Frame (Hash, Trace);
         return (True, P.Summary (Run), P.Initial_Balances (Run).Equity, Trace, H.Digest (Hash));
      end;
   end Testing_Outcome;

   --  Shared by Run_Fixed and Run_Account, which differ only in how a
   --  strategy is trained and tested. Order matters for the public
   --  contracts: (1) the plan and every policy, configuration, budget and
   --  capacity check complete before any factory or strategy runs, so a
   --  rejected request has no side effects; (2) folds then run one at a time
   --  in plan order, each releasing its sweep and test run before the next;
   --  (3) the result is assembled inside an extended return, so a failure in
   --  any fold propagates and no partial result escapes. Training budgets are
   --  exact per fold, so a sweep cannot exceed what preflight charged.
   generic
      with function Train
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Limits : O.Budget) return Sweep.Experiment;
      with function Test
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Item : Sweep.Parameters) return P.Result;
   function Execute
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Request : Windows.Configuration; Values : Sweep.Axes; Settings : P.Configuration;
      Filters : A.Filters; Objectives : A.Objectives; Limits : Budget;
      Execution : O.Execution_Policy; Measure : Boolean) return Result;

   function Execute
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Request : Windows.Configuration; Values : Sweep.Axes; Settings : P.Configuration;
      Filters : A.Filters; Objectives : A.Objectives; Limits : Budget;
      Execution : O.Execution_Policy; Measure : Boolean) return Result
   is
      Plan : constant Windows.Plan := Windows.Generate (Input, Request, Limits.Folds);
      Raw : constant Natural := Sweep.Candidate_Count (Values);
      Slots : constant Positive := Replay.Series_Count (Input);
      Work_Left : Long_Long_Integer := Limits.Slot_Releases;
      Hash : H.Context := H.Initial_Context;
      Policy : O.Digest;

      function Training_Cost (Window : Windows.Fold) return Positive is
        (Slots * (Window.Training.Last.Sequence - Window.Training.First.Sequence + 1));

      procedure Charge_Work (Runs, Cost : Positive) is
      begin
         if Long_Long_Integer (Runs) > Work_Left / Long_Long_Integer (Cost) then
            raise Limit_Exceeded with "validation_work_limit";
         end if;
         Work_Left := Work_Left - Long_Long_Integer (Runs) * Long_Long_Integer (Cost);
      end Charge_Work;

      function Openings (First, Last : Positive) return Backtest.Execution_Schedule is
        (Schedule (Schedule'First + (First - 1) .. Schedule'First + (Last - 1)));

      --  Preflight charged Raw candidates per fold; a different count means a
      --  `Shape` callback that is not stable, and the charges no longer hold.
      function Rank (Training : Sweep.Experiment) return A.Selection is
      begin
         if Sweep.Count (Training) /= Raw then
            raise Sweep.Invalid_Definition with "validation_shape_changed";
         end if;
         return A.Rank (A.Evaluate (Capture.Capture (Training), Filters), Objectives);
      end Rank;

      --  Selection evidence commits to the training window, the sweep result,
      --  the selection policy, every candidate's status and metric values,
      --  and the ranked order, so any change in what could have been chosen
      --  changes the fold identity even when the winner is the same.
      function Evidence (Training : Sweep.Experiment; Ranking : A.Selection;
                         Window : Windows.Fold) return O.Digest
      is
         Selection : H.Context := H.Initial_Context;
      begin
         Frame (Selection, "market-validation-selection-v1");
         Boundary_Field (Selection, Window.Training.First);
         Boundary_Field (Selection, Window.Training.Last);
         Frame (Selection, Sweep.Result_ID (Training));
         Frame (Selection, Policy);
         for Ordinal in 1 .. Raw loop
            declare
               Status : constant A.Decision := A.Status_At (Ranking, Ordinal);
            begin
               Frame (Selection, Status.Executed'Image);
               for Name in A.Metric_Name loop
                  Frame (Selection, Status.Rejected (Name)'Image);
                  Frame (Selection, Status.Missing_Filter (Name)'Image);
                  Frame (Selection, Status.Missing_Objective (Name)'Image);
                  Metric_Field (Selection, A.Value_At (Ranking, Ordinal, Name));
               end loop;
            end;
         end loop;
         Number (Selection, Long_Long_Integer (A.Count (Ranking)));
         for Index in 1 .. A.Count (Ranking) loop
            Number (Selection, Long_Long_Integer (A.Ordinal_At (Ranking, Index)));
         end loop;
         return H.Digest (Selection);
      end Evidence;

      --  One fold: train on the training slice only, rank and choose before
      --  the testing slice exists, then run the winner once on the testing
      --  slice (warm-up included) with a fresh instance. A fold without an
      --  eligible candidate is reported, not skipped, and runs no test.
      function Run_Fold (Window : Windows.Fold) return Fold_Report is
         type Winner (Present : Boolean) is record
            case Present is
               when True => Row : Sweep.Candidate;
               when False => null;
            end case;
         end record;
         First : constant Positive := Window.Training.First.Sequence;
         Last : constant Positive := Window.Training.Last.Sequence;
         Out_First : constant Positive := Window.Test_Replay_First.Sequence;
         Out_Last : constant Positive := Window.Testing.Last.Sequence;
         Training_Input : aliased constant Replay.Snapshot := Replay.Slice (Input, First, First, Last);
         Training : constant Sweep.Experiment := Train
           (Training_Input'Access, Openings (First, Last), (Raw, Raw * Training_Cost (Window)));
         Ranking : constant A.Selection := Rank (Training);
         Eligible : constant Natural := A.Count (Ranking);
         Selection : constant O.Digest := Evidence (Training, Ranking, Window);
         Chosen : constant Winner := (if Eligible = 0 then (Present => False)
                                      else (True, Sweep.Candidate_At (Training, A.Ordinal_At (Ranking, 1))));
         --  Copy testing bars only after freezing the training evidence and winner.
         Testing_Input : aliased constant Replay.Snapshot :=
           Replay.Slice (Input, Out_First, Window.Testing.First.Sequence, Out_Last);
         Testing_Replay : constant O.Digest := Replay.Digest (Testing_Input);
         Training_Replay : constant O.Digest := Replay.Digest (Training_Input);
         Completed : constant Natural := Sweep.Completed (Training);
         Profile : constant Sweep.Wall_Timings := Sweep.Execution_Statistics (Training);
         Fold_Hash : H.Context := H.Initial_Context;
      begin
         Frame (Fold_Hash, "market-validation-fold-v1");
         Number (Fold_Hash, Long_Long_Integer (Window.Ordinal));
         Frame (Fold_Hash, Selection);
         Boundary_Field (Fold_Hash, Window.Test_Replay_First);
         Frame (Fold_Hash, Window.Warm_Up.Present'Image);
         if Window.Warm_Up.Present then
            Boundary_Field (Fold_Hash, Window.Warm_Up.Releases.Last);
         end if;
         Boundary_Field (Fold_Hash, Window.Testing.First);
         Boundary_Field (Fold_Hash, Window.Testing.Last);
         Frame (Fold_Hash, Testing_Replay);
         for Opening of Openings (Out_First, Out_Last) loop
            Frame (Fold_Hash, Opening.Day);
            Frame (Fold_Hash, Opening.Opens_At);
         end loop;
         if not Chosen.Present then
            Frame (Fold_Hash, "no-eligible-candidate");
            return (No_Eligible_Candidate, Window, Raw, Completed, Raw - Completed, Eligible,
                    Ranking, Training_Replay, Testing_Replay, Selection, H.Digest (Fold_Hash), Profile, 0.0);
         end if;

         declare
            Selected : Sweep.Candidate renames Chosen.Row;
            Started : constant Time := (if Measure then Clock else Time_First);
            Testing : Sweep.Outcome;
         begin
            declare
               Run : constant P.Result := Test (Testing_Input'Access, Openings (Out_First, Out_Last),
                                                Selected.Settings);
            begin
               Testing := Testing_Outcome (Run, Selected.Configuration_ID);
            end;
            Frame (Fold_Hash, "evaluated");
            Frame (Fold_Hash, Selected.Parameter_ID);
            Frame (Fold_Hash, Selected.Result.Identity);
            Frame (Fold_Hash, Testing.Identity);
            return (Evaluated, Window, Raw, Completed, Raw - Completed, Eligible,
                    Ranking, Training_Replay, Testing_Replay, Selection, H.Digest (Fold_Hash), Profile,
                    (if Measure then To_Duration (Clock - Started) else 0.0), (Selected, Testing));
         exception
            when Fault : others =>
               raise Sweep.Candidate_Failure with "testing fold=" & Trim (Window.Ordinal'Image) &
                 " ordinal=" & Trim (Selected.Ordinal'Image) & " cause=" & Ada.Exceptions.Exception_Name (Fault);
         end;
      end Run_Fold;
   begin
      --  Check policy syntax on an empty assessment before invoking factories.
      declare
         Empty : A.Summary_Set;
         Checked : constant A.Selection := A.Rank (A.Evaluate (Empty, Filters), Objectives);
         pragma Unreferenced (Checked);
      begin
         null;
      end;
      Policy := H.Digest (Policy_Hash (Filters, Objectives));
      P.Check_Configuration (Input, Schedule, Settings);
      if Long_Long_Integer (Plan'Length) > Limits.Evaluations / Long_Long_Integer (Raw + 1) or else
        Long_Long_Integer (Plan'Length) > Limits.Retained_Rows / Long_Long_Integer (Raw + 1)
      then
         raise Limit_Exceeded with "validation_evaluation_or_retention_limit";
      end if;
      for Window of Plan loop
         declare
            Cost : constant Positive := Training_Cost (Window);
         begin
            if Raw > O.Max_Workload / Cost then
               raise Limit_Exceeded with "validation_per_sweep_limit";
            end if;
            if Raw /= 0 then
               O.Check_Capacity (Execution, Cost);
            end if;
            Charge_Work (Positive'Max (1, Raw), Cost);
            Charge_Work (1, Slots * (Window.Testing.Last.Sequence - Window.Test_Replay_First.Sequence + 1));
         end;
      end loop;

      Frame (Hash, "market-validation-plan-v1");
      Frame (Hash, Request.Kind'Image);
      Number (Hash, Long_Long_Integer (Request.First));
      Number (Hash, Long_Long_Integer (Request.Last));
      Number (Hash, Long_Long_Integer (Request.Training));
      Number (Hash, Long_Long_Integer (Request.Testing));
      Number (Hash, (if Request.Kind = Windows.Fixed_Holdout then 0 else Long_Long_Integer (Request.Step)));
      Number (Hash, Long_Long_Integer (Request.Gap));
      Number (Hash, Long_Long_Integer (Request.Warm_Up));
      Frame (Hash, Request.Incomplete'Image);
      Number (Hash, Long_Long_Integer (Plan'Length));
      return Item : Result do
         Item.Data.Reserve_Capacity (Ada.Containers.Count_Type (Plan'Length));
         for Window of Plan loop
            declare
               Report : constant Fold_Report := Run_Fold (Window);
            begin
               Frame (Hash, Report.Identity);
               Item.Data.Append (Report);
            end;
         end loop;
         Item.Digest := H.Digest (Hash);
      end return;
   end Execute;

   function Run_Fixed
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : P.Configuration; Filters : A.Filters; Objectives : A.Objectives; Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : P.Configuration) return Strategies.Strategy'Class;
      Execution : O.Execution_Policy := O.Sequential; Measure : Boolean := False) return Result
   is
      function Train
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Limits : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Fixed (Values, Source, Limits, Input, Schedule, Settings, Create, Execution, Measure));

      function Test
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Item : Sweep.Parameters) return P.Result
      is
         Self : Strategies.Strategy'Class := Create (Item, Settings);
      begin
         return P.Run (Input, Self, Schedule, Settings);
      end Test;
      function Run is new Execute (Train, Test);
   begin
      return Run (Input, Schedule, Windows_Of, Values, Settings, Filters, Objectives, Limits, Execution, Measure);
   end Run_Fixed;

   function Run_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : P.Configuration; Filters : A.Filters; Objectives : A.Objectives; Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class;
      Execution : O.Execution_Policy := O.Sequential; Measure : Boolean := False) return Result
   is
      function Train
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Limits : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Account (Values, Source, Limits, Input, Schedule, Settings, Create, Execution, Measure));

      function Test
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Item : Sweep.Parameters) return P.Result
      is
         Self : P.Account_Strategy'Class := Create (Item, Settings);
      begin
         return P.Run_With_Account (Input, Self, Schedule, Settings);
      end Test;
      function Run is new Execute (Train, Test);
   begin
      return Run (Input, Schedule, Windows_Of, Values, Settings, Filters, Objectives, Limits, Execution, Measure);
   end Run_Account;

   function Count (Item : Result) return Natural is (Natural (Item.Data.Length));
   function Fold_At (Item : Result; Ordinal : Positive) return Fold_Report is (Item.Data (Ordinal));
   procedure Visit_Evaluation
     (Item : Result; Ordinal : Positive; Process : not null access procedure (Runs : Evaluation))
   is
      Fold : Fold_Report renames Item.Data (Ordinal);
   begin
      if Fold.Status = Evaluated then
         Process (Fold.Runs);
      end if;
   end Visit_Evaluation;
   function Identity (Item : Result) return O.Digest is (Item.Digest);
end Market.Validation.Walk_Forward;
