--  SPDX-License-Identifier: Apache-2.0

with Ada.Finalization;
with Ada.Containers.Vectors;
with Market.Backtest.Money;
with Market.Validation.Intraday.Windows;
with Market.Backtest.Performance;
with Market.Replay.Intraday;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Strategies.Intraday;

generic
package Market.Validation.Intraday.Holdouts.Continuous is
   --  One funded ledger, sequential replacements. Borrow results serially; only the
   --  training sweep can dispatch workers. Failures abort the whole run.

   --  Inclusive cumulative ceilings independent of per-fold Budget.
   type Ceilings is record
      --  Maximum scheduled folds. A fold without an eligible winner raises Selection_Failure.
      Folds : Natural := 1_024;
      --  Raw training candidates plus one reserved test per fold.
      Evaluations : Natural := 262_208;
      --  Ranking rows plus one report per scheduled fold.
      Retained_Rows : Natural := 262_208;
      --  Series times scheduled releases including missing and warm-up.
      Slot_Releases : Natural := 268_435_456;
      --  Independent ceiling for each holdout including its reserved test.
      Per_Fold : Budget := (others => <>);
      --  Raw candidates across all sweeps before exclusions.
      Candidates : Natural := 262_144;
      --  Training slot work including source warm-up.
      Training : Natural := 268_435_456;
      --  Isolated strategy warm-up slots across replacements.
      Warm_Up : Natural := 16_777_216;
      --  Evaluation slots, missing or present.
      Live : Natural := Replay.Intraday.Max_Slots;
      --  Cells, opening records, boundary positions and possible retirements.
      Records : Natural := 8_388_608;
      --  Financial releases (one valuation per release).
      Valuations : Natural := Replay.Intraday.Max_Releases;
   end record;

   --  Empty, excluded or filtered ranking; diagnostic identifies the fold.
   Selection_Failure : exception;

   --  Detached instrument state at one side of a lifecycle.
   type State is record
      --  Shares, USD ticks, and ledger-relative target origins.
      Holding : Backtest.Intraday.Portfolios.Position;
      --  Last live closing mark with ledger provenance, or absent.
      Mark : Backtest.Intraday.Portfolios.Closing_Mark;
      --  Whether this unresolved origin encountered cash refusal.
      Deferred : Boolean;
   end record;
   --  Canonical instrument order, indexed from one.
   package States is new Ada.Containers.Vectors (Positive, State);

   --  Exact differences between the economic entry and exit states.
   type Activity is record
      --  Incremental net profit in USD ticks.
      Net_Profit : Backtest.Money.Amount := 0;
      --  Incremental commissions in USD ticks.
      Commissions : Backtest.Money.Amount := 0;
      --  Incremental slippage in USD ticks.
      Slippage : Backtest.Money.Amount := 0;
      --  Incremental buy notional in USD ticks.
      Buy_Notional : Backtest.Money.Amount := 0;
      --  Incremental sell notional in USD ticks.
      Sell_Notional : Backtest.Money.Amount := 0;
      --  Incremental buys count.
      Buys : Natural := 0;
      --  Incremental sells count.
      Sells : Natural := 0;
      --  Incremental cash deferrals count.
      Cash_Deferrals : Natural := 0;
      --  Incremental missing openings count.
      Missing_Openings : Natural := 0;
      --  Incremental intentions count.
      Intentions : Natural := 0;
      --  Incremental stale held count.
      Stale_Held : Natural := 0;
      --  Incremental stale flat count.
      Stale_Flat : Natural := 0;
   end record;

   --  Successful lifecycle and its training-only evidence.
   type Fold is record
      --  One-based replacement number.
      Ordinal : Positive;
      --  Inclusive source coordinates, including both histories.
      Geometry : Windows.Fold;
      --  All metrics, exclusions, reasons, policy and experiment identities.
      Ranking : Optimization.Intraday_Analysis.Selection;
      --  First eligible row in objective and raw ordinal order.
      Winner : Sweep.Candidate;
      --  Total grid size before exclusions.
      Raw : Natural;
      --  Simulated training candidates.
      Executed : Natural;
      --  Candidates excluded before simulation.
      Excluded : Natural;
      --  Ranked training candidates.
      Eligible : Natural;
      --  Effective native workers; zero denotes sequential.
      Workers : Natural;
      --  Training slice digest.
      Training_ID : Optimization.Digest;
      --  Warm-up plus evaluation slice digest.
      Lifecycle_ID : Optimization.Digest;
      --  Training selection-v2 digest.
      Selection_ID : Optimization.Digest;
      --  Cumulative released prefix after retiring the previous targets.
      Entry_Stats : Backtest.Intraday.Portfolios.Boundary;
      --  Cumulative released prefix before retiring this fold's targets.
      Exit_Stats : Backtest.Intraday.Portfolios.Boundary;
      --  Opening balances before the first opening, in USD ticks.
      Opening : Backtest.Intraday.Portfolios.Balances;
      --  Final marked balances after the last publication.
      Closing : Backtest.Intraday.Portfolios.Balances;
      --  Positions after prior target retirement.
      Incoming : States.Vector;
      --  Positions including final targets before any retirement.
      Outgoing : States.Vector;
      --  Fold differences, not cumulative counts.
      Changes : Activity;
      --  Net equity change divided by entry equity; absent at zero.
      Period_Return : Backtest.Performance.Metric;
      --  Unresolved outgoing origins retired before the next strategy.
      Cancelled : Natural := 0;
      --  True only after successful Finish.
      Completed : Boolean := False;
   end record;

   --  Owns its journal. Rankings may be shared with the other scenarios of one cost-sensitivity
   --  experiment and are released with their last owner.
   type Result (<>) is limited private;

   --  Train fixed strategies, then replay the winner once per fold.
   --  Training and lifecycle failures abort without a partial report.
   --  @param Input Immutable source borrowed until all workers join.
   --  @param Split Adjacent geometry passed to Windows.Generate: Gap is zero and, except for
   --  Fixed_Holdout, Step equals Testing.
   --  @param Values Typed training axes, stable throughout the call.
   --  @param Source Strategy version and admission provenance.
   --  @param Settings Initial capital and execution terms for every run.
   --  @param Rate Trading sessions per year for performance.
   --  @param Rules Inclusive training filters only.
   --  @param By Ordered training objectives with ordinal tie-break.
   --  @param Create Fresh strategy factory from frozen Item and Finance.
   --  @param Limits Cumulative raw work ceilings.
   --  @param Execution Sequential or capacity-bounded training policy.
   --  @return Owned ledger and rankings; no partial result on failure.
   --  @exception Selection_Failure No eligible winner.
   --  @exception Execution_Failure Training or strategy failure.
   --  @exception Invalid_Plan Invalid split, nonzero Gap, Step other than Testing, or a fold whose
   --  last release is not available strictly before the next fold's first opening.
   --  @exception Invalid_Configuration Invalid ranking or filter (Optimization.Intraday_Analysis),
   --  or invalid capital, model or series (Market.Backtest), before training.
   --  @exception Invalid_Metric (Optimization.Intraday_Analysis) Nonfinite ratio bound in a filter.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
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
   --  Training and lifecycle failures abort without a partial report.
   --  @param Input Immutable source borrowed until all workers join.
   --  @param Split Adjacent geometry passed to Windows.Generate: Gap is zero and, except for
   --  Fixed_Holdout, Step equals Testing.
   --  @param Values Typed training axes, stable throughout the call.
   --  @param Source Strategy version and admission provenance.
   --  @param Settings Initial capital and execution terms for every run.
   --  @param Rate Trading sessions per year for performance.
   --  @param Rules Inclusive training filters only.
   --  @param By Ordered training objectives with ordinal tie-break.
   --  @param Create Fresh strategy factory from frozen Item and Finance.
   --  @param Limits Cumulative raw work ceilings.
   --  @param Execution Sequential or capacity-bounded training policy.
   --  @return Owned ledger and rankings; no partial result on failure.
   --  @exception Selection_Failure No eligible winner.
   --  @exception Execution_Failure Training or strategy failure.
   --  @exception Invalid_Plan Invalid split, nonzero Gap, Step other than Testing, or a fold whose
   --  last release is not available strictly before the next fold's first opening.
   --  @exception Invalid_Configuration Invalid ranking or filter (Optimization.Intraday_Analysis),
   --  or invalid capital, model or series (Market.Backtest), before training.
   --  @exception Invalid_Metric (Optimization.Intraday_Analysis) Nonfinite ratio bound in a filter.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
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

   --  Inspect completed evidence.
   --  @param Item Completed validation.
   --  @return Number of completed folds.
   function Count (Item : Result) return Positive;

   --  Inspect completed evidence.
   --  @param Item Completed validation.
   --  @return Actual reservations of this result; Per_Fold contains
   --  component maxima. A frozen cost-sensitivity replay reports zero
   --  candidates and training slots and one evaluation and retained row
   --  per fold, plus its own live, warm-up, valuation and record work.
   function Workload (Item : Result) return Ceilings;

   --  Inspect completed evidence.
   --  @param Item Completed validation.
   --  @return Complete validation digest.
   function Identity (Item : Result) return Optimization.Digest;

   --  Inspect completed evidence.
   --  @param Item Completed validation.
   --  @return Digest of Write_Trace bytes.
   function Trace_ID (Item : Result) return Optimization.Digest;

   --  Inspect completed evidence.
   --  @param Item Completed validation.
   --  @return Total unresolved targets retired before EOF.
   function Cancellations (Item : Result) return Natural;

   --  Inspect completed evidence.
   --  @param Item Completed validation.
   --  @param Ordinal One-based fold.
   --  @return Owned copy of completed fold evidence.
   --  @exception Constraint_Error Invalid index.
   function Fold_At (Item : Result; Ordinal : Positive) return Fold;

   --  Inspect completed evidence.
   --  @param Item Completed validation.
   --  @param Ordinal One-based fold.
   --  @return Raw training count without copying the ranking.
   --  @exception Constraint_Error Invalid index.
   function Raw_Count (Item : Result; Ordinal : Positive) return Natural;

   --  Inspect completed evidence.
   --  @param Item Completed validation.
   --  @param Sequence Evaluation-only ledger release.
   --  @return Ordinal owning this evaluation release.
   --  @exception Constraint_Error Invalid index.
   function Fold_Of (Item : Result; Sequence : Positive) return Positive;

   --  Inspect completed evidence.
   --  @param Item Completed validation.
   --  @param Ordinal One-based fold.
   --  @param Slot One-based instrument.
   --  @return True for an unresolved target retired at this exit; inspect Outgoing for details.
   --  @exception Constraint_Error Invalid index.
   function Cancelled_At (Item : Result; Ordinal : Positive; Slot : Positive) return Boolean;

   --  Borrow synchronously without replaying any strategy.
   --  @param Item Completed validation.
   --  @param Process Read-only visitor; exceptions propagate.
   procedure Visit_Portfolio (Item : Result; Process : not null access procedure
                                (Ledger : Backtest.Intraday.Portfolios.Result));

   --  Stream length-framed evidence; sink errors leave the result reusable.
   --  @param Item Completed validation.
   --  @param Write Synchronous byte sink, in canonical order.
   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String));

   --  Aggregate fold outcomes and both uninterrupted performance clocks.
   --  @field Folds Count of successful replacement lifecycles.
   type Summary (Folds : Positive) is record
      --  Whole-run release and session statistics including initial equity.
      Performance : Backtest.Intraday.Performance.Summary;
      --  Final balances and cumulative counters including unresolved targets.
      Financial : Backtest.Intraday.Portfolios.Statistics;
      --  Positive net changes.
      Profitable : Natural := 0;
      --  Negative net changes.
      Losing : Natural := 0;
      --  Exactly flat folds.
      Unchanged : Natural := 0;
      --  Nonzero entry denominators.
      Return_Coverage : Natural := 0;
      --  Number of parameter identities selected.
      Distinct : Natural := 0;
      --  Adjacent changes in parameter identity.
      Parameter_Changes : Natural := 0;
      --  Total retired unresolved targets.
      Cancelled : Natural := 0;
   end record;

   --  Count repeated selections without rerunning any strategy.
   --  @param Item Completed validation.
   --  @param Parameter_ID Canonical parameter digest.
   --  @return Number of winning folds, possibly zero.
   function Frequency (Item : Result; Parameter_ID : Optimization.Digest) return Natural;

   --  Reconcile fold totals with the journal.
   --  @param Item Completed validation.
   --  @return Continuous performance, never averaged across folds.
   --  @exception Execution_Failure Inconsistent financial evidence.
   function Describe (Item : Result) return Summary;
