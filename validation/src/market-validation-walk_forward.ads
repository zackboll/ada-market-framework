--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Backtest.Portfolios;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Windows;

generic
   --  Typed axes, parameter construction and admission from an existing sweep.
   with package Sweep is new Market.Optimization.Sweeps (<>);
package Market.Validation.Walk_Forward is
   --  Select only on completed training runs. Evaluate the frozen winner
   --  once on a separate replay with newly initialized strategy and capital.
   --  Folds are sequential; only training candidates may use native workers.
   --  Callbacks obey the sweep's independence and concurrency contracts.
   --  This isolates supplied inputs, not arbitrary caller code or globals.
   --  @formal Sweep Typed sweep instance with deterministic, independently owned parameters.

   --  Explicit cumulative ceilings, checked before any strategy factory runs.
   type Budget is record
      --  Maximum scheduled folds, including folds with no eligible candidate.
      Folds : Natural;
      --  Raw training candidates (including exclusions) plus one possible test per fold.
      Evaluations : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
      --  Sum of series times releases for the same runs, with one training
      --  slice charged even for an empty grid; test includes warm-up.
      Slot_Releases : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
      --  Retained fold records plus training ranking rows (including exclusions).
      --  A count, not a byte limit on caller-defined parameter allocations.
      Retained_Rows : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
   end record;

   --  State of out-of-sample evaluation. Failures do not publish a result.
   type Fold_Status is (
      --  Selection finished but no candidate passed filters and objective availability.
      No_Eligible_Candidate,
      --  The winner completed an independent test, even if it placed no orders.
      Evaluated);

   --  Frozen selection and test evidence for an evaluated fold.
   type Evaluation is record
      --  Winning typed settings, raw ordinal, parameter and training execution IDs,
      --  and the exact and approximate training portfolio summary.
      Selected : Sweep.Candidate;
      --  Completed held-out portfolio summary, including exact starting capital.
      Testing : Sweep.Outcome;
   end record;

   --  Owned fold data. Optional statistics are carried by portfolio reports.
   --  @field Status Whether testing was executed.
   type Fold_Report (Status : Fold_Status := No_Eligible_Candidate) is record
      --  Source indexes and modeled calendar boundaries.
      Window : Windows.Fold;
      --  Raw grid size, including explicit exclusions.
      Candidates : Natural;
      --  Training runs that completed, whether eligible or not.
      Completed : Natural;
      --  Training candidates deliberately excluded, Candidates minus Completed.
      Excluded : Natural;
      --  Candidates ranked after requiring all filters and objectives.
      Eligible : Natural;
      --  Owned ranking, metric values, and per-candidate eligibility diagnostics.
      Ranking : Optimization.Analysis.Selection;
      --  Training replay content, independent of later observations.
      Training_Replay : Optimization.Digest;
      --  Testing replay content, including permitted warm-up, even if unexecuted.
      Testing_Replay : Optimization.Digest;
      --  Versioned training-only selection evidence; includes approximate metrics.
      Selection_ID : Optimization.Digest;
      --  Versioned fold identity, including geometry, selection and test execution.
      Identity : Optimization.Digest;
      --  Sweep timing and concurrency diagnostics, not part of the identity.
      Training_Profile : Sweep.Wall_Timings;
      --  Monotonic seconds for the test lifecycle, trace and summary; zero unless measured.
      Testing_Seconds : Duration;
      case Status is
         when Evaluated =>
            --  Selected configuration and both completed financial summaries.
            Runs : Evaluation;
         when No_Eligible_Candidate => null;
      end case;
   end record;

   --  Complete, immutable validation results, with no borrowed execution inputs.
   --  Finalization frees owned summaries and parameters. Serialize accesses.
   type Result (<>) is limited private;

   --  Runs fixed-share candidates and then only the selected fixed-share strategy.
   --  @param Input Admitted history, borrowed immutably for this call.
   --  @param Schedule Modeled opening for each source release, in order.
   --  @param Windows_Of Chronological geometry resolved against Input.
   --  @param Values Typed axes, stable across all training sweeps.
   --  @param Source Stable implementation, encoding and admission provenance.
   --  @param Settings Shared starting capital, costs and portfolio assumptions.
   --  @param Filters Explicit inclusive metric filters, possibly all disabled.
   --  @param Objectives Explicit ordered, nonempty list of required metrics.
   --  @param Limits Cumulative budgets, including potential held-out runs.
   --  @param Create Factory for a fresh, independently owned instance. Use Ada
   --    finalization for owned resources; parallel training may overlap calls.
   --  @param Execution Sequential or bounded parallel training sweep policy.
   --  @param Measure Enable profiling; it never changes an identity.
   --  @return All folds, including those with no eligible training candidate.
   --  @exception Invalid_Plan Invalid window geometry.
   --  @exception Limit_Exceeded A cumulative or window limit would be exceeded.
   --    Axes beyond the grid limits raise `Market.Optimization.Limit_Exceeded`
   --    instead, from `Sweep.Candidate_Count`.
   --  @exception Invalid_Execution_Policy (Optimization) A parallel policy cannot
   --    hold one training run of some fold; checked with the budgets, before
   --    any factory runs.
   --  @exception Candidate_Failure (Sweep) Unexpected callback or run failure;
   --    no partial result is published. Sweep and portfolio preflight errors propagate.
   --  @exception Invalid_Definition (Sweep) A training sweep's candidate count
   --    differs from preflight (a `Shape` callback that is not stable).
   --  @exception Invalid_Configuration (Optimization.Analysis) Invalid selection policy.
   --  @exception Invalid_Metric (Optimization.Analysis) Nonfinite metric or threshold.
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

   --  Same chronological and failure contracts as Run_Fixed, using fresh
   --  account-aware strategy instances and causal portfolio feedback.
   --  @param Input Admitted history, borrowed immutably for this call.
   --  @param Schedule Modeled opening for each source release, in order.
   --  @param Windows_Of Chronological geometry resolved against Input.
   --  @param Values Stable typed axis values.
   --  @param Source Stable implementation, encoding and admission provenance.
   --  @param Settings Shared starting capital, costs and portfolio assumptions.
   --  @param Filters Explicit inclusive metric filters, possibly all disabled.
   --  @param Objectives Explicit ordered, nonempty list of required metrics.
   --  @param Limits Cumulative budgets, including potential held-out runs.
   --  @param Create Fresh account strategy factory; parallel training may overlap calls.
   --  @param Execution Sequential or bounded parallel training sweep policy.
   --  @param Measure Enable profiling; it never changes an identity.
   --  @return All folds, including those with no eligible training candidate.
   function Run_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Portfolios.Configuration;
      Filters : Optimization.Analysis.Filters; Objectives : Optimization.Analysis.Objectives;
      Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration)
         return Backtest.Portfolios.Account_Strategy'Class;
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Result;

   --  Count scheduled folds, including unevaluable ones.
   --  @param Item Completed validation.
   --  @return Number of fold reports in chronological order.
   function Count (Item : Result) return Natural;

   --  Inspect training size before copying a fold.
   --  @param Item Completed reset validation.
   --  @param Ordinal One-based scheduled fold.
   --  @return Raw candidate count including exclusions.
   --  @exception Constraint_Error Invalid fold.
   function Raw_Count (Item : Result; Ordinal : Positive) return Natural;

   --  Read an independent copy, including complete ranking evidence.
   --  @param Item Completed validation.
   --  @param Ordinal One-based chronological fold number.
   --  @return Owned report that may outlive Item.
   --  @exception Constraint_Error Ordinal is outside the result.
   function Fold_At (Item : Result; Ordinal : Positive) return Fold_Report;

   --  Read a completed fold's training and testing evidence without copying its ranking.
   --  @param Item Completed validation.
   --  @param Ordinal One-based chronological fold number.
   --  @param Process Synchronous borrowed visitor; called once if evaluated,
   --    otherwise not at all. Exceptions propagate unchanged.
   --  @exception Constraint_Error Ordinal is outside the result.
   procedure Visit_Evaluation
     (Item : Result; Ordinal : Positive; Process : not null access procedure (Runs : Evaluation));

   --  Read the versioned validation identity for plan and ordered folds.
   --  @param Item Completed validation.
   --  @return Lowercase SHA-256, excluding timing and worker policy.
   function Identity (Item : Result) return Optimization.Digest;

private
   --  Fold reports indexed by fold ordinal.
   package Reports is new Ada.Containers.Vectors (Positive, Fold_Report);

   --  Only `Run_Fixed` and `Run_Account` create a result (unknown
   --  discriminants). They append one report per fold of the plan and set
   --  Digest last inside their extended return, so a caller never receives a
   --  partial result: a failing fold finalizes it and the exception propagates.
   --  @field Data One report per fold in chronological plan order; index I is
   --    fold ordinal I, which `Fold_At` and sensitivity walks rely on.
   --  @field Digest Validation identity: the plan configuration and fold count,
   --    then each fold report's identity in order.
   type Result is limited record
      Data : Reports.Vector;
      Digest : Optimization.Digest;
   end record;
end Market.Validation.Walk_Forward;
