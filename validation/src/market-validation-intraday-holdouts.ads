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
      --  Number of native training workers; zero for sequential execution.
      Workers : Natural;
      --  Training inputs, policy and order only, independent of workers.
      Selection_ID : Optimization.Digest;
      --  Selection plus source, boundaries and holdout outcome or absence.
      Validation_ID : Optimization.Digest;
      --  Evaluation present only for an eligible winner.
      Result : Evaluation;
   end record;

   --  Train fixed strategies, then replay the first eligible row once.
   --  Sweep, analysis and factory exceptions propagate without a report.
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
   --  Sweep, analysis and factory exceptions propagate without a report.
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
end Market.Validation.Intraday.Holdouts;
