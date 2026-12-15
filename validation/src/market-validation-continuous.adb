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
   procedure Free is new Ada.Unchecked_Deallocation (Frozen_Schedule, Schedule_Access);

   overriding procedure Finalize (Item : in out Result) is
   begin
      Free (Item.Ledger);
      if Item.Frozen /= null then
         if Item.Frozen.Owners = 1 then
            Free (Item.Frozen);
         else
            Item.Frozen.Owners := Item.Frozen.Owners - 1;
            Item.Frozen := null;
         end if;
      end if;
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

   function Training_Cost (Slots : Positive; Window : Windows.Fold) return Positive is
     (Slots * (Window.Training.Last.Sequence - Window.Training.First.Sequence + 1));

   function Admit
     (Plan : Windows.Plan; Slots : Positive; Raw : Natural; Limits : Budget;
      Execution : O.Execution_Policy; Multiplicity : Positive) return Work
   is
      Remaining : Budget := Limits;
      N : constant Long_Long_Integer := Long_Long_Integer (Multiplicity);
      Sessions : constant Long_Long_Integer := Long_Long_Integer
        (Plan (Plan'Last).Testing.Last.Sequence - Plan (1).Testing.First.Sequence + 1);
      Lifecycles : constant Long_Long_Integer := N * Plan'Length;
      Training_Work : Long_Long_Integer;
      Valuations : Long_Long_Integer := Long_Long_Integer (Limits.Valuations);
   begin
      Charge (Valuations, N, Sessions, "valuations");
      Charge (Remaining.Training_Candidates, Plan'Length, Long_Long_Integer (Raw), "training_candidates");
      Charge (Remaining.Evaluations, Plan'Length, Long_Long_Integer (Raw), "evaluations");
      Charge (Remaining.Evaluations, Lifecycles, 1, "evaluations");
      Charge (Remaining.Ranking_Rows, Plan'Length, Long_Long_Integer (Raw + 1), "ranking_rows");
      Charge (Remaining.Evaluation_Work, N * Sessions, Long_Long_Integer (Slots), "evaluation_work");
      Charge (Remaining.Financial_Records, N * Sessions, Long_Long_Integer (Slots), "financial_records");
      Charge (Remaining.Financial_Records, Lifecycles, 2 * Long_Long_Integer (Slots), "financial_records");
      for Window of Plan loop
         declare
            Cost : constant Positive := Training_Cost (Slots, Window);
         begin
            if Raw > O.Max_Workload / Cost then
               raise Limit_Exceeded with "continuous_per_sweep_limit";
            end if;
            if Raw /= 0 then
               O.Check_Capacity (Execution, Cost);
            end if;
            Charge (Remaining.Training_And_Warm_Up, Long_Long_Integer (Natural'Max (1, Raw)),
                    Long_Long_Integer (Cost), "training_and_warm_up");
         end;
      end loop;
      Training_Work := Limits.Training_And_Warm_Up - Remaining.Training_And_Warm_Up;
      for Window of Plan loop
         Charge (Remaining.Training_And_Warm_Up, N * Long_Long_Integer (Slots),
                 Long_Long_Integer (Window.Testing.First.Sequence - Window.Test_Replay_First.Sequence),
                 "training_and_warm_up");
      end loop;
      return (Limits.Training_Candidates - Remaining.Training_Candidates, Lifecycles, Training_Work,
              Limits.Training_And_Warm_Up - Remaining.Training_And_Warm_Up - Training_Work,
              Limits.Evaluation_Work - Remaining.Evaluation_Work, Limits.Ranking_Rows - Remaining.Ranking_Rows,
              Limits.Financial_Records - Remaining.Financial_Records, Long_Long_Integer (Limits.Valuations) - Valuations);
   end Admit;

   function Geometry (Frozen : Schedule_Access) return Windows.Plan is
   begin
      return Plan : Windows.Plan (1 .. Natural (Frozen.Data.Length)) do
         for I in Plan'Range loop
            Plan (I) := Frozen.Data (I).Window;
         end loop;
      end return;
   end Geometry;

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
       Request : Windows.Configuration; Raw : Natural; Settings : P.Configuration;
      Filters : A.Filters; Objectives : A.Objectives; Limits : Budget;
       Execution : O.Execution_Policy; Measure : Boolean; Frozen : Schedule_Access := null) return Result;

   function Execute
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
       Request : Windows.Configuration; Raw : Natural; Settings : P.Configuration;
      Filters : A.Filters; Objectives : A.Objectives; Limits : Budget;
       Execution : O.Execution_Policy; Measure : Boolean; Frozen : Schedule_Access := null) return Result
   is
       Plan : constant Windows.Plan :=
         (if Frozen = null then Adjacent_Plan (Input, Request, Limits.Folds) else Geometry (Frozen));
      Slots : constant Positive := Replay.Series_Count (Input);
       Policy : constant O.Digest := (if Frozen = null then H.Digest (Policy_Hash (Filters, Objectives)) else (others => '0'));
      Segments : S.Segments (Plan'Range);

      function Openings (First, Last : Positive) return Backtest.Execution_Schedule is
        (Schedule (Schedule'First + (First - 1) .. Schedule'First + (Last - 1)));

      function Cost (Window : Windows.Fold) return Positive is
         (Training_Cost (Slots, Window));
   begin
      P.Check_Configuration (Input, Schedule, Settings);
       if Frozen = null then
          declare
             Charge_Of : constant Work := Admit (Plan, Slots, Raw, Limits, Execution, 1);
             pragma Unreferenced (Charge_Of);
          begin
             null;
          end;
      end if;
      for Window of Plan loop
         Segments (Window.Ordinal) := (Window.Test_Replay_First.Sequence, Window.Testing.First.Sequence,
                                       Window.Testing.Last.Sequence);
      end loop;

      return Item : Result do
         declare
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
                if Frozen /= null then
                   return;
                end if;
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
                  Item.Frozen.Data.Append
                    (Selection'(Window, Sweep.Candidate_At (Experiment, A.Ordinal_At (Ranking, 1)), Raw,
                       Raw - Completed, Ranking, Replay.Digest (Scope), Sweep.Schedule_Digest (Opens),
                       Sweep.Result_ID (Experiment), Selection_Evidence.Evidence (Experiment, Ranking, Window, Policy),
                       Sweep.Execution_Statistics (Experiment)));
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
                Build (Item.Frozen.Data (Ordinal).Winner.Settings, Execute, Constructed'Access);
            end Replacement;

            procedure Observe (Ordinal : Positive; Entry_State, Exit_State : S.Boundary_State; Replay_ID : String) is
               Before : P.Balances renames Entry_State.Account;
               Cancelled : Natural := 0;
            begin
               Phase := Reporting;
               if Ordinal > 1 then
                  declare
                      Prior : Evaluation_Fold renames Item.Data (Ordinal - 1);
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
                  (Evaluation_Fold'(Slots, Replay_ID, Entry_State, Exit_State,
                    (Exit_State.Intentions - Entry_State.Intentions, Exit_State.Buys - Entry_State.Buys,
                     Exit_State.Sells - Entry_State.Sells, Exit_State.Cash_Deferrals - Entry_State.Cash_Deferrals,
                      Exit_State.Missing_Openings - Entry_State.Missing_Openings, Cancelled)));
            end Observe;

            procedure Write (Bytes : String) is
            begin
               H.Update (Trace, Bytes);
            end Write;
         begin
            Item.Data.Reserve_Capacity (Ada.Containers.Count_Type (Plan'Length));
            if Frozen = null then
               Item.Frozen := new Frozen_Schedule;
               Item.Frozen.Data.Reserve_Capacity (Ada.Containers.Count_Type (Plan'Length));
            else
               Frozen.Owners := Frozen.Owners + 1;
               Item.Frozen := Frozen;
            end if;
            Item.Ledger := new P.Result'
              (S.Run (Input, Schedule, Segments, Settings,
                      Prepare'Access, Replacement'Access, Observe'Access));
            if Measure then
               Item.Evaluation_Time := To_Duration (Clock - Run_Started) - Item.Training_Time;
            end if;

            Write_Trace (Item, Write'Access);
            Item.Trace := H.Digest (Trace);
             if Frozen = null then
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
             else
                Frame (Hash, "market-validation-continuous-cost-run-v1");
                Frame (Hash, Item.Trace);
             end if;
             for Fold of Item.Frozen.Data loop
                Frame (Hash, Fold.Schedule_ID);
               Frame (Hash, Fold.Selection_ID);
                Frame (Hash, Fold.Winner.Parameter_ID);
                Frame (Hash, Fold.Winner.Configuration_ID);
                Number (Hash, Long_Long_Integer (Fold.Winner.Ordinal));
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

   generic
      Finance : P.Configuration;
      with function Factory (Item : Sweep.Parameters; Settings : P.Configuration) return Strategies.Strategy'Class;
   procedure Build_Fixed
     (Item : Sweep.Parameters; Execute : not null access procedure
        (Self : in out Strategies.Strategy'Class;
         Notify : access procedure
           (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set));
      Constructed : not null access procedure);

   procedure Build_Fixed
     (Item : Sweep.Parameters; Execute : not null access procedure
        (Self : in out Strategies.Strategy'Class;
         Notify : access procedure
           (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set));
      Constructed : not null access procedure)
   is
      Self : Strategies.Strategy'Class := Factory (Item, Finance);
   begin
      Constructed.all;
      Execute (Self, null);
   end Build_Fixed;

   generic
      Finance : P.Configuration;
      with function Factory (Item : Sweep.Parameters; Settings : P.Configuration) return P.Account_Strategy'Class;
   procedure Build_Account
     (Item : Sweep.Parameters; Execute : not null access procedure
        (Self : in out Strategies.Strategy'Class;
         Notify : access procedure
           (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set));
      Constructed : not null access procedure);

   procedure Build_Account
     (Item : Sweep.Parameters; Execute : not null access procedure
        (Self : in out Strategies.Strategy'Class;
         Notify : access procedure
           (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set));
      Constructed : not null access procedure)
   is
      Self : P.Account_Strategy'Class := Factory (Item, Finance);
      procedure Notify (Batch : Replay.Batch; Account : P.Account_Snapshot; Decisions : in out Strategies.Decision_Set) is
      begin
         P.On_Account_Release (Self, Batch, Account, Decisions);
      end Notify;
   begin
      Constructed.all;
      Execute (Self, Notify'Access);
   end Build_Account;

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
      function Factory (Item : Sweep.Parameters; Finance : P.Configuration) return Strategies.Strategy'Class
        renames Create.all;
      procedure Build is new Build_Fixed (Settings, Factory);
      function Run is new Execute (Train, Build);
   begin
      return Run (Input, Schedule, Windows_Of, Sweep.Candidate_Count (Values), Settings,
                  Filters, Objectives, Limits, Execution, Measure);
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
      function Factory (Item : Sweep.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class
        renames Create.all;
      procedure Build is new Build_Account (Settings, Factory);
      function Run is new Execute (Train, Build);
   begin
      return Run (Input, Schedule, Windows_Of, Sweep.Candidate_Count (Values), Settings,
                  Filters, Objectives, Limits, Execution, Measure);
   end Run_Account;

   function No_Training
     (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Limits : O.Budget) return Sweep.Experiment
   is
      pragma Unreferenced (Input, Schedule, Limits);
   begin
      return (raise Program_Error with "frozen_schedule_cannot_train");
   end No_Training;

   --  Frozen execution uses Geometry instead of this request.
   Unused_Request : constant Windows.Configuration := (Windows.Fixed_Holdout, 1, 1, 1, 1, 1, 0, 0, Windows.Reject);

   function Stress_Fixed
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule; Settings : P.Configuration; Baseline : Result;
      Create : not null access function (Item : Sweep.Parameters; Finance : P.Configuration)
        return Strategies.Strategy'Class;
      Measure : Boolean) return Result
   is
      function Factory (Item : Sweep.Parameters; Finance : P.Configuration) return Strategies.Strategy'Class
        renames Create.all;
      procedure Build is new Build_Fixed (Settings, Factory);
      function Run is new Execute (No_Training, Build);
   begin
      return Run (Input, Schedule, Unused_Request, 0, Settings, (others => <>), [], (0, 0, 0, 0, 0, 0, 0, 0),
                  O.Sequential, Measure, Baseline.Frozen);
   end Stress_Fixed;

   function Stress_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule; Settings : P.Configuration; Baseline : Result;
      Create : not null access function (Item : Sweep.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class;
      Measure : Boolean) return Result
   is
      function Factory (Item : Sweep.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class
        renames Create.all;
      procedure Build is new Build_Account (Settings, Factory);
      function Run is new Execute (No_Training, Build);
   begin
      return Run (Input, Schedule, Unused_Request, 0, Settings, (others => <>), [], (0, 0, 0, 0, 0, 0, 0, 0),
                  O.Sequential, Measure, Baseline.Frozen);
   end Stress_Account;

   function Count (Item : Result) return Positive is (Positive (Item.Data.Length));
   function Raw_Count (Item : Result; Ordinal : Positive) return Natural is
     (Item.Frozen.Data (Ordinal).Raw);
   function Fold_At (Item : Result; Ordinal : Positive) return Fold_Report is
      Pick : Selection renames Item.Frozen.Data (Ordinal);
      Fold : Evaluation_Fold renames Item.Data (Ordinal);
      Before : P.Balances renames Fold.Entry_State.Account;
      After : P.Balances renames Fold.Exit_State.Account;
   begin
      return (Fold.Slots, Pick.Window, Pick.Winner, Pick.Raw, Pick.Excluded, A.Count (Pick.Ranking), Pick.Ranking,
              Pick.Training_Replay, Pick.Schedule_ID, Pick.Training_Result, Pick.Selection_ID, Fold.Strategy_Replay,
              Fold.Entry_State, Fold.Exit_State, After.Equity - Before.Equity,
              Backtest.Performance.Period_Return (Before.Equity, After.Equity),
              After.Commissions - Before.Commissions, After.Slippage - Before.Slippage, Fold.Executions,
              Completed, Pick.Profile);
   end Fold_At;

   function Cancelled_At (Item : Result; Ordinal, Slot : Positive) return Backtest.Target_Intent is
   begin
      if Slot > Item.Data (Ordinal).Slots then
         raise Constraint_Error with "continuous_slot_range";
      end if;
      return (if Ordinal = 1 then (Present => False) else Item.Data (Ordinal - 1).Exit_State.Holdings (Slot).Unresolved);
   end Cancelled_At;

   function Fold_Of (Item : Result; Sequence : Positive) return Positive is
      First : constant Positive := Item.Frozen.Data (1).Window.Testing.First.Sequence;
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
             if Sequence <= Item.Frozen.Data (Middle).Window.Testing.Last.Sequence - First + 1 then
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
             Fold : Evaluation_Fold renames Item.Data (Ordinal);
             Window : Windows.Fold renames Item.Frozen.Data (Ordinal).Window;
         begin
            Number (Ordinal);
             Number (Window.Test_Replay_First.Sequence);
             Number (Window.Testing.First.Sequence);
             Number (Window.Testing.Last.Sequence);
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