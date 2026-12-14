--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;

package body Market.Validation.Sensitivity.Runs is
   package P renames Backtest.Portfolios;
   package O renames Optimization;
   package H renames GNAT.SHA256;
   use Ada.Real_Time;
   use type Baseline.Fold_Status;

   --  A walk's original validation is owned by exactly one Walk_Result; no
   --  accessor returns the pointer, so Finalize is the only deallocation.
   procedure Free is new Ada.Unchecked_Deallocation (Baseline.Result, Baseline_Pointer);

   overriding procedure Finalize (Item : in out Walk_Result) is
   begin
      Free (Item.Original);
   end Finalize;

   procedure Check (Charge : Statistics; Limits : Budget) is
   begin
      if Charge.Baseline_Tests + Charge.Stress_Tests + Charge.Training_Evaluations > Limits.Evaluations
        or else Charge.Slot_Releases > Limits.Slot_Releases
        or else Charge.Retained_Rows > Limits.Retained_Rows
      then
         raise Limit_Exceeded with "sensitivity_cumulative_budget";
      end if;
   end Check;

   --  Summarizes a completed run. The outcome's Identity is a blank
   --  placeholder: sensitivity rows commit to Trace (and their own row
   --  identity), never to this field, unlike sweep rows.
   function Extract (Run : P.Result) return Sweep.Outcome is
      Hash : H.Context := H.Initial_Context;
      procedure Write (Bytes : String) is
      begin
         H.Update (Hash, Bytes);
      end Write;
   begin
      P.Write_Trace (Run, Write'Access);
      return (True, P.Summary (Run), P.Initial_Balances (Run).Equity, H.Digest (Hash), (others => ' '));
   end Extract;

   --  Precompute the scenario assumptions (and validate provenance) once.
   type Digests is array (Positive range <>) of O.Digest;
   function Assumptions (Costs : Scenarios.Scenario_Set; Settings : P.Configuration;
                         Source : Sweep.Provenance; With_Account : Boolean) return Digests is
   begin
      return Values : Digests (1 .. Scenarios.Count (Costs)) do
         for I in Values'Range loop
            Values (I) := Sweep.Assumption_Identity (Source, Scenarios.Apply (Costs, I, Settings), With_Account);
         end loop;
      end return;
   end Assumptions;

   --  Builds one outcome row. Fold zero is a standalone run, which has no
   --  fold identity to commit to. Comparisons are always against Base, the
   --  baseline scenario's completed run in the same fold.
   function Row (Costs : Scenarios.Scenario_Set; Scenario : Positive; Fold : Natural;
                 Finance : P.Configuration; Assumption, Replay_ID, Opening_ID, Fold_ID : O.Digest;
                 Completed : Sweep.Outcome; Base : Sweep.Outcome; Parameter_ID : O.Digest) return Outcome
   is
      Definition : constant Scenarios.Scenario := Scenarios.At_Ordinal (Costs, Scenario);
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-sensitivity-outcome-v1");
      Frame (Hash, Scenarios.Identity (Definition));
      Frame (Hash, Assumption);
      Frame (Hash, Replay_ID);
      Frame (Hash, Opening_ID);
      if Fold /= 0 then
         Frame (Hash, Fold_ID);
      end if;
      Frame (Hash, (if Completed.Executed then "evaluated" else "no-eligible-candidate"));
      if Completed.Executed then
         Frame (Hash, Parameter_ID);
         Frame (Hash, Completed.Trace);
         return (Evaluated, Scenario, Fold, Definition, Finance, Replay_ID, Opening_ID, H.Digest (Hash),
                 Parameter_ID, Completed.Starting_Capital, Completed.Report, Completed.Trace,
                 Compare (Completed.Report, Base.Report));
      end if;
      return (No_Eligible_Candidate, Scenario, Fold, Definition, Finance, Replay_ID, Opening_ID, H.Digest (Hash));
   end Row;

   generic
      with function Simulate
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Item : Sweep.Parameters; Finance : P.Configuration) return P.Result;
   function Evaluate
     (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Item : Sweep.Parameters; Finance : P.Configuration; Scenario : Positive; Fold : Natural) return Sweep.Outcome;

   function Evaluate
     (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Item : Sweep.Parameters; Finance : P.Configuration; Scenario : Positive; Fold : Natural) return Sweep.Outcome is
   begin
      declare
         Run : constant P.Result := Simulate (Input, Schedule, Item, Finance);
      begin
         return Extract (Run);
      end;
   exception
      when Fault : others =>
         raise Sweep.Candidate_Failure with "sensitivity fold=" & Trim (Fold'Image) &
           " scenario=" & Trim (Scenario'Image) & " cause=" & Ada.Exceptions.Exception_Name (Fault);
   end Evaluate;

   --  The baseline scenario runs first and exactly once; its outcome is
   --  reused for its own row. All charges are checked before that first run.
   function Standalone
     (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Item : Sweep.Parameters; Source : Sweep.Provenance; Settings : P.Configuration;
      Costs : Scenarios.Scenario_Set; Limits : Budget; Measure, With_Account : Boolean;
      Run_One : not null access function
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Item : Sweep.Parameters; Finance : P.Configuration; Scenario : Positive; Fold : Natural) return Sweep.Outcome)
      return Result
   is
      Width : constant Positive := Scenarios.Count (Costs);
      Base : constant Positive := Scenarios.Baseline_Of (Costs);
      Charge : Statistics :=
        (Baseline_Tests => 1, Stress_Tests => Work_Count (Width - 1), Retained_Rows => Work_Count (Width),
         Slot_Releases => Work_Count (Width) * Work_Count (Positive'Max
           (1, Replay.Series_Count (Input.all) * Replay.Release_Count (Input.all))), others => <>);
      Hash : H.Context := H.Initial_Context;
   begin
      if Width > Limits.Scenarios then
         raise Limit_Exceeded with "sensitivity_scenario_limit";
      end if;
      Check (Charge, Limits);
      P.Check_Configuration (Input.all, Schedule, Scenarios.Apply (Costs, Base, Settings));
      Frame (Hash, "market-sensitivity-standalone-v1");
      Frame (Hash, Scenarios.Identity (Costs));
      declare
         Finance : constant Digests := Assumptions (Costs, Settings, Source, With_Account);
         Parameter_ID : constant O.Digest := Sweep.Parameter_Identity (Item);
         Opening_ID : constant O.Digest := Sweep.Schedule_Digest (Schedule);
         Replay_ID : constant O.Digest := Replay.Digest (Input.all);
         Baseline_Run : constant Sweep.Outcome :=
           Run_One (Input, Schedule, Item, Scenarios.Apply (Costs, Base, Settings), Base, 0);
      begin
         return Report : Result do
            Report.Base := Base;
            Report.Width := Width;
            Report.Data.Reserve_Capacity (Ada.Containers.Count_Type (Width));
            for I in 1 .. Width loop
               declare
                  Effective : constant P.Configuration := Scenarios.Apply (Costs, I, Settings);
                  Started : constant Time := (if Measure then Clock else Time_First);
                  Completed : constant Sweep.Outcome :=
                    (if I = Base then Baseline_Run else Run_One (Input, Schedule, Item, Effective, I, 0));
                  Entry_Row : constant Outcome := Row (Costs, I, 0, Effective, Finance (I), Replay_ID,
                    Opening_ID, (others => ' '), Completed, Baseline_Run, Parameter_ID);
               begin
                  if Measure and I /= Base then
                     Charge.Stress_Seconds := Charge.Stress_Seconds + To_Duration (Clock - Started);
                  end if;
                  Frame (Hash, Entry_Row.Identity);
                  Report.Data.Append (Entry_Row);
               end;
            end loop;
            Report.ID := H.Digest (Hash);
            Report.Charge := Charge;
         end return;
      end;
   end Standalone;

   --  Runs the chronological validation once, with the baseline scenario's
   --  costs, then reruns each fold's selected parameters under every other
   --  scenario on the same testing slice. Selection never sees the stress
   --  scenarios. The baseline row reuses the validation's own test outcome,
   --  and a fold without a winner yields one empty row per scenario, so the
   --  matrix always has Fold_Count * Width rows in fold-major order.
   function Walk
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Request : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : P.Configuration; Costs : Scenarios.Scenario_Set; Limits : Budget;
      Measure, With_Account : Boolean;
      Run_Baseline : not null access function (Finance : P.Configuration) return Baseline.Result;
      Run_One : not null access function
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Item : Sweep.Parameters; Finance : P.Configuration; Scenario : Positive; Fold : Natural) return Sweep.Outcome)
      return Walk_Result
   is
      Width : constant Positive := Scenarios.Count (Costs);
      Base : constant Positive := Scenarios.Baseline_Of (Costs);
      Plan : constant Windows.Plan := Windows.Generate (Input, Request, Limits.Folds);
      Raw : constant Work_Count := Work_Count (Sweep.Candidate_Count (Values));
      Folds : constant Work_Count := Work_Count (Plan'Length);
      Slots : constant Work_Count := Work_Count (Replay.Series_Count (Input));
      --  Products are bounded by hard replay, Cartesian and scenario limits.
      Charge : Statistics := (Training_Evaluations => Folds * Raw, Baseline_Tests => Folds,
         Stress_Tests => Folds * Work_Count (Width - 1),
         Retained_Rows => Folds * (Raw + 1 + Work_Count (Width)), others => <>);
      Hash : H.Context := H.Initial_Context;
   begin
      if Width > Limits.Scenarios then
         raise Limit_Exceeded with "sensitivity_scenario_limit";
      end if;
      for Window of Plan loop
         Charge.Slot_Releases := Charge.Slot_Releases + Slots *
           (Work_Count'Max (1, Raw) * Work_Count (Window.Training.Last.Sequence - Window.Training.First.Sequence + 1)
            + Work_Count (Width) * Work_Count (Window.Testing.Last.Sequence - Window.Test_Replay_First.Sequence + 1));
      end loop;
      Check (Charge, Limits);
      Frame (Hash, "market-sensitivity-walk-v1");
      Frame (Hash, Scenarios.Identity (Costs));
      declare
         Finance : constant Digests := Assumptions (Costs, Settings, Source, With_Account);
      begin
         return Report : Walk_Result do
            Report.Original := new Baseline.Result'(Run_Baseline (Scenarios.Apply (Costs, Base, Settings)));
            Frame (Hash, Baseline.Identity (Report.Original.all));
            Report.Matrix.Base := Base;
            Report.Matrix.Width := Width;
            Report.Matrix.Data.Reserve_Capacity (Ada.Containers.Count_Type (Folds * Work_Count (Width)));
            for Window of Plan loop
               declare
                  Evidence : constant Baseline.Fold_Report := Baseline.Fold_At (Report.Original.all, Window.Ordinal);
                  First : constant Positive := Window.Test_Replay_First.Sequence;
                  Last : constant Positive := Window.Testing.Last.Sequence;
                  Openings : constant Backtest.Execution_Schedule :=
                    Schedule (Schedule'First + (First - 1) .. Schedule'First + (Last - 1));
                  Opening_ID : constant O.Digest := Sweep.Schedule_Digest (Openings);
                  Empty : constant Sweep.Outcome := (Executed => False);

                  procedure Append (I : Positive; Completed, Reference : Sweep.Outcome; Param : O.Digest) is
                     Entry_Row : constant Outcome := Row (Costs, I, Window.Ordinal, Scenarios.Apply (Costs, I, Settings),
                       Finance (I), Evidence.Testing_Replay, Opening_ID, Evidence.Identity, Completed, Reference, Param);
                  begin
                     Frame (Hash, Entry_Row.Identity);
                     Report.Matrix.Data.Append (Entry_Row);
                  end Append;
               begin
                  Charge.Training_Seconds := Charge.Training_Seconds + Evidence.Training_Profile.Total;
                  if Evidence.Status /= Baseline.Evaluated then
                     for I in 1 .. Width loop
                        Append (I, Empty, Empty, (others => ' '));
                     end loop;
                  elsif Width = 1 then
                     Append (Base, Evidence.Runs.Testing, Evidence.Runs.Testing, Evidence.Runs.Selected.Parameter_ID);
                  else
                     declare
                        Test_Input : aliased constant Replay.Snapshot :=
                          Replay.Slice (Input, First, Window.Testing.First.Sequence, Last);
                        Selected : Sweep.Candidate renames Evidence.Runs.Selected;
                     begin
                        for I in 1 .. Width loop
                           declare
                              Started : constant Time := (if Measure then Clock else Time_First);
                              Completed : constant Sweep.Outcome := (if I = Base then Evidence.Runs.Testing else
                                Run_One (Test_Input'Access, Openings, Selected.Settings,
                                         Scenarios.Apply (Costs, I, Settings), I, Window.Ordinal));
                           begin
                              Append (I, Completed, Evidence.Runs.Testing, Selected.Parameter_ID);
                              if Measure and I /= Base then
                                 Charge.Stress_Seconds := Charge.Stress_Seconds + To_Duration (Clock - Started);
                              end if;
                           end;
                        end loop;
                     end;
                  end if;
               end;
            end loop;
            Report.Matrix.ID := H.Digest (Hash);
            Report.Matrix.Charge := Charge;
         end return;
      end;
   end Walk;

   function Run_Fixed
     (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Item : Sweep.Parameters; Source : Sweep.Provenance; Settings : P.Configuration;
      Costs : Scenarios.Scenario_Set; Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : P.Configuration) return Strategies.Strategy'Class;
      Measure : Boolean := False) return Result
   is
      function Simulate (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
                         Item : Sweep.Parameters; Finance : P.Configuration) return P.Result is
         Self : Strategies.Strategy'Class := Create (Item, Finance);
      begin
         return P.Run (Input, Self, Schedule, Finance);
      end Simulate;
      function Run_One is new Evaluate (Simulate);
   begin
      return Standalone (Input, Schedule, Item, Source, Settings, Costs, Limits, Measure, False, Run_One'Access);
   end Run_Fixed;

   function Run_Account
     (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Item : Sweep.Parameters; Source : Sweep.Provenance; Settings : P.Configuration;
      Costs : Scenarios.Scenario_Set; Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class;
      Measure : Boolean := False) return Result
   is
      function Simulate (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
                         Item : Sweep.Parameters; Finance : P.Configuration) return P.Result is
         Self : P.Account_Strategy'Class := Create (Item, Finance);
      begin
         return P.Run_With_Account (Input, Self, Schedule, Finance);
      end Simulate;
      function Run_One is new Evaluate (Simulate);
   begin
      return Standalone (Input, Schedule, Item, Source, Settings, Costs, Limits, Measure, True, Run_One'Access);
   end Run_Account;

   function Walk_Fixed
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : P.Configuration; Costs : Scenarios.Scenario_Set;
      Filters : O.Analysis.Filters; Objectives : O.Analysis.Objectives; Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : P.Configuration) return Strategies.Strategy'Class;
      Execution : O.Execution_Policy := O.Sequential; Measure : Boolean := False) return Walk_Result
   is
      function Run_Baseline (Finance : P.Configuration) return Baseline.Result is
        (Baseline.Run_Fixed (Input, Schedule, Windows_Of, Values, Source, Finance, Filters, Objectives,
          (Limits.Folds, Limits.Evaluations, Limits.Slot_Releases, Limits.Retained_Rows), Create, Execution, Measure));
      function Simulate (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
                         Item : Sweep.Parameters; Finance : P.Configuration) return P.Result is
         Self : Strategies.Strategy'Class := Create (Item, Finance);
      begin
         return P.Run (Input, Self, Schedule, Finance);
      end Simulate;
      function Run_One is new Evaluate (Simulate);
   begin
      return Walk (Input, Schedule, Windows_Of, Values, Source, Settings, Costs, Limits, Measure, False,
                   Run_Baseline'Access, Run_One'Access);
   end Walk_Fixed;

   function Walk_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : P.Configuration; Costs : Scenarios.Scenario_Set;
      Filters : O.Analysis.Filters; Objectives : O.Analysis.Objectives; Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class;
      Execution : O.Execution_Policy := O.Sequential; Measure : Boolean := False) return Walk_Result
   is
      function Run_Baseline (Finance : P.Configuration) return Baseline.Result is
        (Baseline.Run_Account (Input, Schedule, Windows_Of, Values, Source, Finance, Filters, Objectives,
          (Limits.Folds, Limits.Evaluations, Limits.Slot_Releases, Limits.Retained_Rows), Create, Execution, Measure));
      function Simulate (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
                         Item : Sweep.Parameters; Finance : P.Configuration) return P.Result is
         Self : P.Account_Strategy'Class := Create (Item, Finance);
      begin
         return P.Run_With_Account (Input, Self, Schedule, Finance);
      end Simulate;
      function Run_One is new Evaluate (Simulate);
   begin
      return Walk (Input, Schedule, Windows_Of, Values, Source, Settings, Costs, Limits, Measure, True,
                   Run_Baseline'Access, Run_One'Access);
   end Walk_Account;

   function Rows_Of (Item : Result) return Outcomes is
     ([for I in 1 .. Item.Width => Item.Data (I)]);

   function Rows_Of (Item : Walk_Result; Fold : Positive) return Outcomes is
   begin
      if Fold > Fold_Count (Item) then
         raise Constraint_Error with "sensitivity_fold_ordinal";
      end if;
      return [for I in 1 .. Item.Matrix.Width => Item.Matrix.Data ((Fold - 1) * Item.Matrix.Width + I)];
   end Rows_Of;

   function Scenario_Rows (Item : Walk_Result; Scenario : Positive) return Outcomes is
   begin
      if Scenario > Item.Matrix.Width then
         raise Constraint_Error with "sensitivity_scenario_ordinal";
      end if;
      return [for F in 1 .. Fold_Count (Item) => Item.Matrix.Data ((F - 1) * Item.Matrix.Width + Scenario)];
   end Scenario_Rows;

   function Baseline_Fold (Item : Walk_Result; Fold : Positive) return Baseline.Fold_Report is
     (Baseline.Fold_At (Item.Original.all, Fold));
   function Baseline_ID (Item : Walk_Result) return O.Digest is (Baseline.Identity (Item.Original.all));
   function Baseline_Ordinal (Item : Result) return Positive is (Item.Base);
   function Baseline_Ordinal (Item : Walk_Result) return Positive is (Item.Matrix.Base);
   function Fold_Count (Item : Walk_Result) return Positive is (Baseline.Count (Item.Original.all));
   function Identity (Item : Result) return O.Digest is (Item.ID);
   function Identity (Item : Walk_Result) return O.Digest is (Item.Matrix.ID);
   function Profile (Item : Result) return Statistics is (Item.Charge);
   function Profile (Item : Walk_Result) return Statistics is (Item.Matrix.Charge);
end Market.Validation.Sensitivity.Runs;