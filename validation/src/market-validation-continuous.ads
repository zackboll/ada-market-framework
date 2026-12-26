--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Vectors;
private with Ada.Containers.Vectors;
with Ada.Finalization;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios.Segmented;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Windows;

generic
   --  Existing deterministic typed grid and candidate admission policy.
   with package Sweep is new Market.Optimization.Sweeps (<>);
package Market.Validation.Continuous is
   --  Train on bounded history, then evaluate adjacent folds on one funded
   --  portfolio. Replace the strategy at each boundary and cancel unfulfilled
   --  outgoing targets without liquidating. Training and isolated cash-only
   --  warm-up never modify the evaluation ledger. This is offline research,
   --  not a sandbox for callbacks. The sweep's thread-safety rules apply to
   --  training; evaluation runs sequentially on the caller task.
   --  @formal Sweep Typed axes, parameters, canonical encoding and admission.

   --  Explicit preflight ceilings. Counts do not bound caller-owned byte sizes.
   type Budget is record
      --  Scheduled folds (no truncation when exceeded).
      Folds : Natural;
      --  Sum of all raw training rows, including excluded candidates.
      Training_Candidates : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
      --  Raw training rows plus one potential active strategy per fold.
      Evaluations : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
      --  Slots times all training releases (at least one run charged per fold)
      --  plus slots times all evaluation warm-up releases.
      Training_And_Warm_Up : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
      --  Slots times evaluation releases, excluding warm-up and training.
      Evaluation_Work : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
      --  Raw ranking rows including excluded rows, plus one report per fold.
      Ranking_Rows : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
      --  Evaluation slot-release cells (one bounded event and the target/mark
      --  grids per cell) plus two boundary position rows per slot per fold.
      Financial_Records : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
      --  Scheduled evaluation valuations, including all-missing releases.
      Valuations : Natural;
   end record;

   --  A fold has no ranked candidate. No result escapes. A framework message
   --  gives fold ordinal, training bounds, counts and selection category.
   Selection_Failure : exception;

   --  Training or evaluation processing failed after execution was admitted.
   --  The diagnostic contains the fold, phase and original exception name,
   --  never caller exception messages. No partial result escapes.
   Run_Failure : exception;

   --  The successful lifecycle state retained on a completed fold.
   type Lifecycle_Status is (
      --  Start, requested callbacks, and Finish (Completed) all returned.
      Completed);

   --  Incremental execution counters, excluding training and warm-up.
   type Activity is record
      --  Targets accepted in this fold, including repeats and zero targets.
      Intentions : Natural;
      --  Full buy fills in this fold.
      Buys : Natural;
      --  Full sell fills in this fold.
      Sells : Natural;
      --  Insufficient-cash attempts in this fold.
      Cash_Deferrals : Natural;
      --  Absent opening slots in this fold, including without a target.
      Missing_Openings : Natural;
      --  Unfulfilled targets retired just before this fold (zero for fold one).
      Cancellations : Natural;
   end record;

   --  Owned evidence and boundary balances for a successful evaluation fold.
   --  @field Slots Number of canonical replay series.
   type Fold_Report (Slots : Positive) is record
      --  Inclusive source indexes and original modeled calendar boundaries.
      Window : Windows.Fold;
      --  Winning typed settings, ordinal, IDs, and training financial summary.
      Selected : Sweep.Candidate;
      --  Raw training cardinality, including candidates explicitly excluded.
      Candidates : Natural;
      --  Training candidates excluded by the typed admission rule.
      Excluded : Natural;
      --  Number ranked after checking filters and objective availability.
      Eligible : Positive;
      --  Ordered ranking, metrics and individual eligibility diagnostics.
      Ranking : Optimization.Analysis.Selection;
      --  Bounded training replay digest.
      Training_Replay : Optimization.Digest;
      --  Bounded training opening schedule digest.
      Training_Openings : Optimization.Digest;
      --  Identity of the completed training experiment, including all rows.
      Training_Result : Optimization.Digest;
      --  Shared VALIDATION-001 training-only evidence, including approximate metrics.
      Selection_ID : Optimization.Digest;
      --  Evaluation lifecycle replay digest, including isolated warm-up.
      Strategy_Replay : Optimization.Digest;
      --  Original baseline or previous fold's marked exit, after target retirement.
      Entry_State : Backtest.Portfolios.Segmented.Boundary_State (Slots);
      --  Marked ledger at the final release, before any next-fold retirement.
      Exit_State : Backtest.Portfolios.Segmented.Boundary_State (Slots);
      --  Exact exit equity less entry equity, in USD quanta.
      Equity_Change : Backtest.Money.Amount;
      --  Approximate equity change divided by entry equity; absent at zero entry.
      Period_Return : Backtest.Performance.Metric;
      --  Exact incremental charged commissions in USD quanta.
      Commissions : Backtest.Money.Amount;
      --  Exact incremental slippage in USD quanta.
      Slippage : Backtest.Money.Amount;
      --  Incremental execution and cancellation counts.
      Executions : Activity;
      --  Successful strategy lifecycle; failures never return a report.
      Lifecycle : Lifecycle_Status;
      --  Training timing diagnostics, zero unless measured; never hashed.
      Training_Profile : Sweep.Wall_Timings;
   end record;

   --  Immutable owned result, independent of the replay, factories and axes.
   --  Finalization releases the ledger and fold reports. Serialize accesses.
   type Result (<>) is limited private;

   --  Select fixed-share strategies using training-only sweeps and run each
   --  selected configuration on one continuous ledger. No held-out replay is
   --  run during selection. Gap must be zero and Step = Testing except for
   --  Fixed_Holdout (ignores Step). The supplied schedule must order each
   --  availability strictly before the next opening.
   --  @param Input Immutable admitted source history.
   --  @param Schedule Opening for each source release, in order.
   --  @param Windows_Of Session-based geometry and incomplete-window policy.
   --  @param Values Stable typed axes used in each training sweep.
   --  @param Source Stable implementation/version and admission provenance.
   --  @param Settings Original funding and shared assumptions for training and evaluation.
   --  @param Filters Explicit inclusive training filters, possibly all disabled.
   --  @param Objectives Ordered, nonempty training ranking objectives.
   --  @param Limits Cumulative admission and retention ceilings.
   --  @param Create Fresh strategy factory; overlapping calls are possible only in parallel training.
   --  @param Execution Sequential or bounded parallel training policy.
   --  @param Measure Enable monotonic timing diagnostics, excluded from identities.
   --  @return Owned continuous ledger and ordered completed fold reports.
   --  @exception Invalid_Plan Unsupported or invalid chronological geometry.
   --  @exception Limit_Exceeded A preflight ceiling would be exceeded.
   --  @exception Selection_Failure No eligible candidate in a scheduled fold.
   --  @exception Run_Failure An unexpected failure, including invalid provenance or parameter
   --    text and duplicate configurations found by a training sweep; no result escapes.
   --    Input, schedule, finance, filter, objective, window, grid and worker-capacity
   --    preflight exceptions propagate unchanged.
   function Run_Fixed
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Portfolios.Configuration;
      Filters : Optimization.Analysis.Filters; Objectives : Optimization.Analysis.Objectives;
      Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration) return Strategies.Strategy'Class;
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Result;

   --  Same isolation, admission and failure guarantees as Run_Fixed. Pass
   --  isolated cash-only state during warm-up and the actual settled and
   --  marked account at evaluation. The callback clock is lifecycle-local;
   --  accepted target origins refer to the continuous ledger sequence.
   --  @param Input Immutable admitted source history.
   --  @param Schedule Opening for each source release, in order.
   --  @param Windows_Of Adjacent evaluation geometry as in Run_Fixed.
   --  @param Values Stable typed axes used in each training sweep.
   --  @param Source Stable implementation/version and admission provenance.
   --  @param Settings Original funding and shared assumptions for training and evaluation.
   --  @param Filters Explicit inclusive training filters, possibly all disabled.
   --  @param Objectives Ordered, nonempty training ranking objectives.
   --  @param Limits Cumulative admission and retention ceilings.
   --  @param Create Fresh account strategy factory; parallel training may overlap calls.
   --  @param Execution Sequential or bounded parallel training policy.
   --  @param Measure Enable monotonic timing diagnostics, excluded from identities.
   --  @return Owned continuous ledger and ordered completed fold reports.
   --  @exception Invalid_Plan Unsupported or invalid chronological geometry.
   --  @exception Limit_Exceeded A preflight ceiling would be exceeded.
   --  @exception Selection_Failure No eligible candidate in a scheduled fold.
   --  @exception Run_Failure As for Run_Fixed, including invalid provenance, parameter text and
   --    duplicate configurations found by a training sweep; no result escapes.
   function Run_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Portfolios.Configuration;
      Filters : Optimization.Analysis.Filters; Objectives : Optimization.Analysis.Objectives;
      Limits : Budget;
      Create : not null access function (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration)
        return Backtest.Portfolios.Account_Strategy'Class;
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Result;

   --  Read the number of completed folds.
   --  @param Item Successful continuous result.
   --  @return Nonzero fold count.
   function Count (Item : Result) return Positive;

   --  Inspect training size before copying a fold.
   --  @param Item Completed continuous validation.
   --  @param Ordinal One-based scheduled fold.
   --  @return Raw candidate count including exclusions.
   --  @exception Constraint_Error Invalid fold.
   function Raw_Count (Item : Result; Ordinal : Positive) return Natural;

   --  Copy one fold and its training evidence.
   --  @param Item Successful continuous result.
   --  @param Ordinal One-based chronological fold ordinal.
   --  @return Independent owned report.
   --  @exception Constraint_Error Ordinal is outside the result.
   function Fold_At (Item : Result; Ordinal : Positive) return Fold_Report;

   --  Look up a cancellation, distinct from any opening event or new order.
   --  @param Item Successful continuous result.
   --  @param Ordinal Entering fold, one-based.
   --  @param Slot Canonical instrument slot.
   --  @return Prior unresolved intent (including original ledger sequence and
   --    UTC availability), or absent. A present intent originated in fold Ordinal - 1.
   --  @exception Constraint_Error Ordinal or Slot outside the result.
   function Cancelled_At (Item : Result; Ordinal, Slot : Positive) return Backtest.Target_Intent;

   --  Map a financial event, valuation or target origin to its strategy fold.
   --  @param Item Successful continuous result.
   --  @param Sequence Global one-based evaluation-only ledger sequence.
   --  @return One-based fold ordinal.
   --  @exception Constraint_Error Sequence is outside the continuous ledger.
   function Fold_Of (Item : Result; Sequence : Positive) return Positive;

   --  Borrow the full ledger to access portfolio summaries, balances, decisions,
   --  valuation curve, opening events and final positions without copies.
   --  @param Item Successful continuous result.
   --  @param Process Synchronous visitor, called once. It may copy values but
   --    must not retain the borrowed ledger. Exceptions propagate unchanged.
   procedure Visit_Portfolio
     (Item : Result; Process : not null access procedure (Ledger : Backtest.Portfolios.Result));

   --  Count boundary cancellations (not opening misses, deferrals or fills).
   --  @param Item Successful continuous result.
   --  @return Sum of fold cancellation counts.
   function Cancellations (Item : Result) return Natural;

   --  Read summed monotonic wall seconds spent selecting configurations,
   --  including each training replay slice, sweep, ranking and evidence.
   --  @param Item Successful continuous result.
   --  @return Seconds, or zero if timing was disabled.
   function Training_Seconds (Item : Result) return Duration;

   --  Read evaluation adapter wall time less training, including warm-up,
   --  replacements and final analytics but excluding final trace hashing.
   --  @param Item Successful continuous result.
   --  @return Seconds, or zero if timing was disabled.
   function Evaluation_Seconds (Item : Result) return Duration;

   --  Stream the exact versioned continuous execution trace, including
   --  replacement geometry, cancellations and the segmented ledger bytes.
   --  @param Item Successful continuous result.
   --  @param Write Synchronous byte sink; a raised exception stops encoding.
   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String));

   --  Read the identity of the exact execution trace.
   --  @param Item Successful continuous result.
   --  @return SHA-256 of Write_Trace bytes, excluding approximate analytics.
   function Trace_ID (Item : Result) return Optimization.Digest;

   --  Read the versioned identity binding execution and selection evidence.
   --  @param Item Successful continuous result.
   --  @return SHA-256; includes approximate training evidence but not timings,
   --    resource ceilings, worker settings or machine-specific information.
   function Identity (Item : Result) return Optimization.Digest;

