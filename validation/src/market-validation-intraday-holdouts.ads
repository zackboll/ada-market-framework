--  SPDX-License-Identifier: Apache-2.0

with Market.Replay.Intraday;
with Market.Optimization.Intraday_Sweeps;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Strategies.Intraday;

generic
   --  Stable grid and self-contained value parameters; no borrowed state.
   with package Sweep is new Optimization.Intraday_Sweeps (<>);
package Market.Validation.Intraday.Holdouts is
   --  Synchronous training and fresh evaluation. Factories must return
   --  independent strategies, be parallel-safe and use only supplied data.
   --  Finance, provenance, policy, limits and criteria are copied before
   --  grid callbacks. Keep axes and the source replay stable until return.
   --  Returned values own their evidence; serialize mutations of copies.
   --  @formal Sweep Typed minute experiment and strategy parameter model.

   --  Explicit absence rather than a fallback candidate or dummy balances.
   --  @field Eligible True exactly when training selected a winner.
   type Evaluation (Eligible : Boolean := False) is record
      case Eligible is
         when True =>
            --  Frozen typed training row, including its original ordinal.
            Winner : Sweep.Candidate;
            --  Detached fresh-account execution and trace digest.
            Testing : Sweep.Outcome;
         when False => null;
      end case;
   end record;

   --  Detached evidence; digests attest the returned values, not later edits.
   type Report is record
      --  Source release boundaries used for both runs.
      Bounds : Window;
      --  All metrics, reasons, identities and eligible training order.
      Ranking : Optimization.Intraday_Analysis.Selection;
      --  Digest of the training replay including its warm-up.
      Training_ID : Optimization.Digest;
      --  Digest of the planned test replay, even when not executed.
      Testing_ID : Optimization.Digest;
      --  Number of native training workers; zero for sequential execution.
      Workers : Natural;
      --  Selection v2: training provenance, policy, all values, decisions and order.
      Selection_ID : Optimization.Digest;
      --  Selection, boundaries and test outcome or absence. Standalone
      --  holdouts bind the source; walk-forward folds bind only local slices.
      Validation_ID : Optimization.Digest;
      --  Evaluation present only for an eligible winner.
      Result : Evaluation;
   end record;

   --  Dimensionless fractions on one clock, not percentages.
   type Ratio_Pair is record
      --  In-sample value.
      Training : Backtest.Intraday.Performance.Ratio;
      --  Independently funded out-of-sample value.
      Testing : Backtest.Intraday.Performance.Ratio;
      --  Training minus testing; positive for a lower test value.
      Difference : Backtest.Intraday.Performance.Ratio;
   end record;

   --  Paired summaries without splicing equity curves.
   --  @field Available True only for an executed winner and test.
   type Comparison (Available : Boolean := False) is record
      --  Raw Cartesian candidate count.
      Raw : Natural;
      --  Training executions, including rejected rows.
      Completed : Natural;
      --  Rows excluded before simulation.
      Excluded : Natural;
      --  Ranked rows after all requirements.
      Eligible : Natural;
      --  Training replay digest.
      Training_ID : Optimization.Digest;
      --  Planned holdout replay digest.
      Testing_ID : Optimization.Digest;
      case Available is
         when True =>
            --  Winner net profit in exact 10^-8 USD units.
            Training_Profit : Optimization.Intraday_Analysis.Exact_Money;
            --  Holdout net profit in exact 10^-8 USD units.
            Testing_Profit : Optimization.Intraday_Analysis.Exact_Money;
            --  Training minus testing in widened 10^-8 USD units.
            Profit_Difference : Optimization.Intraday_Analysis.Exact_Money;
            --  Total returns; Difference is return degradation.
            Returns : Ratio_Pair;
            --  Maximum fractional loss at release resolution.
            Release_Drawdown : Ratio_Pair;
            --  Maximum fractional loss at session endpoints.
            Session_Drawdown : Ratio_Pair;
         when False => null;
      end case;
   end record;

   --  Read detached evidence only; no callbacks, storage or replay.
   --  @param Item Completed unmodified report, borrowed for this call.
   --  @return Counts and replay IDs with paired values only for a winner.
   function Compare (Item : Report) return Comparison;

   --  Train fixed strategies, then replay the first eligible row once.
   --  Sweep, analysis, factory, strategy and settlement exceptions propagate without a report.
   --  @param Input Immutable source borrowed until all workers join.
   --  @param Split Session geometry passed to Plan.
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
   --  @exception Limit_Exceeded Insufficient cumulative budget.
   function Run_Fixed
     (Input : Replay.Intraday.Snapshot; Split : Request;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Strategies.Intraday.Strategy'Class;
      Limits : Budget := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Report;

   --  Train account strategies, then replay the first eligible row once.
   --  Sweep, analysis, factory, strategy and settlement exceptions propagate without a report.
   --  @param Input Immutable source borrowed until all workers join.
   --  @param Split Session geometry passed to Plan.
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
   --  @exception Limit_Exceeded Insufficient cumulative budget.
   function Run_Account
     (Input : Replay.Intraday.Snapshot; Split : Request;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Limits : Budget := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Report;
private
   --  Project a completed training experiment and rank it on training evidence only.
   --  @param E Completed training sweep, borrowed for this call.
   --  @param Rules Inclusive training filters.
   --  @param By Ordered training objectives; complete ties go to the lower raw ordinal.
   --  @return Owned ranking, possibly empty, with metrics and decisions for every raw row.
   function Training_Rank
     (E : Sweep.Experiment; Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives) return Optimization.Intraday_Analysis.Selection;
   --  Hash a training ranking as selection-v2 evidence, independent of the evaluation.
   --  @param Ranking Completed training ranking with its provenance, filters and objectives.
   --  @return Lowercase SHA-256 in the market-validation-minute-selection-v2 domain.
   function Selected_ID (Ranking : Optimization.Intraday_Analysis.Selection) return Optimization.Digest;

   --  Run one preplanned fold: check the budget, train, rank, freeze the winner and evaluate
   --  it once. The first error propagates and no report is returned.
   --  @param Input Admitted source replay; Train and Test receive only fresh slices of it.
   --  @param First First source release of the training slice, including its warm-up.
   --  @param W Training, warm-up and holdout boundaries in source release numbers.
   --  @param Ordinal One-based fold number, or zero for a standalone holdout, whose
   --  Validation_ID binds the full source digest instead of the fold and slice digests.
   --  @param Values Typed training axes, read here only for the raw candidate count.
   --  @param Settings Portfolio terms; only the starting capital is read here, for the test
   --  outcome. Train and Test must apply the same terms.
   --  @param Rate Trading sessions per year for the test performance summary.
   --  @param Rules Inclusive training filters.
   --  @param By Ordered training objectives.
   --  @param Limits Ceilings checked before any slice, training run or test.
   --  @param Train Runs the training sweep on the training slice within exactly the charged budget.
   --  @param Test Runs the frozen winner once on the holdout slice, including its warm-up.
   --  @return Owned evidence, with an explicit absence when no row is eligible.
   --  @exception Limit_Exceeded The grid and the reserved test do not fit Limits.
   --  @exception Invalid_Configuration (Optimization.Intraday_Analysis) Invalid ranking or filter.
   --  @exception Invalid_Metric (Optimization.Intraday_Analysis) Nonfinite ratio bound in a filter.
   --  @exception Invalid_Definition (Sweep) The sweep's row count differs from the preflight count.
   function Execute
     (Input : Replay.Intraday.Snapshot; First : Positive; W : Window; Ordinal : Natural;
      Values : Sweep.Axes; Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency; Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives; Limits : Budget;
      Train : not null access function
        (Data : not null access constant Replay.Intraday.Snapshot; Cap : Optimization.Budget) return Sweep.Experiment;
      Test : not null access function
        (Data : not null access constant Replay.Intraday.Snapshot; Item : Sweep.Parameters) return Backtest.Intraday.Portfolios.Result) return Report;
end Market.Validation.Intraday.Holdouts;
