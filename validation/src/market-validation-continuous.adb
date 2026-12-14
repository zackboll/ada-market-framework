--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Market.Validation.Training;

package body Market.Validation.Continuous is
   package O renames Optimization;
   package A renames O.Analysis;
   package P renames Backtest.Portfolios;
   package S renames P.Segmented;
   package H renames GNAT.SHA256;
   package Selection_Evidence is new Training.Selection (Sweep);
   use Training;
   use Ada.Real_Time;
   use type Backtest.Money.Amount, Windows.Mode, Windows.Session_Count, P.Balances;

   procedure Free is new Ada.Unchecked_Deallocation (P.Result, Ledger_Access);

   overriding procedure Finalize (Item : in out Result) is
   begin
      Free (Item.Ledger);
   end Finalize;

   function Adjacent_Plan
     (Input : Replay.Snapshot; Request : Windows.Configuration; Limit : Natural) return Windows.Plan
   is
   begin
      if Request.Gap /= 0 or else (Request.Kind /= Windows.Fixed_Holdout and then Request.Step /= Request.Testing) then
         raise Invalid_Plan with "continuous_requires_adjacent_evaluation_and_zero_gap";
      end if;
      return Windows.Generate (Input, Request, Limit);
   end Adjacent_Plan;

   --  Debit a bounded product without evaluating it until it fits.
   procedure Charge (Remaining : in out Long_Long_Integer; Units, Per_Unit : Long_Long_Integer; Name : String) is
   begin
      if Per_Unit /= 0 and then Units > Remaining / Per_Unit then
         raise Limit_Exceeded with "continuous_" & Name & "_limit";
      end if;
      Remaining := Remaining - Units * Per_Unit;
   end Charge;

   generic
      with function Train
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Limits : O.Budget) return Sweep.Experiment;
      with procedure Build
        (Item : Sweep.Parameters; Execute : not null access procedure
           (Self : in out Strategies.Strategy'Class;
            Notify : access procedure
              (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set));
         Constructed : not null access procedure);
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
      Plan : constant Windows.Plan := Adjacent_Plan (Input, Request, Limits.Folds);
      Slots : constant Positive := Replay.Series_Count (Input);
      Raw : constant Natural := Sweep.Candidate_Count (Values);
      Policy : constant O.Digest := H.Digest (Policy_Hash (Filters, Objectives));
      Segments : S.Segments (Plan'Range);
      Remaining : Budget := Limits;
      Evaluation_Sessions : constant Positive :=
        Plan (Plan'Last).Testing.Last.Sequence - Plan (1).Testing.First.Sequence + 1;

      function Openings (First, Last : Positive) return Backtest.Execution_Schedule is
        (Schedule (Schedule'First + (First - 1) .. Schedule'First + (Last - 1)));

      function Cost (Window : Windows.Fold) return Positive is
        (Slots * (Window.Training.Last.Sequence - Window.Training.First.Sequence + 1));
   begin
      P.Check_Configuration (Input, Schedule, Settings);
      if Evaluation_Sessions > Limits.Valuations then
         raise Limit_Exceeded with "continuous_valuations_limit";
      end if;
      Charge (Remaining.Training_Candidates, Plan'Length, Long_Long_Integer (Raw), "training_candidates");
      Charge (Remaining.Evaluations, Plan'Length, Long_Long_Integer (Raw + 1), "evaluations");
      Charge (Remaining.Ranking_Rows, Plan'Length, Long_Long_Integer (Raw + 1), "ranking_rows");
      Charge (Remaining.Evaluation_Work, Long_Long_Integer (Slots), Long_Long_Integer (Evaluation_Sessions),
              "evaluation_work");
      Charge (Remaining.Financial_Records, Long_Long_Integer (Slots), Long_Long_Integer (Evaluation_Sessions),
              "financial_records");
      Charge (Remaining.Financial_Records, 2 * Long_Long_Integer (Slots), Plan'Length, "financial_records");
      for Window of Plan loop
         if Raw > O.Max_Workload / Cost (Window) then
            raise Limit_Exceeded with "continuous_per_sweep_limit";
         end if;
         if Raw /= 0 then
            O.Check_Capacity (Execution, Cost (Window));
         end if;
         Charge (Remaining.Training_And_Warm_Up, Long_Long_Integer (Natural'Max (1, Raw)),
                 Long_Long_Integer (Cost (Window)), "training_and_warm_up");
         Charge (Remaining.Training_And_Warm_Up, Long_Long_Integer (Slots),
                 Long_Long_Integer (Window.Testing.First.Sequence - Window.Test_Replay_First.Sequence),
                 "training_and_warm_up");
         Segments (Window.Ordinal) := (Window.Test_Replay_First.Sequence, Window.Testing.First.Sequence,
                                       Window.Testing.Last.Sequence);
      end loop;

      return Item : Result do
         Item.Data.Reserve_Capacity (Ada.Containers.Count_Type (Plan'Length));
         declare
            type Frozen_Selection is record
               Winner : Sweep.Candidate;
               Excluded : Natural;
               Ranking : A.Selection;
               Training_Replay, Schedule_ID, Training_Result, Selection_ID : O.Digest;
               Profile : Sweep.Wall_Timings;
            end record;
            Frozen : Frozen_Selection;
            Active : Positive := 1;
            type Processing_Phase is (Preparing, Constructing, Executing, Reporting);
            Phase : Processing_Phase := Preparing;
            No_Winner : Boolean := False;
            Run_Started : constant Time := (if Measure then Clock else Time_First);
            Hash, Trace : H.Context := H.Initial_Context;

            procedure Prepare (Ordinal : Positive) is
               Window : Windows.Fold renames Plan (Ordinal);
               First : constant Positive := Window.Training.First.Sequence;
               Last : constant Positive := Window.Training.Last.Sequence;
            begin
               Active := Ordinal;
               Phase := Preparing;
               declare
                  Started : constant Time := (if Measure then Clock else Time_First);
                  Scope : aliased constant Replay.Snapshot := Replay.Slice (Input, First, First, Last);
                  Opens : constant Backtest.Execution_Schedule := Openings (First, Last);
                  Experiment : constant Sweep.Experiment := Train (Scope'Access, Opens, (Raw, Raw * Cost (Window)));
                  Ranking : constant A.Selection := Selection_Evidence.Rank (Experiment, Filters, Objectives, Raw);
                  Completed : constant Natural := Sweep.Completed (Experiment);
               begin
                  if A.Count (Ranking) = 0 then
                     No_Winner := True;
                     raise Selection_Failure with "fold=" & Trim (Ordinal'Image) &
                       " training=" & Trim (First'Image) & ".." & Trim (Last'Image) &
                       " dates=" & Window.Training.First.Session.Day & ".." & Window.Training.Last.Session.Day &
                       " candidates=" & Trim (Raw'Image) & " excluded=" & Trim (Natural'Image (Raw - Completed)) &
                       " category=" & (if Raw = 0 then "empty-grid" elsif Completed = 0 then "all-excluded"
                                        else "filters-or-objectives");
                  end if;
                  Frozen := (Sweep.Candidate_At (Experiment, A.Ordinal_At (Ranking, 1)), Raw - Completed, Ranking,
                             Replay.Digest (Scope), Sweep.Schedule_Digest (Opens), Sweep.Result_ID (Experiment),
                             Selection_Evidence.Evidence (Experiment, Ranking, Window, Policy),
                             Sweep.Execution_Statistics (Experiment));
                  if Measure then
                     Item.Training_Time := Item.Training_Time + To_Duration (Clock - Started);
                  end if;
               end;
            end Prepare;

            procedure Replacement
              (Ordinal : Positive; Execute : not null access procedure
                 (Self : in out Strategies.Strategy'Class;
                  Notify : access procedure
                    (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set)))
            is
               procedure Constructed is
               begin
                  Phase := Executing;
               end Constructed;
            begin
               Phase := Constructing;
               if Ordinal /= Active then
                  raise Program_Error with "continuous_unprepared_fold";
               end if;
               Build (Frozen.Winner.Settings, Execute, Constructed'Access);
            end Replacement;

            procedure Observe (Ordinal : Positive; Entry_State, Exit_State : S.Boundary_State; Replay_ID : String) is
               Before : P.Balances renames Entry_State.Account;
               After : P.Balances renames Exit_State.Account;
               Cancelled : Natural := 0;
            begin
               Phase := Reporting;
               if Ordinal > 1 then
                  declare
                     Prior : Fold_Report renames Item.Data (Ordinal - 1);
                  begin
                     if Before /= Prior.Exit_State.Account then
                        raise Backtest.Execution_Failure with "continuous_unreconciled_boundary";
                     end if;
                     for Holding of Prior.Exit_State.Holdings loop
                        if Holding.Unresolved.Present then
                           Cancelled := Cancelled + 1;
                        end if;
                     end loop;
                  end;
               end if;
               Item.Cancelled := Item.Cancelled + Cancelled;
               Item.Data.Append
                 (Fold_Report'(Slots, Plan (Ordinal), Frozen.Winner, Raw, Frozen.Excluded, A.Count (Frozen.Ranking),
                    Frozen.Ranking, Frozen.Training_Replay, Frozen.Schedule_ID, Frozen.Training_Result,
                    Frozen.Selection_ID, Replay_ID, Entry_State, Exit_State, After.Equity - Before.Equity,
                    Backtest.Performance.Period_Return (Before.Equity, After.Equity),
                    After.Commissions - Before.Commissions, After.Slippage - Before.Slippage,
                    (Exit_State.Intentions - Entry_State.Intentions, Exit_State.Buys - Entry_State.Buys,
                     Exit_State.Sells - Entry_State.Sells, Exit_State.Cash_Deferrals - Entry_State.Cash_Deferrals,
                     Exit_State.Missing_Openings - Entry_State.Missing_Openings, Cancelled), Completed, Frozen.Profile));
            end Observe;

            procedure Write (Bytes : String) is
            begin
               H.Update (Trace, Bytes);
            end Write;
         begin
            Item.Ledger := new P.Result'
              (S.Run (Input, Schedule, Segments, Settings,
                      Prepare'Access, Replacement'Access, Observe'Access));
            if Measure then
               Item.Evaluation_Time := To_Duration (Clock - Run_Started) - Item.Training_Time;
            end if;

            Write_Trace (Item, Write'Access);
            Item.Trace := H.Digest (Trace);
            Frame (Hash, "market-validation-continuous-v1");
            Frame (Hash, Item.Trace);
            Frame (Hash, Request.Kind'Image);
            Number (Hash, Long_Long_Integer (Request.First));
            Number (Hash, Long_Long_Integer (Request.Last));
            Number (Hash, Long_Long_Integer (Request.Training));
            Number (Hash, Long_Long_Integer (Request.Testing));
            Number (Hash, (if Request.Kind = Windows.Fixed_Holdout then 0 else Long_Long_Integer (Request.Step)));
            Number (Hash, Long_Long_Integer (Request.Gap));
            Number (Hash, Long_Long_Integer (Request.Warm_Up));
            Frame (Hash, Request.Incomplete'Image);
            Frame (Hash, Policy);
            for Fold of Item.Data loop
               Frame (Hash, Fold.Training_Openings);
               Frame (Hash, Fold.Selection_ID);
               Frame (Hash, Fold.Selected.Parameter_ID);
               Frame (Hash, Fold.Selected.Configuration_ID);
               Number (Hash, Long_Long_Integer (Fold.Selected.Ordinal));
            end loop;
            Item.ID := H.Digest (Hash);
         exception
            when Fault : Selection_Failure =>
               --  Only our Prepare emits this exception intentionally. A user
               --  factory or callback could also raise it with private text.
               if No_Winner then
                  raise;
               end if;
               raise Run_Failure with "continuous fold=" & Trim (Active'Image) & " phase=" & Phase'Image &
                 " cause=" & Ada.Exceptions.Exception_Name (Fault);
            when Fault : others =>
               raise Run_Failure with "continuous fold=" & Trim (Active'Image) & " phase=" & Phase'Image &
                 " cause=" & Ada.Exceptions.Exception_Name (Fault);
         end;
      end return;
   end Execute;

   function Run_Fixed
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : P.Configuration; Filters : A.Filters; Objectives : A.Objectives; Limits : Budget;
      Create : not null access function (Item : Sweep.Parameters; Finance : P.Configuration)
        return Strategies.Strategy'Class;
      Execution : O.Execution_Policy := O.Sequential; Measure : Boolean := False) return Result
   is
      function Train
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Limits : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Fixed (Values, Source, Limits, Input, Schedule, Settings, Create, Execution, Measure));
      procedure Build
        (Item : Sweep.Parameters; Execute : not null access procedure
           (Self : in out Strategies.Strategy'Class;
            Notify : access procedure
              (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set));
         Constructed : not null access procedure)
      is
         Self : Strategies.Strategy'Class := Create (Item, Settings);
      begin
         Constructed.all;
         Execute (Self, null);
      end Build;
      function Run is new Execute (Train, Build);
   begin
      return Run (Input, Schedule, Windows_Of, Values, Settings, Filters, Objectives, Limits, Execution, Measure);
   end Run_Fixed;

   function Run_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : P.Configuration; Filters : A.Filters; Objectives : A.Objectives; Limits : Budget;
      Create : not null access function (Item : Sweep.Parameters; Finance : P.Configuration)
        return P.Account_Strategy'Class;
      Execution : O.Execution_Policy := O.Sequential; Measure : Boolean := False) return Result
   is
      function Train
        (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
         Limits : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Account (Values, Source, Limits, Input, Schedule, Settings, Create, Execution, Measure));
      procedure Build
        (Item : Sweep.Parameters; Execute : not null access procedure
           (Self : in out Strategies.Strategy'Class;
            Notify : access procedure
              (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set));
         Constructed : not null access procedure)
      is
         Self : P.Account_Strategy'Class := Create (Item, Settings);
         procedure Notify (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set) is
         begin
            P.On_Account_Release (Self, Batch, Account, Decisions);
         end Notify;
      begin
         Constructed.all;
         Execute (Self, Notify'Access);
      end Build;
      function Run is new Execute (Train, Build);
   begin
      return Run (Input, Schedule, Windows_Of, Values, Settings, Filters, Objectives, Limits, Execution, Measure);
   end Run_Account;

   function Count (Item : Result) return Positive is (Positive (Item.Data.Length));
   function Fold_At (Item : Result; Ordinal : Positive) return Fold_Report is (Item.Data (Ordinal));

   function Cancelled_At (Item : Result; Ordinal, Slot : Positive) return Backtest.Target_Intent is
   begin
      if Slot > Item.Data (Ordinal).Slots then
         raise Constraint_Error with "continuous_slot_range";
      end if;
      return (if Ordinal = 1 then (Present => False) else Item.Data (Ordinal - 1).Exit_State.Holdings (Slot).Unresolved);
   end Cancelled_At;

   function Fold_Of (Item : Result; Sequence : Positive) return Positive is
      First : constant Positive := Item.Data (1).Window.Testing.First.Sequence;
      Low : Positive := 1;
      High : Positive := Count (Item);
   begin
      if Sequence > P.Release_Count (Item.Ledger.all, Replay.Evaluation) then
         raise Constraint_Error with "continuous_sequence_range";
      end if;
      while Low < High loop
         declare
            Middle : constant Positive := Low + (High - Low) / 2;
         begin
            if Sequence <= Item.Data (Middle).Window.Testing.Last.Sequence - First + 1 then
               High := Middle;
            else
               Low := Middle + 1;
            end if;
         end;
      end loop;
      return Low;
   end Fold_Of;

   procedure Visit_Portfolio (Item : Result; Process : not null access procedure (Ledger : P.Result)) is
   begin
      Process (Item.Ledger.all);
   end Visit_Portfolio;

   function Cancellations (Item : Result) return Natural is (Item.Cancelled);
   function Training_Seconds (Item : Result) return Duration is (Item.Training_Time);
   function Evaluation_Seconds (Item : Result) return Duration is (Item.Evaluation_Time);
   function Trace_ID (Item : Result) return O.Digest is (Item.Trace);
   function Identity (Item : Result) return O.Digest is (Item.ID);

   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String)) is
      procedure Field (Value : String) is
      begin
         Write (Trim (Value'Length'Image) & ":" & Value);
      end Field;
      procedure Number (Value : Natural) is
      begin
         Field (Trim (Value'Image));
      end Number;
   begin
      Field ("market-continuous-trace-v1");
      Field ("retire-unfulfilled-clear-desired-preserve-holdings-v1");
      Field ("isolated-original-cash-only-warm-up-v1");
      Number (Count (Item));
      Number (Cancellations (Item));
      for Ordinal in 1 .. Count (Item) loop
         declare
            Fold : Fold_Report renames Item.Data (Ordinal);
         begin
            Number (Ordinal);
            Number (Fold.Window.Test_Replay_First.Sequence);
            Number (Fold.Window.Testing.First.Sequence);
            Number (Fold.Window.Testing.Last.Sequence);
            Field (Fold.Strategy_Replay);
            Number (Fold.Executions.Cancellations);
            for Slot in 1 .. Fold.Slots loop
               declare
                  Cancelled : constant Backtest.Target_Intent := Cancelled_At (Item, Ordinal, Slot);
               begin
                  if Cancelled.Present then
                     Number (Slot);
                     Number (Ordinal - 1);
                     Number (Cancelled.Origin.Sequence);
                     Field (Cancelled.Origin.Available_At);
                     Field (Trim (Cancelled.Target'Image));
                  end if;
               end;
            end loop;
         end;
      end loop;
      P.Write_Trace (Item.Ledger.all, Write);
   end Write_Trace;
end Market.Validation.Continuous;