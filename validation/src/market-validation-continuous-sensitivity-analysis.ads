--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Benchmarks;
with Market.Backtest.Performance.Relative;
with Market.Validation.Sensitivity.Analysis;
with Market.Validation.Sensitivity.Runs;
with Market.Validation.Statistics;

generic
package Market.Validation.Continuous.Sensitivity.Analysis is
   --  Compare completed scenarios without invoking any strategy, training or
   --  benchmark. All returned analyses own their data; only the callers' active
   --  calls borrow the experiment. Ratios are approximate fractions.

   --  Compatibility adapter for existing sensitivity report algorithms.
   package Scenario_Rows is new Validation.Sensitivity.Runs (Sweep);
   --  Descriptive statistics and tested cost grid navigation for Scenario_Rows.
   package Robustness is new Validation.Sensitivity.Analysis (Scenario_Rows);

   --  Project whole-interval outcomes for the existing descriptive, Line,
   --  Adjacent, and Table APIs. Compare only these whole-run rows together.
   --  @param Item Completed experiment.
   --  @return Independent scenario-ordered rows (Fold = 0).
   function Summaries (Item : Experiment) return Scenario_Rows.Outcomes;

   --  Descriptive statistics across the completed scenarios.
   type Description is record
      --  Observed returns, drawdowns, profitability and per-metric coverage.
      Observed : Robustness.Summary;
      --  Largest baseline minus observed return; nonnegative since baseline is included.
      Worst_Degradation : Backtest.Performance.Ratio;
   end record;

   --  Describe tested scenario outcomes only; no inferred thresholds or score.
   --  @param Item Completed experiment.
   --  @return Descriptive statistics and largest observed degradation.
   function Describe (Item : Experiment) return Description;

   --  Financial evidence of one scenario's fold, including carried positions.
   --  @field Slots Number of canonical instruments.
   type Fold_Finance (Slots : Positive) is record
      --  Exact entry after retirement and exact marked exit, respectively.
      Entry_State, Exit_State : Backtest.Portfolios.Segmented.Boundary_State (Slots);
      --  USD quanta of P&L, actual fees and modeled slippage, respectively.
      Profit, Commissions, Slippage : Backtest.Money.Amount;
      --  Approximate change divided by entry equity, absent for zero entry equity.
      Period_Return : Backtest.Performance.Metric;
      --  Actual fold increments, including missing openings and retirements.
      Executions : Activity;
      --  Evaluation releases in the fold using at least one stale mark.
      Stale : Natural;
   end record;

   --  Same-fold comparison without normalizing to original capital.
   --  @field Slots Number of canonical instruments.
   type Fold_Comparison (Slots : Positive) is record
      --  Identity of the frozen winner, shared by both sides.
      Parameter_ID : Optimization.Digest;
      --  Winner's original ordinal in the baseline training grid.
      Candidate : Positive;
      --  Scenario and baseline fold accounts, respectively.
      Observed, Reference : Fold_Finance (Slots);
      --  Widened scenario-minus-baseline changes in P&L, fees and slippage, respectively.
      Profit, Commissions, Slippage : Validation.Sensitivity.Exact_Change;
      --  Observed minus reference return, absent unless both are available.
      Return_Change : Backtest.Performance.Metric;
   end record;

   --  Read the actual scenario and baseline boundaries for a chronological fold.
   --  @param Item Completed experiment.
   --  @param Scenario One-based scenario ordinal.
   --  @param Fold One-based fold ordinal.
   --  @return Owned fold comparison; work is linear in the fold's session count.
   --  @exception Constraint_Error Scenario or Fold exceeds its count.
   function Compare_Fold (Item : Experiment; Scenario, Fold : Positive) return Fold_Comparison;

   --  Match scenario and baseline evaluation curves on all modeled timestamps
   --  and openings, and original funding. Cost settings intentionally differ.
   --  @param Item Completed experiment.
   --  @param Scenario One-based scenario ordinal (may be baseline).
   --  @param Max_Rows Maximum number of pairs to allocate.
   --  @return Owned pairs including exact equity, normalized wealth, and stale flags.
   --  @exception Limit_Exceeded More than Max_Rows valuations.
   --  @exception Incompatible_Series Calendar, funding or openings differ.
   --  @exception Constraint_Error Scenario exceeds Count.
   function Align (Item : Experiment; Scenario : Positive; Max_Rows : Natural)
      return Backtest.Performance.Relative.Result;

   --  Exact difference between scenario and baseline USD quanta.
   --  @param Pair An aligned row returned by Align (scenario is the strategy side).
   --  @return Scenario minus baseline equity, on a widened grid.
   function Equity_Change (Pair : Backtest.Performance.Relative.Pair) return Validation.Sensitivity.Exact_Change;

   --  Compare cumulative arithmetic returns, not a ratio of returns.
   --  @param Pair An aligned row returned by Align.
   --  @return Scenario normalized wealth minus baseline normalized wealth.
   function Excess_Return (Pair : Backtest.Performance.Relative.Pair) return Backtest.Performance.Ratio;

   --  Compare a completed scenario to one explicitly selected passive policy.
   --  The passive replay is executed once at the scenario's effective costs.
   --  @param Item Completed experiment.
   --  @param Scenario One-based scenario ordinal.
   --  @param Input Admitted passive replay with matched evaluation openings and releases.
   --  @param Openings Modeled opening for every passive replay release.
   --  @param Choice Explicit cash, fixed-share or allocated-capital definition.
   --  @param Limits Per-comparison admission for passive work and retained rows.
   --  @param Remaining Cumulative passive slot-release capacity across calls;
   --    unchanged on failure, debited on successful return.
   --  @return Owned aligned comparison; no active strategy executes.
   --  @exception Limit_Exceeded Passive work exceeds Remaining.
   --  @exception Constraint_Error Scenario exceeds Count.
   --    Exceptions of Market.Backtest.Benchmarks.Compare also propagate.
   function Benchmark
     (Item : Experiment; Scenario : Positive; Input : not null access constant Replay.Snapshot;
      Openings : Backtest.Execution_Schedule; Choice : Backtest.Benchmarks.Definition;
      Limits : Backtest.Benchmarks.Budget; Remaining : in out Validation.Sensitivity.Work_Count)
      return Backtest.Benchmarks.Result;

   --  Capture a completed scenario's source for the existing bootstrap engine.
   --  @param Item Completed experiment.
   --  @param Scenario One-based scenario ordinal.
   --  @param Policy Explicit stale-mark admission.
   --  @param Max_Rows Maximum number of sessions to retain.
   --  @return Owned standalone source using the scenario identity as provenance.
   --  @exception Stale_Source Policy rejects a flagged valuation.
   --  @exception Limit_Exceeded (Market.Validation.Statistics) Source exceeds Max_Rows.
   --  @exception Constraint_Error Scenario exceeds Count.
   function Capture (Item : Experiment; Scenario : Positive; Policy : Validation.Statistics.Stale_Policy;
                     Max_Rows : Natural) return Validation.Statistics.Source;

   --  Capture a paired source explicitly labeled cost-relative by a versioned
   --  provenance digest. The second side is the active baseline, not a passive benchmark.
   --  @param Item Completed experiment.
   --  @param Scenario One-based scenario ordinal.
   --  @param Policy Explicit stale-mark admission.
   --  @param Max_Rows Maximum number of pairs to retain.
   --  @return Owned paired bootstrap source.
   --  @exception Stale_Source Policy rejects a flagged valuation.
   --  @exception Limit_Exceeded More than Max_Rows valuations.
   --  @exception Incompatible_Series Calendar, funding or openings differ.
   --  @exception Constraint_Error Scenario exceeds Count.
   function Capture_Cost_Relative
     (Item : Experiment; Scenario : Positive; Policy : Validation.Statistics.Stale_Policy;
      Max_Rows : Natural) return Validation.Statistics.Source;
end Market.Validation.Continuous.Sensitivity.Analysis;