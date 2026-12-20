--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Intraday.Holdouts.Continuous.Sensitivity is
   package M renames Replay.Intraday;
   package O renames Optimization;
   package A renames O.Intraday_Analysis;
   package P renames Backtest.Intraday.Portfolios;
   package Perf renames Backtest.Intraday.Performance;
   package H renames GNAT.SHA256;
   use Ada.Real_Time;
   use type Backtest.Money.Amount, Exact_Change, Perf.Ratio, Ada.Containers.Count_Type;

   procedure Free is new Ada.Unchecked_Deallocation (Result, Run_Access);

   overriding procedure Finalize (Item : in out Experiment) is
   begin
      for R of Item.Data loop
         Free (R.Run);
      end loop;
   end Finalize;

   --  Checked nonnegative arithmetic; overflow is an admission rejection.
   function Mul (Left, Right : Work_Count) return Work_Count is
   begin
      if Left /= 0 and then Right > Work_Count'Last / Left then
         raise Limit_Exceeded with "minute_cost_sensitivity_overflow";
      end if;
      return Left * Right;
   end Mul;
   function Add (Left, Right : Work_Count) return Work_Count is
   begin
      if Right > Work_Count'Last - Left then
         raise Limit_Exceeded with "minute_cost_sensitivity_overflow";
      end if;
      return Left + Right;
   end Add;

   function Reserve (Item : Shape; Bounds : Limits) return Statistics is
      F : constant Work_Count := Item.Folds;
      N : constant Work_Count := Item.Candidates;
      S : constant Work_Count := Item.Scenarios;
      W : constant Work_Count := Item.Instruments;
      R : Statistics;
      procedure Check (Used, Limit : Work_Count; Name : String) is
      begin
         if Used > Limit then
            raise Limit_Exceeded with "minute_cost_sensitivity_" & Name;
         end if;
      end Check;
   begin
      if F < 1 or S < 1 or W < 1 then
         raise Limit_Exceeded with "minute_cost_sensitivity_shape";
      end if;
      Check (S, Work_Count (Bounds.Scenario_Count), "scenarios");
      Check (F, Work_Count (Bounds.Folds), "folds");
      R.Folds := Natural (F);
      R.Scenarios := Natural (S);
      R.Candidates := Mul (F, N);
      R.Lifecycles := Mul (F, S);
      R.Simulations := Mul (F, Add (N, S));
      --  Each fold's training rows are charged as max(1, N) times its releases.
      R.Training := Mul (W, Mul (Work_Count'Max (1, N), Item.Training_Releases));
      R.Warm_Up := Mul (S, Mul (W, Item.Warm_Up_Releases));
      R.Live := Mul (S, Mul (W, Item.Live_Releases));
      R.Valuations := Mul (S, Item.Live_Releases);
      R.Records := Mul (S, Add (Mul (2, Mul (W, Item.Live_Releases)), Mul (W, Mul (3, F) - 1)));
      R.Retained_Rows := Add (Add (Mul (F, N), F), Add (S, Mul (S, F)));
      Check (R.Candidates, Bounds.Candidates, "candidates");
      Check (R.Lifecycles, Bounds.Lifecycles, "lifecycles");
      Check (R.Simulations, Bounds.Simulations, "simulations");
      Check (R.Training, Bounds.Training, "training");
      Check (R.Warm_Up, Bounds.Warm_Up, "warm_up");
      Check (R.Live, Bounds.Live, "live");
      Check (R.Valuations, Bounds.Valuations, "valuations");
      Check (R.Records, Bounds.Records, "records");
      Check (R.Retained_Rows, Bounds.Retained_Rows, "retained_rows");
      return R;
   end Reserve;

   function Count (Item : Experiment) return Positive is (Positive (Item.Data.Length));
   function Baseline (Item : Experiment) return Positive is (Item.Base);
   function Folds (Item : Experiment) return Positive is (Item.Charge.Folds);
   function At_Ordinal (Item : Experiment; Ordinal : Positive) return Outcome is (Item.Data (Ordinal).Summary);
   function Schedule_ID (Item : Experiment) return O.Digest is (Item.Frozen_ID);
   function Identity (Item : Experiment) return O.Digest is (Item.ID);
   function Profile (Item : Experiment) return Statistics is (Item.Charge);
   function Factory_Calls (Item : Experiment) return Work_Count is (Item.Calls);

   procedure Visit (Item : Experiment; Ordinal : Positive; Process : not null access procedure (Run : Result)) is
   begin
      Process (Item.Data (Ordinal).Run.all);
   end Visit;

   function Extract (Run : Result) return Evidence is
      S : constant Summary := Describe (Run);
      B : P.Balances renames S.Financial.Final;
   begin
      return (B.Equity, S.Financial.Net_Profit, B.Commissions, B.Slippage, B.Buy_Notional, B.Sell_Notional,
              B.Realized, B.Unrealized, B.Basis, B.Cash,
              S.Financial.Buys, S.Financial.Sells, S.Financial.Cash_Deferrals, S.Financial.Missing_Openings,
              S.Cancelled, S.Financial.Unresolved, S.Financial.Stale_Held, S.Financial.Stale_Flat,
              S.Financial.Intentions, S.Performance);
   end Extract;

   function Wide (Value : Backtest.Money.Amount) return Exact_Change is (Exact_Change (Value));
   function Delta_Of (Left, Right : Backtest.Money.Amount) return Exact_Change is (Wide (Left) - Wide (Right));
   function Delta_Of (Left, Right : Natural) return Long_Long_Integer is
     (Long_Long_Integer (Left) - Long_Long_Integer (Right));
   function Delta_Of (Left, Right : Backtest.Performance.Metric) return Backtest.Performance.Metric is
     (if Left.Available and Right.Available then (True, Left.Value - Right.Value) else (Available => False));
   function Exact (Value : Perf.Ratio) return Backtest.Performance.Metric is (True, Value);

   function Compare (X, Y : Evidence) return Difference is
      L : Perf.Summary renames X.Performance;
      R : Perf.Summary renames Y.Performance;
   begin
      return (Delta_Of (X.Final_Equity, Y.Final_Equity), Delta_Of (X.Net_Profit, Y.Net_Profit),
              Delta_Of (X.Commissions, Y.Commissions), Delta_Of (X.Slippage, Y.Slippage),
              Delta_Of (X.Buy_Notional, Y.Buy_Notional), Delta_Of (X.Sell_Notional, Y.Sell_Notional),
              Delta_Of (X.Realized, Y.Realized), Delta_Of (X.Unrealized, Y.Unrealized),
              Delta_Of (X.Basis, Y.Basis), Delta_Of (X.Cash, Y.Cash),
              Delta_Of (X.Buys, Y.Buys), Delta_Of (X.Sells, Y.Sells),
              Delta_Of (X.Cash_Deferrals, Y.Cash_Deferrals), Delta_Of (X.Missing_Openings, Y.Missing_Openings),
              Delta_Of (X.Cancellations, Y.Cancellations), Delta_Of (X.Unresolved, Y.Unresolved),
              Delta_Of (X.Stale_Held, Y.Stale_Held), Delta_Of (X.Stale_Flat, Y.Stale_Flat),
              Delta_Of (X.Intentions, Y.Intentions),
              Delta_Of (Exact (L.Releases.Total_Return), Exact (R.Releases.Total_Return)),
              Delta_Of (L.CAGR, R.CAGR),
              Delta_Of (Exact (L.Releases.Maximum_Drawdown.Magnitude), Exact (R.Releases.Maximum_Drawdown.Magnitude)),
              Delta_Of (Exact (L.Sessions.Maximum_Drawdown.Magnitude), Exact (R.Sessions.Maximum_Drawdown.Magnitude)),
              Delta_Of (L.Releases.Sharpe, R.Releases.Sharpe), Delta_Of (L.Sessions.Sharpe, R.Sessions.Sharpe),
              Delta_Of (L.Annualized_Volatility, R.Annualized_Volatility),
              Delta_Of (L.Annualized_Sharpe, R.Annualized_Sharpe),
              Delta_Of (L.Releases.Undefined, R.Releases.Undefined),
              Delta_Of (L.Sessions.Undefined, R.Sessions.Undefined),
              Delta_Of (L.Releases.Stale_Valuations, R.Releases.Stale_Valuations));
   end Compare;

   function Unresolved_At (Run : Result; Fold : Positive) return Natural is
      Total : Natural := 0;
   begin
      for X of Run.Data (Fold).Outgoing loop
         if X.Holding.Unresolved.Present then
            Total := Total + 1;
         end if;
      end loop;
      return Total;
   end Unresolved_At;

   function Finance_Of (Run : Result; Fold : Positive) return Fold_Finance is
      L : Lifecycle renames Run.Data (Fold);
   begin
      return (L.Opening, L.Closing, L.Changes, L.Cancelled, Unresolved_At (Run, Fold), L.Period_Return);
   end Finance_Of;

   function Compare_Fold (Item : Experiment; Scenario, Fold : Positive) return Fold_Comparison is
      Run : Result renames Item.Data (Scenario).Run.all;
      Base : Result renames Item.Data (Item.Base).Run.all;
      Pick : Selection renames Base.Frozen.Data (Fold);
      X : constant Fold_Finance := Finance_Of (Run, Fold);
      Y : constant Fold_Finance := Finance_Of (Base, Fold);
   begin
      return (Scenario, Fold, Pick.Winner.Ordinal, Pick.Winner.Parameter_ID, Pick.Winner.Configuration_ID,
              Pick.Training_ID, Pick.Selection_ID, X, Y,
              Delta_Of (X.Changes.Net_Profit, Y.Changes.Net_Profit),
              Delta_Of (X.Changes.Commissions, Y.Changes.Commissions),
              Delta_Of (X.Changes.Slippage, Y.Changes.Slippage),
              Delta_Of (X.Changes.Buy_Notional, Y.Changes.Buy_Notional),
              Delta_Of (X.Changes.Sell_Notional, Y.Changes.Sell_Notional),
              Delta_Of (X.Changes.Buys, Y.Changes.Buys), Delta_Of (X.Changes.Sells, Y.Changes.Sells),
              Delta_Of (X.Changes.Cash_Deferrals, Y.Changes.Cash_Deferrals),
              Delta_Of (X.Changes.Missing_Openings, Y.Changes.Missing_Openings),
              Delta_Of (X.Cancelled, Y.Cancelled),
              Delta_Of (X.Period_Return, Y.Period_Return));
   end Compare_Fold;

   function Training_Bytes (Run : Result) return Long_Long_Integer is
      Total : Long_Long_Integer := 0;
   begin
      for S of Run.Frozen.Data loop
         Total := Total + S'Size / 8 + A.Retained_Bytes (S.Ranking);
      end loop;
      return Total;
   end Training_Bytes;

   function Financial_Bytes (Run : Result) return Long_Long_Integer is
      Total : Long_Long_Integer := P.Retained_Bytes (Run.Ledger.all);
   begin
      for L of Run.Data loop
         Total := Total + L'Size / 8 +
           Long_Long_Integer (L.Incoming.Length + L.Outgoing.Length) * State'Object_Size / 8;
      end loop;
      return Total;
   end Financial_Bytes;

   --  Factory invocations may overlap only during parallel baseline training.
   protected type Counter is
      procedure Add;
      function Value return Work_Count;
   private
      Total : Work_Count := 0;
   end Counter;
   protected body Counter is
      procedure Add is
      begin
         Total := Total + 1;
      end Add;
      function Value return Work_Count is (Total);
   end Counter;

   function Scenario_Digest
     (Base, Run : Result; Frozen : O.Digest; Definition : Scenarios.Scenario; Effective : P.Configuration;
      Rate : Perf.Frequency) return O.Digest
   is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-validation-minute-cost-scenario-v1");
      Frame (Hash, Identity (Base));
      Frame (Hash, Frozen);
      Frame (Hash, Scenarios.Identity (Definition));
      Frame (Hash, Backtest.Money.Image (Effective.Starting_Capital));
      Frame (Hash, Effective.Ceiling'Image);
      Frame (Hash, Backtest.Money.Image (Effective.Commission.Fixed));
      Frame (Hash, Effective.Commission.Rate'Image);
      Frame (Hash, Effective.Slippage'Image);
      Frame (Hash, Effective.Model'Image);
      Frame (Hash, Rate'Image);
      Frame (Hash, Run.Frozen.Replay_ID);
      Frame (Hash, Trace_ID (Run));
      Frame (Hash, Identity (Run));
      return H.Digest (Hash);
   end Scenario_Digest;

   function Execute
     (Input : M.Snapshot; Split : Windows.Configuration; Values : Sweep.Axes; Settings : P.Configuration;
      Rate : Perf.Frequency; Rules : A.Filters; By : A.Objectives; Costs : Scenarios.Scenario_Set;
      Bounds : Limits; Policy : O.Execution_Policy; Measure : Boolean;
      Train : not null access function
        (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment;
      Fixed : access function (Item : Sweep.Parameters; Finance : P.Configuration)
        return Strategies.Intraday.Strategy'Class;
      Aware : access function (Item : Sweep.Parameters; Finance : P.Configuration)
        return P.Account_Strategy'Class;
      Calls : not null access Counter) return Experiment
   is
      Started : constant Time := (if Measure then Clock else Time_First);
      S : constant Positive := Scenarios.Count (Costs);
      Base : constant Positive := Scenarios.Baseline_Of (Costs);
      Empty : A.Summary_Set;
      Checked : constant A.Selection := A.Rank (A.Evaluate (Empty, Rules), By);
      pragma Unreferenced (Checked);
      Plan : constant Windows.Plan := Windows.Generate (Input, Split, Bounds.Folds);
      N : constant Natural := Sweep.Candidate_Count (Values);
      W : constant Positive := M.Series_Count (Input);
      Effective : array (1 .. S) of P.Configuration;
      function Configure return Boolean is
      begin
         for I in Effective'Range loop
            Effective (I) := Scenarios.Apply (Costs, I, Settings);
            P.Check_Configuration (Input, Effective (I));
         end loop;
         return True;
      end Configure;
      Configured : constant Boolean := Configure;
      pragma Unreferenced (Configured);
      --  Cumulative fields are checked below in wide arithmetic; the parent
      --  admission still checks adjacency, per-fold ceilings and pool capacity.
      Cap : constant Ceilings :=
        (Folds => Bounds.Folds, Per_Fold => Bounds.Per_Fold, others => Natural'Last);
      One : constant Ceilings := Admit (Input, Split, Plan, Cap, Effective (Base), N, Policy);
      Width : constant Work_Count := Work_Count (W);
      Reserved : constant Statistics := Reserve
        ((Plan'Length, Work_Count (N), Work_Count (S), Width,
          Work_Count (One.Training) / (Width * Work_Count (Natural'Max (1, N))),
          Work_Count (One.Warm_Up) / Width, Work_Count (One.Valuations)), Bounds);
      Admitted : constant Duration := (if Measure then To_Duration (Clock - Started) else 0.0);
   begin
      if S > Bounds.Scenario_Count then
         raise Limit_Exceeded with "minute_cost_sensitivity_scenarios";
      end if;
      return Item : Experiment do
         Item.Base := Base;
         Item.Charge := Reserved;
         Item.Charge.Per_Fold := One.Per_Fold;
         Item.Charge.Admission_Seconds := Admitted;
         Item.Data.Set_Length (Ada.Containers.Count_Type (S));
         declare
            Active : Positive := Base;
            type Step is (Baseline_Run, Stress_Run, Evidence_Run);
            Phase : Step := Baseline_Run;
            Hash : H.Context := H.Initial_Context;
            function Label return String is
              ("scenario=" & Trim (Active'Image) & " phase=" &
               (case Phase is when Baseline_Run => "baseline", when Stress_Run => "stress",
                  when Evidence_Run => "evidence"));
         begin
            --  The baseline executes first, whatever its output ordinal.
            Item.Data (Base).Run := new Result'(Run
              (Input, Split, Values, Effective (Base), Rate, Rules, By, Cap, Policy, Train, Fixed, Aware,
               Measure => Measure));
            declare
               Original : Result renames Item.Data (Base).Run.all;
            begin
               Item.Frozen_ID := Schedule_Digest (Original);
               Item.Charge.Training_Seconds := Original.Training_Time;
               Item.Charge.Baseline_Seconds := Original.Total_Time - Original.Training_Time;
               Item.Charge.Training_Bytes := Training_Bytes (Original);
               Phase := Stress_Run;
               for I in 1 .. S loop
                  Active := I;
                  if I /= Base then
                     Item.Data (I).Run := new Result'(Run
                       (Input, Split, Values, Effective (I), Rate, Rules, By, Cap, Policy, null, Fixed, Aware,
                        Original.Frozen, Measure));
                     Item.Charge.Stress_Seconds := Item.Charge.Stress_Seconds + Item.Data (I).Run.Total_Time;
                  end if;
               end loop;
               Phase := Evidence_Run;
               Active := Base;
               declare
                  Reference : constant Evidence := Extract (Original);
                  --  Sums of per-result Workload, reconciled with the reservation.
                  Sum : Statistics;
                  Result_Rows, Evaluations : Work_Count := 0;
               begin
                  Frame (Hash, "market-validation-minute-cost-sensitivity-v1");
                  Frame (Hash, Identity (Original));
                  Frame (Hash, Item.Frozen_ID);
                  Frame (Hash, Scenarios.Identity (Costs));
                  Frame (Hash, S'Image);
                  Frame (Hash, Base'Image);
                  for I in 1 .. S loop
                     Active := I;
                     declare
                        Run_I : Result renames Item.Data (I).Run.all;
                        Definition : constant Scenarios.Scenario := Scenarios.At_Ordinal (Costs, I);
                        Observed : constant Evidence := Extract (Run_I);
                     begin
                        if Run_I.Frozen /= Original.Frozen or Count (Run_I) /= Plan'Length then
                           raise Backtest.Execution_Failure with "unshared_schedule";
                        end if;
                        Item.Data (I).Summary :=
                          (Definition, Effective (I), I = Base, Observed, Compare (Observed, Reference),
                           Trace_ID (Run_I), Identity (Run_I),
                           Scenario_Digest (Original, Run_I, Item.Frozen_ID, Definition, Effective (I), Rate));
                        Item.Charge.Financial_Bytes := Item.Charge.Financial_Bytes + Financial_Bytes (Run_I);
                        Frame (Hash, Item.Data (I).Summary.ID);
                        declare
                           U : constant Ceilings := Run_I.Charge;
                        begin
                           if (I /= Base and then (U.Candidates /= 0 or U.Training /= 0)) or else
                             U.Folds /= Plan'Length
                           then
                              raise Backtest.Execution_Failure with "unreconciled_workload";
                           end if;
                           Sum.Lifecycles := Sum.Lifecycles + Work_Count (U.Folds);
                           Sum.Candidates := Sum.Candidates + Work_Count (U.Candidates);
                           Sum.Training := Sum.Training + Work_Count (U.Training);
                           Sum.Warm_Up := Sum.Warm_Up + Work_Count (U.Warm_Up);
                           Sum.Live := Sum.Live + Work_Count (U.Live);
                           Sum.Valuations := Sum.Valuations + Work_Count (U.Valuations);
                           Sum.Records := Sum.Records + Work_Count (U.Records);
                           Result_Rows := Result_Rows + Work_Count (U.Retained_Rows);
                           Evaluations := Evaluations + Work_Count (U.Evaluations);
                        end;
                     end;
                  end loop;
                  --  Each completed result reports only its own work: the
                  --  baseline F N ranking rows plus F lifecycle rows, each stress
                  --  result F lifecycle rows. The aggregate adds F shared winner
                  --  records and S scenario rows: Retained_Rows = results + F + S.
                  Active := Base;
                  if Sum.Lifecycles /= Reserved.Lifecycles or Sum.Candidates /= Reserved.Candidates or
                    Sum.Training /= Reserved.Training or Sum.Warm_Up /= Reserved.Warm_Up or
                    Sum.Live /= Reserved.Live or Sum.Valuations /= Reserved.Valuations or
                    Sum.Records /= Reserved.Records or Evaluations /= Reserved.Simulations or
                    Result_Rows + Work_Count (Plan'Length) + Work_Count (S) /= Reserved.Retained_Rows
                  then
                     raise Backtest.Execution_Failure with "unreconciled_workload";
                  end if;
               end;
            end;
            Item.ID := H.Digest (Hash);
            Item.Calls := Calls.Value;
            if Measure then
               Item.Charge.Evidence_Seconds := To_Duration (Clock - Started) - Admitted -
                 Item.Charge.Training_Seconds - Item.Charge.Baseline_Seconds - Item.Charge.Stress_Seconds;
            end if;
         exception
            when Selection_Failure =>
               --  Only the baseline trains; its Prepare alone raises this intentionally.
               if Phase = Baseline_Run then
                  raise;
               end if;
               raise Scenario_Failure with Label & " cause=SELECTION_FAILURE";
            when Fault : Backtest.Execution_Failure =>
               --  Framework messages only: user failures were sanitized to fold and stage.
               raise Scenario_Failure with Label & " " & Ada.Exceptions.Exception_Message (Fault);
            when Fault : others =>
               raise Scenario_Failure with Label & " cause=" & Ada.Exceptions.Exception_Name (Fault);
         end;
      end return;
   end Execute;

   function Run_Fixed
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Costs : Scenarios.Scenario_Set;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Strategies.Intraday.Strategy'Class;
      Bounds : Limits := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Experiment
   is
      --  Capture every caller-owned input before any callback can run.
      Finance : constant P.Configuration := Settings;
      Version : constant Sweep.Provenance := Source;
      Policy : constant O.Execution_Policy := Execution;
      Set : constant Scenarios.Scenario_Set := Costs;
      Ceiling : constant Limits := Bounds;
      Training_Finance : constant P.Configuration := Scenarios.Apply (Set, Scenarios.Baseline_Of (Set), Finance);
      Calls : aliased Counter;
      function Counted (Item : Sweep.Parameters; Finance : P.Configuration) return Strategies.Intraday.Strategy'Class is
      begin
         Calls.Add;
         return Create (Item, Finance);
      end Counted;
      function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Fixed (Values, Version, Cap, Data, Training_Finance, Rate, Counted'Access, Policy));
   begin
      return Execute (Input, Split, Values, Finance, Rate, Rules, By, Set, Ceiling, Policy, Measure,
                      Train'Access, Counted'Access, null, Calls'Access);
   end Run_Fixed;

   function Run_Account
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Costs : Scenarios.Scenario_Set;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Bounds : Limits := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Experiment
   is
      Finance : constant P.Configuration := Settings;
      Version : constant Sweep.Provenance := Source;
      Policy : constant O.Execution_Policy := Execution;
      Set : constant Scenarios.Scenario_Set := Costs;
      Ceiling : constant Limits := Bounds;
      Training_Finance : constant P.Configuration := Scenarios.Apply (Set, Scenarios.Baseline_Of (Set), Finance);
      Calls : aliased Counter;
      function Counted (Item : Sweep.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class is
      begin
         Calls.Add;
         return Create (Item, Finance);
      end Counted;
      function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Account (Values, Version, Cap, Data, Training_Finance, Rate, Counted'Access, Policy));
   begin
      return Execute (Input, Split, Values, Finance, Rate, Rules, By, Set, Ceiling, Policy, Measure,
                      Train'Access, null, Counted'Access, Calls'Access);
   end Run_Account;
end Market.Validation.Intraday.Holdouts.Continuous.Sensitivity;
