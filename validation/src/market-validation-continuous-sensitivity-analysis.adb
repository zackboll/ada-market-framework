--  SPDX-License-Identifier: Apache-2.0

with GNAT.SHA256;
with Market.Collection;
with Market.Validation.Training;

package body Market.Validation.Continuous.Sensitivity.Analysis is
   package P renames Backtest.Portfolios;
   package F renames Backtest.Performance;
   package R renames F.Relative;
   package Stats renames Validation.Statistics;
   subtype Exact is Validation.Sensitivity.Exact_Change;
   use type Exact, F.Ratio, Backtest.Money.Amount, Backtest.Session_Timing;

   function Summaries (Item : Experiment) return Scenario_Rows.Outcomes is
      Base : Result renames Item.Data (Item.Base).Run.all;
      Openings : Backtest.Execution_Schedule (1 .. P.Release_Count (Base.Ledger.all, Replay.Evaluation));
      Opening_ID : Optimization.Digest;
      function Make_Row (I : Positive) return Scenario_Rows.Outcome is
         Row : Outcome renames Item.Data (I).Summary;
         Run : Result renames Item.Data (I).Run.all;
         Ledger : P.Result renames Run.Ledger.all;
      begin
         return (State => Scenario_Rows.Evaluated, Scenario => I, Fold => 0, Definition => Row.Definition,
                 Settings => Row.Settings, Replay_ID => P.Replay_Digest (Ledger), Opening_ID => Opening_ID,
                 Identity => Row.ID, Parameter_ID => Item.Frozen_ID, Starting_Equity => Row.Settings.Starting_Capital,
                 Report => Row.Report, Trace => Row.Trace, Versus_Baseline => Row.Change.Financial);
      end Make_Row;
   begin
      for J in Openings'Range loop
         Openings (J) := P.Session_At (Base.Ledger.all, J).Opening;
      end loop;
      Opening_ID := Sweep.Schedule_Digest (Openings);
      return [for I in 1 .. Count (Item) => Make_Row (I)];
   end Summaries;

   function Describe (Item : Experiment) return Description is
      Worst : F.Ratio := 0.0;
   begin
      for Row of Item.Data loop
         Worst := F.Ratio'Max (Worst, -Row.Summary.Change.Financial.Total_Return);
      end loop;
      return (Robustness.Describe (Summaries (Item)), Worst);
   end Describe;

   function Compare_Fold (Item : Experiment; Scenario, Fold : Positive) return Fold_Comparison is
      Run : Result renames Item.Data (Scenario).Run.all;
      Base : Result renames Item.Data (Item.Base).Run.all;
      Pick : Selection renames Run.Frozen.Data (Fold);
      First_Source : constant Positive := Run.Frozen.Data (1).Window.Testing.First.Sequence;
      First : constant Positive := Pick.Window.Testing.First.Sequence - First_Source + 1;
      Last : constant Positive := Pick.Window.Testing.Last.Sequence - First_Source + 1;

      function Read (Subject : Result) return Fold_Finance is
         D : Evaluation_Fold renames Subject.Data (Fold);
         Before : P.Balances renames D.Entry_State.Account;
         After : P.Balances renames D.Exit_State.Account;
         Stale : Natural := 0;
      begin
         for I in First .. Last loop
            Stale := Stale + Boolean'Pos (P.Valuation_At (Subject.Ledger.all, I).Stale_Holdings /= 0);
         end loop;
         return (D.Slots, D.Entry_State, D.Exit_State, After.Equity - Before.Equity,
                 After.Commissions - Before.Commissions, After.Slippage - Before.Slippage,
                 F.Period_Return (Before.Equity, After.Equity), D.Executions, Stale);
      end Read;

      Observed : constant Fold_Finance := Read (Run);
      Reference : constant Fold_Finance := Read (Base);
   begin
      return (Observed.Slots, Pick.Winner.Parameter_ID, Pick.Winner.Ordinal, Observed, Reference,
              Exact (Observed.Profit) - Exact (Reference.Profit), Exact (Observed.Commissions) - Exact (Reference.Commissions),
              Exact (Observed.Slippage) - Exact (Reference.Slippage),
              (if Observed.Period_Return.Available and Reference.Period_Return.Available
               then (True, Observed.Period_Return.Value - Reference.Period_Return.Value) else (Available => False)));
   end Compare_Fold;

   --  Keep the two arrays in the scope of a single consumer, so statistical
   --  capture need not allocate and discard a full relative analytics result.
   generic
      type Product (<>) is private;
      with function Process
        (Observed, Reference : F.Observations; Funding : Backtest.Money.Amount;
         At_Time : Collection.Timestamp; Periods : F.Periods_Per_Year) return Product;
   function With_Pair (Item : Experiment; Scenario : Positive; Max_Rows : Natural) return Product;

   function With_Pair (Item : Experiment; Scenario : Positive; Max_Rows : Natural) return Product is
      Ledger : P.Result renames Item.Data (Scenario).Run.Ledger.all;
      Base : P.Result renames Item.Data (Item.Base).Run.Ledger.all;
      N : constant Natural := P.Release_Count (Ledger, Replay.Evaluation);
      Active : constant P.Configuration := P.Settings_Of (Ledger);
      Reference : constant P.Configuration := P.Settings_Of (Base);
      use type F.Periods_Per_Year;

      function Read (Value : P.Valuation) return F.Observation is
        (Value.Day, Value.At_Time, Value.Account.Equity, Value.Stale_Holdings /= 0);
   begin
      if N > Max_Rows then
         raise Limit_Exceeded with "continuous_cost_alignment_rows";
      elsif N /= P.Release_Count (Base, Replay.Evaluation) or else Active.Starting_Capital /= Reference.Starting_Capital
        or else Active.Periods /= Reference.Periods
      then
         raise R.Incompatible_Series with "continuous_cost_count_funding_or_periods";
      end if;
      declare
         X, Y : F.Observations (1 .. N);
      begin
         for I in 1 .. N loop
            if P.Session_At (Ledger, I) /= P.Session_At (Base, I) then
               raise R.Incompatible_Series with "continuous_cost_schedule";
            end if;
            X (I) := Read (P.Valuation_At (Ledger, I));
            Y (I) := Read (P.Valuation_At (Base, I));
         end loop;
         return Process (X, Y, Active.Starting_Capital, P.Session_At (Ledger, 1).Opening.Opens_At, Active.Periods);
      end;
   end With_Pair;

   function Align (Item : Experiment; Scenario : Positive; Max_Rows : Natural) return R.Result is
      function Analyze
        (Observed, Reference : F.Observations; Funding : Backtest.Money.Amount;
         At_Time : Collection.Timestamp; Periods : F.Periods_Per_Year) return R.Result is
        (R.Analyze (Funding, Funding, At_Time, Observed, Reference, Periods, Periods));
      function Build is new With_Pair (R.Result, Analyze);
   begin
      return Build (Item, Scenario, Max_Rows);
   end Align;

   function Equity_Change (Pair : R.Pair) return Exact is (Exact (Pair.Strategy_Equity) - Exact (Pair.Benchmark_Equity));
   function Excess_Return (Pair : R.Pair) return F.Ratio is (Pair.Strategy_Wealth - Pair.Benchmark_Wealth);

   function Benchmark
     (Item : Experiment; Scenario : Positive; Input : not null access constant Replay.Snapshot;
      Openings : Backtest.Execution_Schedule; Choice : Backtest.Benchmarks.Definition;
      Limits : Backtest.Benchmarks.Budget; Remaining : in out Validation.Sensitivity.Work_Count)
      return Backtest.Benchmarks.Result
   is
      Ledger : P.Result renames Item.Data (Scenario).Run.Ledger.all;
      Work : constant Long_Long_Integer := Long_Long_Integer (Replay.Series_Count (Input.all)) *
        Long_Long_Integer (Replay.Release_Count (Input.all));
   begin
      if Work > Remaining then
         raise Limit_Exceeded with "continuous_cost_passive_work_limit";
      end if;
      return Output : constant Backtest.Benchmarks.Result :=
        Backtest.Benchmarks.Compare (Ledger, Input, Openings, Choice, P.Settings_Of (Ledger), Limits)
      do
         --  Scalar in-out parameters are copied back only on normal return.
         Remaining := Remaining - Work;
      end return;
   end Benchmark;

   function Capture (Item : Experiment; Scenario : Positive; Policy : Stats.Stale_Policy;
                     Max_Rows : Natural) return Stats.Source is
     (Stats.Capture (Item.Data (Scenario).Run.Ledger.all, Policy, Max_Rows, Item.Data (Scenario).Summary.ID));

   function Capture_Cost_Relative
     (Item : Experiment; Scenario : Positive; Policy : Stats.Stale_Policy; Max_Rows : Natural) return Stats.Source
   is
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      function Capture_Pair
        (Observed, Reference : F.Observations; Funding : Backtest.Money.Amount;
         At_Time : Collection.Timestamp; Periods : F.Periods_Per_Year) return Stats.Source is
        (Stats.Capture_Paired (Funding, Funding, At_Time, Observed, Reference, Periods, Periods, Policy, Max_Rows,
                               GNAT.SHA256.Digest (Hash)));
      function Build is new With_Pair (Stats.Source, Capture_Pair);
   begin
      Training.Frame (Hash, "market-continuous-cost-relative-bootstrap-source-v1");
      Training.Frame (Hash, At_Ordinal (Item, Scenario).ID);
      Training.Frame (Hash, At_Ordinal (Item, Item.Base).ID);
      return Build (Item, Scenario, Max_Rows);
   end Capture_Cost_Relative;
end Market.Validation.Continuous.Sensitivity.Analysis;