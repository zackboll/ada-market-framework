--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Validation.Intraday.Windows;
with Market.Backtest.Performance;
with Market.Replay.Intraday;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Strategies.Intraday;

generic
package Market.Validation.Intraday.Holdouts.Walk_Forward is
   --  Sequential independent folds. Borrow results serially; only the
   --  training sweep can dispatch workers. Failures abort the whole run.

   --  Inclusive cumulative ceilings independent of per-fold Budget.
   type Ceilings is record
      --  Maximum scheduled folds, including unevaluable folds.
      Folds : Natural := 1_024;
      --  Raw training candidates plus one reserved test per fold.
      Evaluations : Natural := 262_208;
      --  Ranking rows plus one report per scheduled fold.
      Retained_Rows : Natural := 262_208;
      --  Series times scheduled releases including missing and warm-up.
      Slot_Releases : Natural := 268_435_456;
      --  Independent ceiling for each holdout including its reserved test.
      Per_Fold : Budget := (others => <>);
   end record;

   --  Owned detached rankings and summaries, no portfolios or replay.
   type Result is limited private;

   --  Read the scheduled fold count.
   --  @param Item Completed run.
   --  @return Number of scheduled folds.
   function Count (Item : Result) return Natural;

   --  Read the reserved workload.
   --  @param Item Completed run.
   --  @return Cumulative scheduled series-slot charge including reservations.
   function Workload (Item : Result) return Natural;

   --  Read the complete run digest.
   --  @param Item Completed run.
   --  @return Versioned digest of source, plan and ordered fold identities.
   function Identity (Item : Result) return Optimization.Digest;

   --  Read original coordinates by index.
   --  @param Item Completed run.
   --  @param Ordinal One-based chronological fold index.
   --  @return Original release coordinates without copying a ranking.
   --  @exception Constraint_Error Ordinal exceeds Count.
   function Geometry (Item : Result; Ordinal : Positive) return Windows.Fold;

   --  Borrow evidence synchronously without copying the ranking.
   --  @param Item Completed run.
   --  @param Ordinal One-based chronological fold index.
   --  @param Process Reads one report; Validation_ID is the local fold digest.
   --  @exception Constraint_Error Ordinal exceeds Count.
   procedure Visit (Item : Result; Ordinal : Positive;
                    Process : not null access procedure (Evidence : Report));

   --  Train fixed strategies, then replay the winner once per fold.
   --  Sweep, analysis, factory, strategy and settlement exceptions propagate without a report.
   --  @param Input Immutable source borrowed until all workers join.
   --  @param Split Session geometry passed to Windows.Generate.
   --  @param Values Typed training axes, stable throughout the call.
   --  @param Source Strategy version and admission provenance.
   --  @param Settings Initial capital and execution terms for every run.
   --  @param Rate Trading sessions per year for performance.
   --  @param Rules Inclusive training filters only.
   --  @param By Ordered training objectives with ordinal tie-break.
   --  @param Create Fresh strategy factory from frozen Item and Finance.
   --  @param Limits Cumulative raw work ceilings.
   --  @param Execution Sequential or capacity-bounded training policy.
   --  @return Owned evidence, including explicit absence on empty ranking.
   --  @exception Invalid_Plan Invalid split.
   --  @exception Limit_Exceeded Insufficient cumulative or per-fold budget.
   --  @exception Invalid_Execution_Policy Parallel capacity cannot admit
   --  one training simulation of a nonempty raw grid.
   function Run_Fixed
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Strategies.Intraday.Strategy'Class;
      Limits : Ceilings := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Result;

   --  Train account strategies, then replay the winner once per fold.
   --  Sweep, analysis, factory, strategy and settlement exceptions propagate without a report.
   --  @param Input Immutable source borrowed until all workers join.
   --  @param Split Session geometry passed to Windows.Generate.
   --  @param Values Typed training axes, stable throughout the call.
   --  @param Source Strategy version and admission provenance.
   --  @param Settings Initial capital and execution terms for every run.
   --  @param Rate Trading sessions per year for performance.
   --  @param Rules Inclusive training filters only.
   --  @param By Ordered training objectives with ordinal tie-break.
   --  @param Create Fresh strategy factory from frozen Item and Finance.
   --  @param Limits Cumulative raw work ceilings.
   --  @param Execution Sequential or capacity-bounded training policy.
   --  @return Owned evidence, including explicit absence on empty ranking.
   --  @exception Invalid_Plan Invalid split.
   --  @exception Limit_Exceeded Insufficient cumulative or per-fold budget.
   --  @exception Invalid_Execution_Policy Parallel capacity cannot admit
   --  one training simulation of a nonempty raw grid.
   function Run_Account
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Limits : Ceilings := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Result;

   --  Count of selected configurations sharing one canonical parameter ID.
   type Frequency is record
      --  Same parameter identity used by the training sweep, not a rank.
      Parameter_ID : Optimization.Digest;
      --  Number of completed tests using this exact parameter identity.
      Folds : Positive;
   end record;

   --  Frequencies in ascending ASCII parameter ID order, indexed from one.
   type Frequencies is array (Positive range <>) of Frequency;

   --  Owned aggregate statistics. All ratios are approximate fractions, not percentages.
   --  @field Distinct Number of different parameter identities selected.
   type Summary (Distinct : Natural) is record
      --  All planned folds in the completed validation, including no-winner folds.
      Scheduled : Natural;
      --  Folds with a successfully completed test.
      Evaluated : Natural;
      --  Folds without an eligible training winner.
      Unevaluable : Natural;
      --  Tests whose exact net profit is strictly positive.
      Profitable : Natural;
      --  Profitable / Evaluated, absent if Evaluated is zero.
      Profitable_Fraction : Backtest.Performance.Metric;
      --  Denominator for profitable fraction (the evaluated count).
      Profit_Coverage : Natural;
      --  Number of test returns used for mean, median, best and worst.
      Return_Coverage : Natural;
      --  Equally weighted arithmetic mean of test returns, absent if no returns.
      Mean_Return : Backtest.Performance.Metric;
      --  Middle sorted return, or mean of the middle two, absent if no returns.
      Median_Return : Backtest.Performance.Metric;
      --  Maximum test total return, absent if no tests.
      Best_Return : Backtest.Performance.Metric;
      --  Minimum test total return, absent if no tests.
      Worst_Return : Backtest.Performance.Metric;
      --  Number of folds contributing both a training and a testing return.
      Degradation_Coverage : Natural;
      --  Mean of (selected training return minus test return) across paired
      --  folds. Positive denotes deterioration; not adjusted for window length.
      Mean_Degradation : Backtest.Performance.Metric;
      --  Number of test maximum drawdowns inspected.
      Drawdown_Coverage : Natural;
      --  Largest individual testing drawdown magnitude; absent if no tests.
      Worst_Release_Drawdown : Backtest.Performance.Metric;
      --  Largest test session-clock drawdown, absent without tests.
      Worst_Session_Drawdown : Backtest.Performance.Metric;
      --  Adjacent scheduled pairs where both folds have a completed test.
      Comparable_Pairs : Natural;
      --  Comparable pairs with different parameter identities. Never skips gaps.
      Parameter_Changes : Natural;
      --  Counts of selected parameter identities over Evaluated folds only.
      Selections : Frequencies (1 .. Distinct);
   end record;

   --  Describe completed held-out runs without a simulation or callback.
   --  Aggregate work is O(F log F) and additional aggregate space is O(F).
   --  @param Item Completed validation; serialize calls borrowing it.
   --  @return Independent summary with explicit coverage and absent empty aggregates.
   function Describe (Item : Result) return Summary;
private
   --  First includes training history; Evidence owns the detached ranking.
   type Entry_Data is record
      First : Positive;
      Evidence : Report;
   end record;
   --  Heap-backed chronological report store.
   package Rows is new Ada.Containers.Vectors (Positive, Entry_Data);
   --  Data owns the reports; Charge counts slots; ID binds their order.
   type Result is limited record
      Data : Rows.Vector;
      Charge : Natural := 0;
      ID : Optimization.Digest;
   end record;
end Market.Validation.Intraday.Holdouts.Walk_Forward;
