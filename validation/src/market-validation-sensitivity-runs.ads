--  SPDX-License-Identifier: Apache-2.0

private with Ada.Containers.Vectors;
private with Ada.Finalization;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;

generic
   --  The caller's typed strategy encoding and training sweep.
   with package Sweep is new Market.Optimization.Sweeps (<>);
package Market.Validation.Sensitivity.Runs is
   --  Run ordered cost scenarios over fixed typed settings or a baseline-selected
   --  walk-forward plan. Borrow inputs immutably until return. Factories must
   --  construct independent instances; only baseline training can run concurrently.
   --  No full portfolio trace or borrowed execution data survives a simulation.
   --  @formal Sweep Typed settings, canonical encoder and baseline sweep.

   --  Existing validation instance used once for the entire baseline plan.
   package Baseline is new Walk_Forward (Sweep);

   --  Outcome availability, not a classification of financial performance.
   type Status is (
      --  The baseline training selection had no eligible winner.
      No_Eligible_Candidate,
      --  A successful simulation, including a run with no fills.
      Evaluated);

   --  An owned outcome or explicit no-winner row.
   --  @field State Whether the outcome has financial data.
   type Outcome (State : Status := No_Eligible_Candidate) is record
      --  One-based ordinal in the caller's scenario set.
      Scenario : Positive;
      --  One-based chronological fold; zero for a standalone experiment.
      Fold : Natural;
      --  Stable scenario definition including its display-only label.
      Definition : Scenarios.Scenario;
      --  Complete effective portfolio settings.
      Settings : Backtest.Portfolios.Configuration;
      --  Admitted scoped replay digest, including test warm-up.
      Replay_ID : Optimization.Digest;
      --  Canonical scoped opening schedule digest.
      Opening_ID : Optimization.Digest;
      --  Versioned row identity. Includes baseline fold evidence (and indirectly
      --  its training metric evidence) for a walk; excludes stress metrics.
      Identity : Optimization.Digest;
      case State is
         when Evaluated =>
            --  Same typed parameter identity as the sweep; invariant within a fold.
            Parameter_ID : Optimization.Digest;
            --  Exact starting equity on the USD monetary grid.
            Starting_Equity : Backtest.Money.Amount;
            --  Owned exact execution/accounting summary and optional analytical metrics.
            Report : Backtest.Portfolios.Report;
            --  SHA-256 of the completed portfolio trace bytes.
            Trace : Optimization.Digest;
            --  Scenario minus the corresponding evaluated baseline; baseline compares to itself.
            Versus_Baseline : Comparison;
         when No_Eligible_Candidate => null;
      end case;
   end record;

   --  Owned in-order rows, either one fold across scenarios or one scenario across folds.
   type Outcomes is array (Positive range <>) of Outcome;

   --  Cumulative admission charges and optional monotonic timing observations.
   type Statistics is record
      --  Raw baseline training evaluations charged, including excluded candidates.
      Training_Evaluations : Work_Count := 0;
      --  Potential baseline tests, including no-winner folds; one for standalone.
      Baseline_Tests : Work_Count := 0;
      --  Potential additional simulations, including no-winner folds.
      Stress_Tests : Work_Count := 0;
      --  Charged slot-releases, including warm-up and unevaluated runs.
      Slot_Releases : Work_Count := 0;
      --  Charged summary rows, including baseline fold and raw ranking rows.
      Retained_Rows : Work_Count := 0;
      --  Total wall seconds in baseline training sweeps; zero unless measured.
      Training_Seconds : Duration := 0.0;
      --  Wall seconds for sequential nonbaseline simulation and extraction; zero unless measured.
      Stress_Seconds : Duration := 0.0;
   end record;

   --  Complete standalone report. Serialize access; finalization releases rows.
   type Result (<>) is limited private;

   --  Complete chronological report with owned baseline training evidence.
   --  Serialize access; finalization releases rows and the baseline report.
   type Walk_Result (<>) is limited private;

   --  Run a fresh fixed-share strategy for each scenario, baseline first.
   --  @param Input Borrowed admitted replay, possibly with warm-up.
   --  @param Schedule Borrowed modeled opening for each scoped release.
   --  @param Item Frozen typed strategy parameters. Training admission is not called.
   --  @param Source Declared deterministic implementation and encoding version.
   --  @param Settings Common finance assumptions; cost fields are replaced.
   --  @param Costs Ordered admitted cost definitions and explicit baseline.
   --  @param Limits Explicit cumulative admission bounds.
   --  @param Create Fresh strategy factory receiving effective settings; no reentry.
   --  @param Measure Collect monotonic stress timing outside identities.
   --  @return Owned report in scenario order.
   --  @exception Limit_Exceeded Cumulative scenario, evaluation, work or row limit exceeded.
   --  @exception Candidate_Failure (Sweep) Factory, simulation or extraction failed; no partial result.
   --  @exception Invalid_Definition (Sweep) Malformed canonical parameters or provenance.
   --  @exception Invalid_Configuration (Market.Backtest) Invalid common finance or opening inputs.
   function Run_Fixed
     (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Item : Sweep.Parameters; Source : Sweep.Provenance; Settings : Backtest.Portfolios.Configuration;
      Costs : Scenarios.Scenario_Set; Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration) return Strategies.Strategy'Class;
      Measure : Boolean := False) return Result;

   --  Same admission, ownership and failure contracts as Run_Fixed, with account feedback.
   --  @param Input Borrowed admitted replay, possibly with warm-up.
   --  @param Schedule Borrowed modeled opening for each scoped release.
   --  @param Item Frozen typed strategy parameters; no call to training admission.
   --  @param Source Declared deterministic implementation and encoding version.
   --  @param Settings Common finance assumptions; cost fields are replaced.
   --  @param Costs Ordered admitted cost definitions and explicit baseline.
   --  @param Limits Explicit cumulative admission bounds.
   --  @param Create Fresh account-aware strategy factory receiving effective settings; no reentry.
   --  @param Measure Collect monotonic stress timing outside identities.
   --  @return Owned report in scenario order.
   function Run_Account
     (Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Item : Sweep.Parameters; Source : Sweep.Provenance; Settings : Backtest.Portfolios.Configuration;
      Costs : Scenarios.Scenario_Set; Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration)
         return Backtest.Portfolios.Account_Strategy'Class;
      Measure : Boolean := False) return Result;

   --  Run baseline validation once; stress only the frozen winners on held-out replays.
   --  @param Input Borrowed admitted source replay.
   --  @param Schedule Borrowed modeled opening per source release.
   --  @param Windows_Of Explicit chronological geometry and test warm-up.
   --  @param Values Typed training axes, unchanged across folds.
   --  @param Source Declared deterministic implementation, encoding and admission provenance.
   --  @param Settings Common finance assumptions; cost fields are replaced.
   --  @param Costs Ordered admitted cost definitions and explicit baseline.
   --  @param Filters Baseline training eligibility filters only.
   --  @param Objectives Baseline training ranking objectives only.
   --  @param Limits Cumulative bounds for training, baseline tests and all potential stresses.
   --  @param Create Fresh strategy factory receiving effective settings; may overlap in parallel training.
   --  @param Execution Execution policy for baseline training only.
   --  @param Measure Collect monotonic timings outside identities.
   --  @return Owned baseline evidence and every fold/scenario row.
   --  @exception Limit_Exceeded A cumulative or inherited validation limit would be exceeded.
   --  @exception Candidate_Failure (Sweep) Unexpected callback, simulation or extraction failure;
   --     no partial result. Baseline validation preflight errors also propagate,
   --     including `Invalid_Execution_Policy` and the other exceptions of
   --     `Walk_Forward.Run_Fixed`.
   function Walk_Fixed
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Portfolios.Configuration; Costs : Scenarios.Scenario_Set;
      Filters : Optimization.Analysis.Filters; Objectives : Optimization.Analysis.Objectives;
      Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration) return Strategies.Strategy'Class;
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Walk_Result;

   --  Same frozen selection, admission and failure contracts as Walk_Fixed, with account feedback.
   --  @param Input Borrowed admitted source replay.
   --  @param Schedule Borrowed modeled opening per source release.
   --  @param Windows_Of Explicit chronological geometry and test warm-up.
   --  @param Values Typed baseline training axes.
   --  @param Source Declared deterministic implementation, encoding and admission provenance.
   --  @param Settings Common finance assumptions; cost fields are replaced.
   --  @param Costs Ordered admitted cost definitions and explicit baseline.
   --  @param Filters Baseline training eligibility filters only.
   --  @param Objectives Baseline training ranking objectives only.
   --  @param Limits Cumulative bounds for training, baseline tests and all potential stresses.
   --  @param Create Fresh account strategy factory receiving effective settings; may overlap in training.
   --  @param Execution Execution policy for baseline training only.
   --  @param Measure Collect monotonic timings outside identities.
   --  @return Owned baseline evidence and every fold/scenario row.
   function Walk_Account
     (Input : Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Windows_Of : Windows.Configuration; Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Portfolios.Configuration; Costs : Scenarios.Scenario_Set;
      Filters : Optimization.Analysis.Filters; Objectives : Optimization.Analysis.Objectives;
      Limits : Budget;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Portfolios.Configuration)
         return Backtest.Portfolios.Account_Strategy'Class;
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Walk_Result;

   --  Copy all standalone outcomes in scenario order.
   --  @param Item Completed standalone report.
   --  @return Independent rows starting at index one.
   function Rows_Of (Item : Result) return Outcomes;

   --  Copy one fold's outcomes in scenario order.
   --  @param Item Completed chronological report.
   --  @param Fold One-based chronological fold position.
   --  @return Independent rows starting at index one, including no-winner rows.
   --  @exception Constraint_Error Fold is outside the report.
   function Rows_Of (Item : Walk_Result; Fold : Positive) return Outcomes;

   --  Copy one scenario's outcomes in chronological order.
   --  @param Item Completed chronological report.
   --  @param Scenario One-based position in the scenario set.
   --  @return Independent rows starting at index one, including no-winner rows.
   --  @exception Constraint_Error Scenario is outside the report.
   function Scenario_Rows (Item : Walk_Result; Scenario : Positive) return Outcomes;

   --  Copy baseline selection and held-out evidence, including typed parameters.
   --  @param Item Completed chronological report.
   --  @param Fold One-based chronological fold position.
   --  @return Independent original baseline fold record.
   --  @exception Constraint_Error Fold is outside the report.
   function Baseline_Fold (Item : Walk_Result; Fold : Positive) return Baseline.Fold_Report;

   --  Read the original baseline validation identity.
   --  @param Item Completed chronological report.
   --  @return Unchanged digest of the existing validation run.
   function Baseline_ID (Item : Walk_Result) return Optimization.Digest;

   --  Read the baseline ordinal.
   --  @param Item Completed standalone report.
   --  @return One-based baseline scenario position.
   function Baseline_Ordinal (Item : Result) return Positive;

   --  Read the baseline ordinal.
   --  @param Item Completed chronological report.
   --  @return One-based baseline scenario position in every fold.
   function Baseline_Ordinal (Item : Walk_Result) return Positive;

   --  Count chronological folds.
   --  @param Item Completed chronological report.
   --  @return Scheduled fold count, including no-winner folds.
   function Fold_Count (Item : Walk_Result) return Positive;

   --  Read the completed standalone identity.
   --  @param Item Completed standalone report.
   --  @return Versioned digest excluding labels, timing, limits and approximate metrics.
   function Identity (Item : Result) return Optimization.Digest;

   --  Read the completed chronological identity.
   --  @param Item Completed chronological report.
   --  @return Versioned digest incorporating the original validation identity (and therefore
   --    its training metric evidence), but no stress metrics, labels or profiling.
   function Identity (Item : Walk_Result) return Optimization.Digest;

   --  Read cumulative charges and optional timing.
   --  @param Item Completed standalone report.
   --  @return Copy of the admission and timing statistics.
   function Profile (Item : Result) return Statistics;

   --  Read cumulative charges and optional timing.
   --  @param Item Completed chronological report.
   --  @return Copy of the admission and timing statistics.
   function Profile (Item : Walk_Result) return Statistics;

