--  SPDX-License-Identifier: Apache-2.0

private with Ada.Containers.Vectors;
private with Ada.Finalization;
with Market.Validation.Sensitivity;
with Market.Validation.Sensitivity.Scenarios;

generic
package Market.Validation.Continuous.Sensitivity is
   --  Train once per fold at explicitly selected baseline costs, then run each
   --  stress sequentially on its own continuous ledger using the same typed
   --  winners. The baseline is itself a scenario result, not rerun. Serialize
   --  accesses and do not retain references supplied to visitors.

   --  Existing admission and cost policy, including explicit grids.
   package Scenarios renames Validation.Sensitivity.Scenarios;

   --  Full experiment admission, including the baseline. No limits default.
   type Limits is record
      --  Maximum scenario count, also subject to the scenario set's hard limit.
      Scenarios : Natural;
      --  Maximum training evaluations, including excluded raw candidates.
      Training_Evaluations : Validation.Sensitivity.Work_Count;
      --  Maximum evaluation lifecycles across all scenarios, one per fold each.
      Lifecycles : Validation.Sensitivity.Work_Count;
      --  Continuous limits charged cumulatively, except training and rankings
      --  are charged only once. Evaluations counts training plus lifecycles.
      Combined : Budget;
   end record;

   --  Admission counts and optional caller-task wall timings.
   type Statistics is record
      --  Scheduled chronological folds.
      Folds : Positive;
      --  Raw baseline training rows and evaluation lifecycles, respectively.
      Training_Evaluations, Lifecycles : Validation.Sensitivity.Work_Count;
      --  Training, replacement warm-up, and evaluation slot-releases, respectively.
      Training_Work, Warm_Up_Work, Evaluation_Work : Validation.Sensitivity.Work_Count;
      --  Training ranking rows, financial cells and evaluation valuations retained or reserved.
      Ranking_Rows, Financial_Records, Valuations : Validation.Sensitivity.Work_Count;
      --  Baseline training, baseline evaluation and extra scenario execution wall seconds.
      --  Evaluation includes engine analytics; all times are zero unless measured.
      Training_Seconds, Baseline_Seconds, Stress_Seconds : Duration;
      --  Wall seconds for extraction, reconciliation and identity construction
      --  plus the continuous trace processing not counted in evaluation time.
      Evidence_Seconds : Duration;
   end record;

   --  Sanitized continuous execution or report failure; diagnostic includes
   --  the scenario and, when available, the continuous fold and phase.
   Scenario_Failure : exception;

   --  Owned immutable experiment with complete ledgers. Finalization frees all
   --  portfolios and a single shared frozen schedule; never relies on the inputs.
   type Experiment (<>) is limited private;

   --  Run fixed-share scenarios after full cumulative admission.
   --  @param Input Immutable admitted source history.
   --  @param Schedule Modeled opening for each source release.
   --  @param Windows_Of Adjacent chronological geometry, as in Continuous.Run_Fixed.
   --  @param Values Stable typed axes used only in baseline training.
   --  @param Source Strategy and admission provenance.
   --  @param Settings Common non-cost settings; admitted scenario costs replace both cost fields.
   --  @param Costs Ordered admitted definitions and explicitly designated baseline.
   --  @param Filters Training-only eligibility constraints.
   --  @param Objectives Ordered training-only ranking objectives.
   --  @param Bounds All work and retained-record ceilings.
   --  @param Create Fresh strategy factory receiving effective scenario finance.
   --  @param Execution Baseline training policy only; no parallel scenario execution.
   --  @param Measure Enable wall timings, never included in identities.
   --  @return Owned experiment in definition order.
   --  @exception Invalid_Plan Unsupported geometry.
   --  @exception Limit_Exceeded Admission would exceed a ceiling.
   --  @exception Selection_Failure Baseline has no eligible candidate in a fold.
   --  @exception Scenario_Failure An admitted scenario failed; no partial result escapes.
   --    Existing continuous preflight exceptions also propagate.
   function Run_Fixed
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Portfolios.Configuration; Costs : Scenarios.Scenario_Set;
      Filters : Optimization.Analysis.Filters; Objectives : Optimization.Analysis.Objectives; Bounds : Limits;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration) return Strategies.Strategy'Class;
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Experiment;

   --  Run account-aware scenarios with each scenario's own settled account.
   --  Admission, ownership and errors are as for Run_Fixed. Warm-up sees only
   --  synthetic original cash and isolated marks; live evaluations see carried positions.
   --  @param Input Immutable admitted source history.
   --  @param Schedule Modeled opening for each source release.
   --  @param Windows_Of Adjacent chronological geometry.
   --  @param Values Stable typed axes used only in baseline training.
   --  @param Source Strategy and admission provenance.
   --  @param Settings Common non-cost settings.
   --  @param Costs Ordered admitted definitions and explicitly designated baseline.
   --  @param Filters Training-only eligibility constraints.
   --  @param Objectives Ordered training-only ranking objectives.
   --  @param Bounds All work and retained-record ceilings.
   --  @param Create Fresh account-aware strategy factory receiving effective scenario finance.
   --  @param Execution Baseline training policy only.
   --  @param Measure Enable wall timings outside identities.
   --  @return Owned experiment in definition order.
   function Run_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Portfolios.Configuration; Costs : Scenarios.Scenario_Set;
      Filters : Optimization.Analysis.Filters; Objectives : Optimization.Analysis.Objectives; Bounds : Limits;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration)
          return Backtest.Portfolios.Account_Strategy'Class;
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Experiment;

   --  Scenario minus baseline; differences include accounting and exposure effects.
   type Difference is record
      --  Exact widened monetary differences and common sensitivity metrics.
      Financial : Validation.Sensitivity.Comparison;
      --  Growth and annualized volatility differences, respectively; require both operands.
      CAGR, Volatility : Backtest.Performance.Metric;
      --  Signed change in boundary retirement count.
      Cancellations : Long_Long_Integer;
   end record;

   --  Copyable scenario summary; full evidence remains in the experiment.
   type Outcome is record
      --  Admitted cost definition including optional display label.
      Definition : Scenarios.Scenario;
      --  Effective settings, including exact original USD funding.
      Settings : Backtest.Portfolios.Configuration;
      --  Whole-interval portfolio summary, not an aggregation of fold metrics.
      Report : Backtest.Portfolios.Report;
      --  Whole-interval count of retired unresolved targets.
      Cancellations : Natural;
      --  Exact continuous trace identity including replacement evidence.
      Trace : Optimization.Digest;
      --  Versioned scenario identity in this experiment, excluding labels and timings.
      ID : Optimization.Digest;
      --  Signed scenario-minus-baseline differences (zero where available for baseline).
      Change : Difference;
   end record;

   --  Count completed scenarios.
   --  @param Item Completed experiment.
   --  @return Number of ordered scenarios.
   function Count (Item : Experiment) return Positive;

   --  Locate the explicit baseline.
   --  @param Item Completed experiment.
   --  @return One-based baseline scenario ordinal.
   function Baseline (Item : Experiment) return Positive;

   --  Read one owned summary.
   --  @param Item Completed experiment.
   --  @param Ordinal One-based scenario ordinal.
   --  @return Summary independent of Item.
   --  @exception Constraint_Error Ordinal exceeds Count.
   function At_Ordinal (Item : Experiment; Ordinal : Positive) return Outcome;

   --  Borrow a completed continuous scenario for fold, ledger, benchmark or
   --  statistics APIs. No active simulation is executed.
   --  @param Item Completed experiment.
   --  @param Ordinal One-based scenario ordinal.
   --  @param Process Called synchronously; must not retain the reference.
   --  @exception Constraint_Error Ordinal exceeds Count. Visitor exceptions propagate.
   procedure Visit
     (Item : Experiment; Ordinal : Positive; Process : not null access procedure (Run : Result));

   --  Identify the frozen chronological selection, including training evidence.
   --  @param Item Completed experiment.
   --  @return Versioned digest binding geometry and typed training identities.
   function Schedule_ID (Item : Experiment) return Optimization.Digest;

   --  Identify the ordered experiment, not separately requested analytics.
   --  @param Item Completed experiment.
   --  @return Versioned digest of baseline evidence, definitions and actual traces.
   function Identity (Item : Experiment) return Optimization.Digest;

   --  Read cumulative admission and measurements.
   --  @param Item Completed experiment.
   --  @return Owned profile; no part of it is hashed.
   function Profile (Item : Experiment) return Statistics;

private
   --  Individually owned limited continuous run, including its independent ledger.
   type Run_Access is access Result;
   --  Fixed-size result summary and its owned run.
   type Row is record
      --  Set once after successful construction.
      Run : Run_Access;
      --  Populated in scenario order; readable only after experiment completion.
      Summary : Outcome;
   end record;
   --  Ordered owner slots, allocated before the first simulation.
   package Rows is new Ada.Containers.Vectors (Positive, Row);
   --  Own each allocated run immediately so a later failure cannot leak it.
   type Experiment is new Ada.Finalization.Limited_Controlled with record
      --  Scenario records in caller order.
      Data : Rows.Vector;
      --  Explicit baseline position.
      Base : Positive;
      --  Chronological schedule and completed experiment digests, respectively.
      Frozen_ID, ID : Optimization.Digest;
      --  Admission units and optional timings.
      Charge : Statistics;
   end record;
   --  Free every completed or partially published internal owner slot.
   --  @param Item Experiment being finalized, possibly during unwinding.
   overriding procedure Finalize (Item : in out Experiment);
end Market.Validation.Continuous.Sensitivity;