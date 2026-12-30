--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Market.Validation.Training;

package body Market.Validation.Continuous.Sensitivity is
   package O renames Optimization;
   package A renames O.Analysis;
   package P renames Backtest.Portfolios;
   package F renames Backtest.Performance;
   package H renames GNAT.SHA256;
   package Cost_Analysis renames Validation.Sensitivity;
   use Ada.Real_Time;
   use Training;
   use type Cost_Analysis.Exact_Change, F.Ratio;

   procedure Free is new Ada.Unchecked_Deallocation (Result, Run_Access);

   overriding procedure Finalize (Item : in out Experiment) is
   begin
      for Row_Of of Item.Data loop
         Free (Row_Of.Run);
      end loop;
   end Finalize;

   function Schedule_Digest (Run : Result) return O.Digest is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-continuous-frozen-schedule-v1");
      Number (Hash, Long_Long_Integer (Continuous.Count (Run)));
      for Pick of Run.Frozen.Data loop
         Number (Hash, Long_Long_Integer (Pick.Window.Ordinal));
         Boundary_Field (Hash, Pick.Window.Training.First);
         Boundary_Field (Hash, Pick.Window.Training.Last);
         Boundary_Field (Hash, Pick.Window.Test_Replay_First);
         Boundary_Field (Hash, Pick.Window.Testing.First);
         Boundary_Field (Hash, Pick.Window.Testing.Last);
         Number (Hash, Long_Long_Integer (Pick.Winner.Ordinal));
         Frame (Hash, Pick.Winner.Parameter_ID);
         Frame (Hash, Pick.Winner.Configuration_ID);
         Frame (Hash, Pick.Training_Replay);
         Frame (Hash, Pick.Schedule_ID);
         Frame (Hash, Pick.Training_Result);
         Frame (Hash, Pick.Selection_ID);
      end loop;
      return H.Digest (Hash);
   end Schedule_Digest;

   function Metric_Change (Left, Right : F.Metric) return F.Metric is
     (if Left.Available and Right.Available then (True, Left.Value - Right.Value) else (Available => False));

   --  Accumulate increments in a widened type; neither a large interim loss
   --  nor a large later gain can conceal a failure to telescope.
   procedure Reconcile (Run : Result; Report : P.Report) is
      subtype Exact is Cost_Analysis.Exact_Change;
      Profit, Fees, Slip : Exact := 0;
      Buys, Sells, Deferred, Missing, Intentions, Cancelled : Natural := 0;
   begin
      for Fold of Run.Data loop
         declare
            Before : P.Balances renames Fold.Entry_State.Account;
            After : P.Balances renames Fold.Exit_State.Account;
         begin
            Profit := Profit + (Exact (After.Equity) - Exact (Before.Equity));
            Fees := Fees + (Exact (After.Commissions) - Exact (Before.Commissions));
            Slip := Slip + (Exact (After.Slippage) - Exact (Before.Slippage));
         end;
         Buys := Buys + Fold.Executions.Buys;
         Sells := Sells + Fold.Executions.Sells;
         Deferred := Deferred + Fold.Executions.Cash_Deferrals;
         Missing := Missing + Fold.Executions.Missing_Openings;
         Intentions := Intentions + Fold.Executions.Intentions;
         Cancelled := Cancelled + Fold.Executions.Cancellations;
      end loop;
      if Profit /= Exact (Report.Metrics.Net_Profit) or else Fees /= Exact (Report.Final.Commissions)
        or else Slip /= Exact (Report.Final.Slippage) or else Buys /= Report.Buys or else Sells /= Report.Sells
        or else Deferred /= Report.Cash_Deferrals or else Missing /= Report.Missing_Openings
        or else Intentions /= Report.Intentions or else Cancelled /= Continuous.Cancellations (Run)
      then
         raise Backtest.Execution_Failure with "continuous_cost_unreconciled_totals";
      end if;
   end Reconcile;

   generic
      with function Original (Effective : P.Configuration) return Result;
      with function Stress (Effective : P.Configuration; Base : Result) return Result;
   function Execute
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule; Windows_Of : Windows.Configuration;
      Raw : Natural; Settings : P.Configuration; Costs : Scenarios.Scenario_Set; Bounds : Limits;
      Execution : O.Execution_Policy; Measure : Boolean) return Experiment;

   function Execute
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule; Windows_Of : Windows.Configuration;
      Raw : Natural; Settings : P.Configuration; Costs : Scenarios.Scenario_Set; Bounds : Limits;
      Execution : O.Execution_Policy; Measure : Boolean) return Experiment
   is
      N : constant Positive := Scenarios.Count (Costs);
      Base : constant Positive := Scenarios.Baseline_Of (Costs);
      Plan : constant Windows.Plan := Adjacent_Plan (Input, Windows_Of, Bounds.Combined.Folds);
      Charge : constant Work := Admit (Plan, Replay.Series_Count (Input), Raw, Bounds.Combined, Execution, N);
      Started : constant Time := (if Measure then Clock else Time_First);
      Effective : array (1 .. N) of P.Configuration;
   begin
      if N > Bounds.Scenarios or else Charge.Training > Bounds.Training_Evaluations
        or else Charge.Lifecycles > Bounds.Lifecycles
      then
         raise Limit_Exceeded with "continuous_cost_experiment_limit";
      end if;
      for I in Effective'Range loop
         Effective (I) := Scenarios.Apply (Costs, I, Settings);
         P.Check_Configuration (Input, Schedule, Effective (I));
      end loop;

      return Item : Experiment do
         Item.Base := Base;
         Item.Charge := (Plan'Length, Charge.Training, Charge.Lifecycles, Charge.Training_Work, Charge.Warm_Up_Work,
                         Charge.Evaluation, Charge.Ranking, Charge.Financial, Charge.Valuations, 0.0, 0.0, 0.0, 0.0);
         Item.Data.Set_Length (Ada.Containers.Count_Type (N));
         declare
            Active : Positive := Base;
            In_Baseline : Boolean := True;
            Base_Report : P.Report;
            Hash : H.Context := H.Initial_Context;
            procedure Read_Base (Ledger : P.Result) is
            begin
               Base_Report := P.Summary (Ledger);
            end Read_Base;
         begin
            Item.Data (Base).Run := new Result'(Original (Effective (Base)));
            In_Baseline := False;
            declare
               Original_Run : Result renames Item.Data (Base).Run.all;
            begin
               Item.Charge.Training_Seconds := Training_Seconds (Original_Run);
               Item.Charge.Baseline_Seconds := Evaluation_Seconds (Original_Run);
               Item.Frozen_ID := Schedule_Digest (Original_Run);
               Visit_Portfolio (Original_Run, Read_Base'Access);
               Frame (Hash, "market-continuous-cost-sensitivity-v1");
               Frame (Hash, Continuous.Identity (Original_Run));
               Frame (Hash, Item.Frozen_ID);
               Frame (Hash, Scenarios.Identity (Costs));
            end;
            for I in Effective'Range loop
               Active := I;
               if I /= Base then
                  Item.Data (I).Run := new Result'(Stress (Effective (I), Item.Data (Base).Run.all));
                  Item.Charge.Stress_Seconds := Item.Charge.Stress_Seconds + Evaluation_Seconds (Item.Data (I).Run.all);
               end if;
               declare
                  Run : Result renames Item.Data (I).Run.all;
                  Definition : constant Scenarios.Scenario := Scenarios.At_Ordinal (Costs, I);
                  Report : P.Report;
                  Retired : constant Natural := Continuous.Cancellations (Run);
                  Row_Hash : H.Context := H.Initial_Context;
                  procedure Read (Ledger : P.Result) is
                  begin
                     Report := P.Summary (Ledger);
                  end Read;
               begin
                  Visit_Portfolio (Run, Read'Access);
                  Reconcile (Run, Report);
                  Frame (Row_Hash, "market-continuous-cost-scenario-v1");
                  Frame (Row_Hash, Continuous.Identity (Item.Data (Base).Run.all));
                  Frame (Row_Hash, Item.Frozen_ID);
                  Frame (Row_Hash, Scenarios.Identity (Costs));
                  Number (Row_Hash, Long_Long_Integer (I));
                  Frame (Row_Hash, Continuous.Identity (Run));
                  Item.Data (I).Summary :=
                    (Definition, Effective (I), Report, Retired, Continuous.Trace_ID (Run), H.Digest (Row_Hash),
                     (Cost_Analysis.Compare (Report, Base_Report),
                      Metric_Change (Report.Metrics.CAGR, Base_Report.Metrics.CAGR),
                      Metric_Change (Report.Metrics.Annualized_Volatility, Base_Report.Metrics.Annualized_Volatility),
                      Long_Long_Integer (Retired) - Long_Long_Integer (Continuous.Cancellations (Item.Data (Base).Run.all))));
                  Frame (Hash, Item.Data (I).Summary.ID);
               end;
            end loop;
            Item.ID := H.Digest (Hash);
            if Measure then
               Item.Charge.Evidence_Seconds := To_Duration (Clock - Started) - Item.Charge.Training_Seconds
                 - Item.Charge.Baseline_Seconds - Item.Charge.Stress_Seconds;
            end if;
         exception
            when Fault : Continuous.Run_Failure =>
               --  Only Continuous can raise this here; user exceptions were sanitized there.
               raise Scenario_Failure with "scenario=" & Trim (Active'Image) & " " & Ada.Exceptions.Exception_Message (Fault);
            when Continuous.Selection_Failure =>
               if In_Baseline then
                  raise;
               end if;
               raise Scenario_Failure with "scenario=" & Trim (Active'Image) & " invalid_stress_selection";
            when Fault : others =>
               if In_Baseline then
                  --  Preflight errors raised before any training retain their API types.
                  raise;
               end if;
               raise Scenario_Failure with "scenario=" & Trim (Active'Image) & " cause=" & Ada.Exceptions.Exception_Name (Fault);
         end;
      end return;
   end Execute;

   function Run_Fixed
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : P.Configuration; Costs : Scenarios.Scenario_Set; Filters : A.Filters; Objectives : A.Objectives;
      Bounds : Limits;
      Create : not null access function (Item : Sweep.Parameters; Finance : P.Configuration) return Strategies.Strategy'Class;
      Execution : O.Execution_Policy := O.Sequential; Measure : Boolean := False) return Experiment
   is
      function Original (Effective : P.Configuration) return Result is
        (Continuous.Run_Fixed (Input, Schedule, Windows_Of, Values, Source, Effective, Filters, Objectives,
                               Bounds.Combined, Create, Execution, Measure));
      function Stress (Effective : P.Configuration; Base : Result) return Result is
        (Stress_Fixed (Input, Schedule, Effective, Base, Create, Measure));
      function Run is new Execute (Original, Stress);
   begin
      return Run (Input, Schedule, Windows_Of, Sweep.Candidate_Count (Values), Settings, Costs, Bounds, Execution, Measure);
   end Run_Fixed;

   function Run_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : P.Configuration; Costs : Scenarios.Scenario_Set; Filters : A.Filters; Objectives : A.Objectives;
      Bounds : Limits;
      Create : not null access function (Item : Sweep.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class;
      Execution : O.Execution_Policy := O.Sequential; Measure : Boolean := False) return Experiment
   is
      function Original (Effective : P.Configuration) return Result is
        (Continuous.Run_Account (Input, Schedule, Windows_Of, Values, Source, Effective, Filters, Objectives,
                                 Bounds.Combined, Create, Execution, Measure));
      function Stress (Effective : P.Configuration; Base : Result) return Result is
        (Stress_Account (Input, Schedule, Effective, Base, Create, Measure));
      function Run is new Execute (Original, Stress);
   begin
      return Run (Input, Schedule, Windows_Of, Sweep.Candidate_Count (Values), Settings, Costs, Bounds, Execution, Measure);
   end Run_Account;

   function Count (Item : Experiment) return Positive is (Positive (Item.Data.Length));
   function Baseline (Item : Experiment) return Positive is (Item.Base);
   function At_Ordinal (Item : Experiment; Ordinal : Positive) return Outcome is (Item.Data (Ordinal).Summary);

   procedure Visit (Item : Experiment; Ordinal : Positive; Process : not null access procedure (Run : Result)) is
   begin
      Process (Item.Data (Ordinal).Run.all);
   end Visit;

   function Schedule_ID (Item : Experiment) return O.Digest is (Item.Frozen_ID);
   function Identity (Item : Experiment) return O.Digest is (Item.ID);
   function Profile (Item : Experiment) return Statistics is (Item.Charge);
end Market.Validation.Continuous.Sensitivity;