private
   --  Outcome rows of a report.
   package Rows is new Ada.Containers.Vectors (Positive, Outcome);

   --  A standalone report, or the stress matrix of a walk. Rows are stored
   --  fold-major: the row of scenario S in fold F is element
   --  `(F - 1) * Width + S`; a standalone report is one fold. Only the
   --  package's run functions create one (unknown discriminants), and they set
   --  ID and Charge after the last row.
   --  @field Data Width rows per fold, in scenario order.
   --  @field Base Ordinal of the baseline scenario.
   --  @field Width Number of scenarios.
   --  @field ID Report identity, framed from every row identity in order.
   --  @field Charge Admission charges and optional timing.
   type Result is limited record
      Data : Rows.Vector;
      Base, Width : Positive;
      ID : Optimization.Digest;
      Charge : Statistics;
   end record;

   --  `Baseline.Result` is limited with unknown discriminants, so it cannot
   --  be a component; a walk owns it through this pointer.
   type Baseline_Pointer is access Baseline.Result;

   --  A chronological stress walk. `Walk` allocates Original inside its
   --  extended return, before the first stress run, so Original is non-null
   --  in every object a caller receives and the accessors dereference it
   --  without a check. `Finalize` frees it, also when `Walk` raises after
   --  allocating it. `Walk` builds Matrix from its own `Windows.Generate`
   --  call with the request and fold limit that the original validation
   --  used; the plan is deterministic, so `Fold_Count` (read from Original)
   --  times Width is the number of rows.
   --  @field Original The chronological validation whose winners are stressed.
   --  @field Matrix Fold-major stress rows, identity and charges.
   type Walk_Result is new Ada.Finalization.Limited_Controlled with record
      Original : Baseline_Pointer;
      Matrix : Result;
   end record;

   --  Frees Original; a null pointer (the baseline run failed) is ignored.
   --  @param Item Walk being finalized.
   overriding procedure Finalize (Item : in out Walk_Result);
end Market.Validation.Sensitivity.Runs;