private
   --  Training-only evidence for one fold. No replay, ledger or strategy survives.
   type Selection is record
      --  Inclusive source coordinates, including both histories.
      Geometry : Windows.Fold;
      --  All metrics, exclusions, reasons, policy and experiment identities.
      Ranking : Optimization.Intraday_Analysis.Selection;
      --  First eligible row in objective and raw ordinal order.
      Winner : Sweep.Candidate;
      --  Raw, simulated, excluded and ranked candidates, and effective workers.
      Raw, Executed, Excluded, Eligible, Workers : Natural;
      --  Training slice and selection-v2 digests, respectively.
      Training_ID, Selection_ID : Optimization.Digest;
   end record;
   --  Chronological selections indexed by fold ordinal.
   package Selections is new Ada.Containers.Vectors (Positive, Selection);
   --  Manually reference-counted immutable schedule. Owners are acquired and
   --  released only on the calling task; training workers never see it.
   type Frozen_Schedule is record
      --  Number of results holding this schedule.
      Owners : Positive := 1;
      --  Baseline selections in chronological order.
      Data : Selections.Vector;
      --  Admitted source replay and minute plan digests, respectively.
      Replay_ID, Plan_ID : Optimization.Digest;
   end record;
   --  Shared by the baseline and every frozen replay of it.
   type Schedule_Access is access Frozen_Schedule;

   --  Placeholder prefix replaced by the first inspection of each lifecycle.
   No_Boundary : constant Backtest.Intraday.Portfolios.Boundary :=
     (Releases | Expected | Present | Missing_Openings | Intentions | Buys | Sells | Cash_Deferrals |
      Unresolved | Stale_Held | Stale_Flat => 0, Final => (others => <>), Net_Profit => 0);

   --  Financial evidence of one lifecycle, owned by exactly one result.
   type Lifecycle is record
      --  Warm-up plus evaluation slice digest, set after successful Finish.
      Lifecycle_ID : Optimization.Digest := (others => ' ');
      --  Cumulative prefix after prior retirement and before this retirement.
      Entry_Stats, Exit_Stats : Backtest.Intraday.Portfolios.Boundary := No_Boundary;
      --  Opening and closing balances in USD ticks.
      Opening, Closing : Backtest.Intraday.Portfolios.Balances;
      --  Positions after prior retirement and before this retirement.
      Incoming, Outgoing : States.Vector;
      --  Fold differences, not cumulative counts.
      Changes : Activity;
      --  Net equity change divided by entry equity; absent at zero.
      Period_Return : Backtest.Performance.Metric;
      --  Unresolved outgoing origins retired before the next strategy.
      Cancelled : Natural := 0;
      --  True only after successful Finish.
      Completed : Boolean := False;
   end record;
   --  Owned lifecycle evidence, indexed by fold ordinal.
   package Rows is new Ada.Containers.Vectors (Positive, Lifecycle);
   --  Sole owning pointer to the limited portfolio.
   type Ledger_Access is access Backtest.Intraday.Portfolios.Result;
   --  Data owns lifecycle snapshots, Frozen references shared selections and
   --  Ledger owns the journal. Trace and ID cache financial and validation
   --  digests. Charge records admission, Rate is sessions/year, Cancelled
   --  counts retirements. Training_Time and Total_Time are optional measured
   --  wall seconds for training and for the whole run; never hashed.
   type Result is new Ada.Finalization.Limited_Controlled with record
      Data : Rows.Vector;
      Frozen : Schedule_Access;
      Ledger : Ledger_Access;
      Trace, ID : Optimization.Digest;
      Charge : Ceilings := (Per_Fold => (others => 0), others => 0);
      Rate : Backtest.Intraday.Performance.Frequency;
      Cancelled : Natural := 0;
      Training_Time, Total_Time : Duration := 0.0;
   end record;
   --  Release the portfolio and schedule reference even after incomplete construction.
   --  @param Item Result at end of lifetime.
   overriding procedure Finalize (Item : in out Result);

   --  Shared validation driver. Without Frozen, train every fold and create a
   --  new schedule. With Frozen, perform no training or ranking: reuse its
   --  winners and geometry and share ownership. Cumulative admission of the
   --  whole experiment is the caller's duty; a frozen run still records its
   --  own Workload (no candidates or training slots, one evaluation and one
   --  retained row per fold, plus its live, warm-up, valuation and record work).
   --  @param Input Immutable admitted source borrowed until return.
   --  @param Split Geometry, ignored when Frozen is present.
   --  @param Values Typed axes, never enumerated when Frozen is present.
   --  @param Settings Effective portfolio settings passed to every factory.
   --  @param Rate Trading sessions per year.
   --  @param Rules Training filters, ignored when Frozen is present.
   --  @param By Training objectives, ignored when Frozen is present.
   --  @param Limits Cumulative ceilings; a frozen run charges only live work,
   --  which the baseline admission already covered.
   --  @param Policy Training execution policy.
   --  @param Train Training sweep; required unless Frozen is present.
   --  @param Fixed Fixed-share factory, exclusive with Aware.
   --  @param Aware Account-aware factory, exclusive with Fixed.
   --  @param Frozen Completed baseline schedule, or null.
   --  @param Measure Record wall durations outside identities.
   --  @return Owned result; no partial result on failure.
   function Run
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration; Values : Sweep.Axes;
      Settings : Backtest.Intraday.Portfolios.Configuration; Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters; By : Optimization.Intraday_Analysis.Objectives;
      Limits : Ceilings; Policy : Optimization.Execution_Policy;
      Train : access function
        (Data : not null access constant Replay.Intraday.Snapshot; Cap : Optimization.Budget) return Sweep.Experiment;
      Fixed : access function (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
        return Strategies.Intraday.Strategy'Class;
      Aware : access function (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
        return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Frozen : Schedule_Access := null; Measure : Boolean := False) return Result;

   --  Validate adjacency and charge one training campaign and one lifecycle per fold.
   --  @param Input Admitted source.
   --  @param Split Effective geometry.
   --  @param Schedule Plan generated from Split.
   --  @param Cap Ceilings to enforce.
   --  @param Finance Effective portfolio settings.
   --  @param N Raw candidates per fold.
   --  @param Policy Training execution policy, checked per sweep.
   --  @param Training False for a frozen replay: charge zero candidates and
   --  training slots and skip the capacity check; live work is unchanged.
   --  @return Exact reservation.
   --  @exception Limit_Exceeded A ceiling would be exceeded.
   --  @exception Invalid_Plan Gap, step or live tie at a transition.
   function Admit (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration; Schedule : Windows.Plan;
                   Cap : Ceilings; Finance : Backtest.Intraday.Portfolios.Configuration; N : Natural;
                   Policy : Optimization.Execution_Policy; Training : Boolean := True) return Ceilings;

   --  Identify a frozen schedule without any financial outcome.
   --  @param Item Completed baseline or frozen result.
   --  @return market-validation-minute-frozen-schedule-v1 digest.
   function Schedule_Digest (Item : Result) return Optimization.Digest;
end Market.Validation.Intraday.Holdouts.Continuous;
