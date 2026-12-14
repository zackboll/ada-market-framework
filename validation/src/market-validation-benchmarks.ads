--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Holders;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Optimization;
with Market.Replay;
with Market.Validation.Continuous;

generic
   --  Continuous validation instance whose completed ledger will be borrowed.
   with package Completed is new Market.Validation.Continuous (<>);
package Market.Validation.Benchmarks is
   --  Compare one continuously funded passive simulation to a completed
   --  continuous validation. Folds are views of the same two ledgers, not
   --  independent benchmarks or new active evaluations.
   --  @formal Completed Instantiated continuous validation API.

   --  Comparison across one held-out fold, using actual carried entry balances.
   type Fold_Report is record
      --  One-based first held-out ordinal in the complete paired curve.
      First : Positive;
      --  Inclusive last held-out ordinal in the complete paired curve.
      Last : Positive;
      --  Training-selected parameter identity, not a display label.
      Parameter_ID : Optimization.Digest;
      --  Original strategy funding or the preceding strategy exit equity.
      Strategy_Entry : Backtest.Money.Amount;
      --  Original benchmark funding or the preceding benchmark exit equity.
      Benchmark_Entry : Backtest.Money.Amount;
      --  Final strategy equity in this fold.
      Strategy_Exit : Backtest.Money.Amount;
      --  Final passive equity in this fold.
      Benchmark_Exit : Backtest.Money.Amount;
      --  Exact strategy exit less entry, in USD quanta.
      Strategy_Change : Backtest.Money.Amount;
      --  Exact benchmark exit less entry, in USD quanta.
      Benchmark_Change : Backtest.Money.Amount;
      --  Strategy change divided by entry, absent at zero entry equity.
      Strategy_Return : Backtest.Performance.Metric;
      --  Benchmark change divided by entry, absent at zero entry equity.
      Benchmark_Return : Backtest.Performance.Metric;
      --  Arithmetic difference of fold returns, absent unless both are defined.
      Excess_Return : Backtest.Performance.Metric;
      --  Exact incremental strategy fees in USD quanta.
      Strategy_Commissions : Backtest.Money.Amount;
      --  Exact incremental benchmark fees in USD quanta.
      Benchmark_Commissions : Backtest.Money.Amount;
      --  Exact incremental strategy slippage in USD quanta.
      Strategy_Slippage : Backtest.Money.Amount;
      --  Exact incremental benchmark slippage in USD quanta.
      Benchmark_Slippage : Backtest.Money.Amount;
      --  Actual buy and sell fills in the fold on the strategy ledger.
      Strategy_Fills : Natural;
      --  Actual buy and sell fills in the fold on the benchmark ledger.
      Benchmark_Fills : Natural;
      --  Outstanding active targets retired just before the fold.
      Strategy_Cancellations : Natural;
      --  Strategy evaluations in the fold using at least one retained mark.
      Strategy_Stale : Natural;
      --  Benchmark evaluations in the fold using at least one retained mark.
      Benchmark_Stale : Natural;
   end record;

   --  Copyable owned comparison and fold reports; retains neither input.
   --  Serialize access to each copy.
   type Result (<>) is private;

   --  Compare the completed continuous ledger with one passive replay using
   --  the same held-out sessions. Work is linear in ledger capture and passive
   --  event counts, plus one transient continuous fold report at a time.
   --  @param Strategy Successful completed continuous validation.
   --  @param Input Admitted passive replay with identical evaluation period.
   --  @param Schedule Modeled opening for every release in Input, in order.
   --  @param Choice Explicit cash or buy-and-hold definition.
   --  @param Settings Passive funding and execution configuration; must match
   --  the active run except for the ceiling.
   --  @param Limits Portfolio comparison admission limits. Rows covers the sum
   --  of paired observations and retained fold reports, at most Max_Sessions.
   --  @return Independent, owned whole-run comparison and fold projections.
   --  @exception Limit_Exceeded (Market.Backtest.Benchmarks) Row or work limit.
   --  @exception Incompatible_Portfolios (Market.Backtest.Benchmarks) Settings or times differ.
   --  @exception Invalid_Definition (Market.Backtest.Benchmarks) Invalid benchmark key or target.
   --    Other errors from the benchmark engine propagate unchanged.
   function Compare
     (Strategy : Completed.Result; Input : not null access constant Replay.Snapshot;
      Schedule : Backtest.Execution_Schedule; Choice : Backtest.Benchmarks.Definition;
      Settings : Backtest.Portfolios.Configuration; Limits : Backtest.Benchmarks.Budget) return Result;

   --  Read the full chronological comparison, not an average of fold reports.
   --  @param Item Completed comparison.
   --  @return Owned copy (linear in the evaluation session count).
   function Whole (Item : Result) return Backtest.Benchmarks.Result;

   --  Count whole-run paired evaluation releases without copying data.
   --  @param Item Completed continuous comparison.
   --  @return Number of matched releases, not the number of folds.
   function Scheduled_Count (Item : Result) return Natural;

   --  Read the number of completed folds.
   --  @param Item Completed comparison.
   --  @return Number of held-out folds.
   function Count (Item : Result) return Positive;

   --  Read one fold's carried financial comparison.
   --  @param Item Completed comparison.
   --  @param Index One-based chronological fold ordinal.
   --  @return Owned fold summary.
   --  @exception Constraint_Error Index exceeds Count (Item).
   function Fold_At (Item : Result; Index : Positive) return Fold_Report;

   --  Read the original completed continuous validation identity.
   --  @param Item Completed comparison.
   --  @return Original validation SHA-256, including selection evidence.
   function Strategy_Identity (Item : Result) return Optimization.Digest;

   --  Read the continuous comparison identity including fold boundaries.
   --  @param Item Completed comparison.
   --  @return SHA-256 of the versioned continuous and whole comparison evidence.
   function Identity (Item : Result) return Optimization.Digest;

private
   --  Owns the standalone whole-run comparison through synchronous visitation.
   package Comparisons is new Ada.Containers.Indefinite_Holders
     (Backtest.Benchmarks.Result, Backtest.Benchmarks."=");

   --  Stores one compact projection per completed fold.
   type Fold_Reports is array (Backtest.Schedule_Index range <>) of Fold_Report;

   --  Holds only exact/derived comparison results, not training rankings.
   --  @field Folds Number of completed fold projections.
   --  @field Data Paired comparison across the full held-out range.
   --  @field Rows Chronological carried fold reports.
   --  @field Strategy_ID Original continuous selection/execution identity.
   --  @field ID Versioned identity including fold boundaries.
   type Result (Folds : Backtest.Schedule_Index) is record
      Data : Comparisons.Holder;
      Rows : Fold_Reports (1 .. Folds);
      Strategy_ID : Optimization.Digest;
      ID : Optimization.Digest;
   end record;
end Market.Validation.Benchmarks;