private
   --  The training-only portion of a fold. No replay or training ledger survives Prepare.
   type Selection is record
      --  Inclusive training, evaluation, and warm-up geometry.
      Window : Windows.Fold;
      --  The winning candidate, including its original ordinal and identities.
      Winner : Sweep.Candidate;
      --  Raw and excluded candidate counts, respectively.
      Raw, Excluded : Natural;
      --  Owned eligibility decisions and ordering.
      Ranking : Optimization.Analysis.Selection;
      --  Exact training replay and opening identities, experiment identity,
      --  and selection evidence, respectively.
      Training_Replay, Schedule_ID, Training_Result, Selection_ID : Optimization.Digest;
      --  Optional measured baseline training timings.
      Profile : Sweep.Wall_Timings;
   end record;
   --  Chronological selections shared read-only after the baseline completes.
   package Selections is new Ada.Containers.Vectors (Positive, Selection);
   --  Manually reference-counted schedule. All owners are created and destroyed
   --  on the calling task; workers never see this object.
   type Frozen_Schedule is record
      --  Number of owning continuous results.
      Owners : Positive := 1;
      --  Baseline selections in chronological order.
      Data : Selections.Vector;
   end record;
   --  Ownership is acquired by each successful or in-construction result.
   type Schedule_Access is access Frozen_Schedule;
   --  Financial state belongs to one result, never to the frozen schedule.
   --  @field Slots Number of replay series.
   type Evaluation_Fold (Slots : Positive) is record
      --  Digest of the fresh lifecycle's replay, including warm-up.
      Strategy_Replay : Optimization.Digest;
      --  Scenario-specific boundaries, after retirement and before retirement respectively.
      Entry_State, Exit_State : Backtest.Portfolios.Segmented.Boundary_State (Slots);
      --  Incremental execution and retirement counts.
      Executions : Activity;
   end record;
   --  Own the per-portfolio boundary snapshots, not the training rankings.
   package Reports is new Ada.Containers.Indefinite_Vectors (Positive, Evaluation_Fold);
   --  Own the build-in-place limited portfolio, independent of replay lifetimes.
   type Ledger_Access is access Backtest.Portfolios.Result;
   --  Own the complete run and free storage on failure as well as success.
   --  @field Data Ordered financial boundary snapshots.
   --  @field Frozen Owned reference to the completed chronological selections.
   --  @field Ledger Owned uninterrupted financial result.
   --  @field Trace Exact financial trace digest.
   --  @field ID Validation digest including training selection evidence.
   --  @field Cancelled Count of unfulfilled targets retired at boundaries.
   --  @field Training_Time Cumulative measured training wall seconds.
   --  @field Evaluation_Time Adapter wall seconds less Training_Time.
   type Result is new Ada.Finalization.Limited_Controlled with record
      Data : Reports.Vector;
      Frozen : Schedule_Access;
      Ledger : Ledger_Access;
      Trace, ID : Optimization.Digest;
      Cancelled : Natural := 0;
      Training_Time, Evaluation_Time : Duration := 0.0;
   end record;
   --  Release the ledger and the schedule reference.
   --  @param Item Result, possibly partially built.
   overriding procedure Finalize (Item : in out Result);

   --  Cumulative admission charges, in the units of Budget.
   type Work is record
      --  Raw training candidates and training evaluations (including exclusions).
      Training : Long_Long_Integer;
      --  Maximum evaluation strategy instances across all scenarios.
      Lifecycles : Long_Long_Integer;
      --  Training and warm-up slot-releases, respectively.
      Training_Work, Warm_Up_Work : Long_Long_Integer;
      --  Evaluation slots, ranking rows, financial cells and valuations, respectively.
      Evaluation, Ranking, Financial, Valuations : Long_Long_Integer;
   end record;
   --  Check adjacent geometry and cumulative execution and retention limits.
   --  @param Input Admitted source history.
   --  @param Request Chronological geometry.
   --  @param Limit Maximum fold count.
   --  @return Validated chronological plan.
   function Adjacent_Plan
     (Input : Replay.Snapshot; Request : Windows.Configuration; Limit : Natural) return Windows.Plan;
   --  Charge every scenario, with one training campaign and one ranking schedule.
   --  @param Plan Validated adjacent geometry.
   --  @param Slots Number of replay series.
   --  @param Raw Raw candidates per fold.
   --  @param Limits Combined work and retention ceilings.
   --  @param Execution Baseline training policy.
   --  @param Multiplicity Number of scenarios including baseline.
   --  @return Exact cumulative charges.
   --  @exception Limit_Exceeded A cumulative or hard sweep limit would be exceeded.
   function Admit
     (Plan : Windows.Plan; Slots : Positive; Raw : Natural; Limits : Budget;
      Execution : Optimization.Execution_Policy; Multiplicity : Positive) return Work;

   --  Reuse Run_Fixed's execution path without training; only the experiment
   --  driver calls this after full admission, against the original source geometry.
   --  @param Input Same admitted source as the baseline.
   --  @param Schedule Same opening schedule as the baseline.
   --  @param Settings Scenario finance settings.
   --  @param Baseline Completed baseline with an owned frozen schedule.
   --  @param Create Fresh fixed-share strategy factory.
   --  @param Measure Collect evaluation timing.
   --  @return Independent financial result sharing only immutable baseline selections.
   function Stress_Fixed
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : Backtest.Portfolios.Configuration; Baseline : Result;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration) return Strategies.Strategy'Class;
      Measure : Boolean) return Result;

   --  Reuse Run_Account's execution path without training, after full admission.
   --  @param Input Same admitted source as the baseline.
   --  @param Schedule Same opening schedule as the baseline.
   --  @param Settings Scenario finance settings.
   --  @param Baseline Completed baseline with an owned frozen schedule.
   --  @param Create Fresh account-aware strategy factory.
   --  @param Measure Collect evaluation timing.
   --  @return Independent financial result sharing only immutable baseline selections.
   function Stress_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : Backtest.Portfolios.Configuration; Baseline : Result;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration) return Backtest.Portfolios.Account_Strategy'Class;
      Measure : Boolean) return Result;
end Market.Validation.Continuous;