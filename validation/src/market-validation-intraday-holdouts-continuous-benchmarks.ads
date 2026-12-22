--  SPDX-License-Identifier: Apache-2.0

private with Ada.Containers.Vectors;
private with Ada.Finalization;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Collection;
with Market.Validation.Sensitivity;

generic
package Market.Validation.Intraday.Holdouts.Continuous.Benchmarks is
   --  Compare one completed continuous validation with one executable
   --  passive investment funded once across the whole held-out interval.
   --  The completed active ledger is borrowed, never replayed: no training
   --  sweep, candidate evaluation, strategy factory or strategy callback
   --  runs. Exactly one passive portfolio runs per successful comparison,
   --  through Market.Backtest.Intraday.Benchmarks.Compare, whose relative
   --  analysis supplies every whole-run statistic. Fold reports partition
   --  both ledgers at the active replacement boundaries; they never reset
   --  passive cash, holdings, cost basis, marks or pending targets.
   --  Money counts exact USD ticks of 0.00000001 (Backtest.Money.Amount);
   --  ratios are approximate dimensionless fractions; absence is never zero.
   --  A comparison is independent of the validation, the replay and the
   --  definition after return. Different comparisons may run concurrently
   --  on different tasks over immutable inputs; serialize calls that borrow
   --  the same validation result with anything that finalizes it.

   --  Existing passive policy definitions and execution evidence.
   package Passive renames Backtest.Intraday.Benchmarks;
   --  Existing paired release and session analysis.
   package Relative renames Backtest.Intraday.Performance.Relative;
   --  Exact signed USD tick differences, wide enough for any two amounts.
   subtype Exact_Change is Validation.Sensitivity.Exact_Change;
   --  Nonnegative admission units, checked against overflow.
   subtype Work_Count is Validation.Sensitivity.Work_Count;

   --  Inclusive ceilings checked before the passive portfolio starts.
   type Limits is record
      --  Passive scheduled releases including warm-up.
      Scheduled : Work_Count := Replay.Intraday.Max_Releases;
      --  Passive scheduled releases times passive instrument slots.
      Slots : Work_Count := Replay.Intraday.Max_Slots;
      --  Paired evaluation rows (one per active evaluation release).
      Evaluations : Work_Count := Replay.Intraday.Max_Releases;
      --  Paired session rows (distinct evaluated trading days).
      Sessions : Work_Count := Replay.Max_Sessions;
      --  Paired evaluation plus session rows.
      Pairs : Work_Count := Replay.Intraday.Max_Releases + Replay.Max_Sessions;
      --  Retained fold reports (one per completed active fold).
      Folds : Work_Count := 1_024;
      --  Retained fold report bytes (Folds times Report_Size).
      Report_Bytes : Work_Count := 16_777_216;
   end record;

   --  Geometry of one prospective comparison, in the units of Limits.
   type Shape is record
      --  Completed active folds.
      Folds : Work_Count;
      --  Passive scheduled releases including warm-up.
      Scheduled : Work_Count;
      --  Passive instrument slots.
      Instruments : Work_Count;
      --  Active evaluation releases.
      Evaluations : Work_Count;
      --  Distinct active evaluated trading days.
      Sessions : Work_Count;
   end record;

   --  Exact reservation in the units of Limits.
   type Charge is record
      --  Retained fold reports.
      Folds : Work_Count := 0;
      --  Passive scheduled releases including warm-up.
      Scheduled : Work_Count := 0;
      --  Passive scheduled releases times instrument slots.
      Slots : Work_Count := 0;
      --  Paired evaluation rows.
      Evaluations : Work_Count := 0;
      --  Paired session rows.
      Sessions : Work_Count := 0;
      --  Paired evaluation plus session rows.
      Pairs : Work_Count := 0;
      --  Fold report bytes, Folds times Report_Size.
      Report_Bytes : Work_Count := 0;
   end record;

   --  Inline bytes of one retained fold report on this target.
   --  @return Positive storage size of Fold_Report in bytes.
   function Report_Size return Work_Count;

   --  Check a shape with checked multiplication and addition. Pure: no
   --  replay, strategy or allocation.
   --  @param Item Prospective geometry.
   --  @param Bounds Inclusive ceilings.
   --  @return Exact reservation.
   --  @exception Limit_Exceeded (Market.Validation) Message
   --  minute_benchmark_overflow for arithmetic overflow, otherwise
   --  minute_benchmark_ followed by the lowercase exceeded Limits field.
   function Reserve (Item : Shape; Bounds : Limits) return Charge;

   --  Exact financial evidence of one side of one fold.
   type Side is record
      --  Carried marked equity after the previous fold's last valuation,
      --  or starting capital for the first fold.
      Entry_Equity : Backtest.Money.Amount := 0;
      --  Marked equity at the fold's last evaluation valuation.
      Exit_Equity : Backtest.Money.Amount := 0;
      --  Exit less entry equity.
      Net_Profit : Backtest.Money.Amount := 0;
      --  Incremental commissions charged at this fold's openings.
      Commissions : Backtest.Money.Amount := 0;
      --  Incremental adverse slippage at this fold's openings.
      Slippage : Backtest.Money.Amount := 0;
      --  Purchases filled at this fold's openings.
      Buys : Natural := 0;
      --  Sales filled at this fold's openings.
      Sells : Natural := 0;
      --  Unaffordable attempts at this fold's openings.
      Cash_Deferrals : Natural := 0;
      --  Absent openings at this fold's evaluation sequences, any slot.
      Missing_Openings : Natural := 0;
      --  Carried closes on held instruments at this fold's valuations.
      Stale_Held : Natural := 0;
      --  Carried closes on flat instruments at this fold's valuations.
      Stale_Flat : Natural := 0;
      --  Net profit divided by entry equity; unavailable at zero entry.
      Period_Return : Backtest.Performance.Metric := (Available => False);
   end record;

   --  Compact owned attribution of one completed active fold. Openings
   --  belong to the fold of their scheduled opening sequence, not of the
   --  release that published before them; valuations belong to the fold
   --  of their evaluation index. Passive warm-up is excluded.
   type Fold_Report is record
      --  One-based active replacement ordinal.
      Ordinal : Positive := 1;
      --  Raw grid ordinal of the frozen training winner.
      Candidate : Positive := 1;
      --  Training slice digest.
      Training_ID : Optimization.Digest := [others => ' '];
      --  Training selection-v2 digest.
      Selection_ID : Optimization.Digest := [others => ' '];
      --  Winner's canonical parameter digest.
      Parameter_ID : Optimization.Digest := [others => ' '];
      --  Winner's configuration digest (parameters, provenance, finance).
      Configuration_ID : Optimization.Digest := [others => ' '];
      --  Active warm-up plus evaluation slice digest.
      Lifecycle_ID : Optimization.Digest := [others => ' '];
      --  First one-based evaluation index shared by both ledgers.
      First_Evaluation : Positive := 1;
      --  Last evaluation index, inclusive.
      Last_Evaluation : Positive := 1;
      --  Trading day of the first evaluation.
      First_Day : Collection.Date := [others => ' '];
      --  Trading day of the last evaluation.
      Last_Day : Collection.Date := [others => ' '];
      --  Distinct trading days in the evaluation range.
      Sessions : Positive := 1;
      --  Active ledger evidence from the original lifecycle.
      Active : Side;
      --  Continuously carried passive ledger evidence.
      Passive : Side;
      --  Active less passive incremental net profit.
      Excess_Profit : Exact_Change := 0;
      --  Active less passive fold return; unavailable unless both are.
      Excess_Return : Backtest.Performance.Metric := (Available => False);
      --  Active unresolved targets retired at this fold's exit.
      Cancelled : Natural := 0;
      --  The single passive target was accepted at a release of this fold.
      Passive_Decided : Boolean := False;
      --  The passive acquisition filled at an opening of this fold.
      Passive_Acquired : Boolean := False;
      --  A passive target was pending at entry; boundaries never retire it.
      Pending_At_Entry : Boolean := False;
      --  A passive target was still pending at exit.
      Pending_At_Exit : Boolean := False;
   end record;

   --  Passive diagnostics outside fold attribution.
   type Diagnostics is record
      --  Passive warm-up releases, excluded from every fold.
      Warm_Up_Releases : Natural := 0;
      --  Absent warm-up openings, counted only in Execution.Account.
      Warm_Up_Missing : Natural := 0;
      --  Fold of the passive decision, or zero for cash or no decision.
      Decision_Fold : Natural := 0;
      --  Fold of the passive acquisition, or zero if none filled.
      Acquisition_Fold : Natural := 0;
   end record;

   --  Optional elapsed seconds, excluded from every identity.
   type Timings is record
      --  True only when requested.
      Measured : Boolean := False;
      --  Folds, clocks, frequencies and limits before any passive start.
      Admission : Duration := 0.0;
      --  Standalone benchmark admission and its one passive execution.
      Passive_Execution : Duration := 0.0;
      --  Relative analysis and benchmark identities.
      Analysis : Duration := 0.0;
      --  Fold attribution, reconciliation and the comparison identity.
      Attribution : Duration := 0.0;
   end record;

   --  Independently owned, limited, immutable comparison. Concurrent reads
   --  are safe until finalization; do not finalize while in use.
   type Comparison (<>) is limited private;

   --  Compare a successfully completed continuous validation with one
   --  explicit passive policy. Admission completes before the passive
   --  portfolio starts: folds, limits, sessions per year, finance and the
   --  complete evaluation clock (day, opening label and Available_At, in
   --  order, including all-missing releases) are checked. Instrument
   --  universe, passive ceiling, warm-up, local sequences and interval
   --  ordinals may differ. No active strategy, factory or training runs.
   --  @param Run Completed result of Run_Fixed, Run_Account or a
   --  Sensitivity scenario (via Sensitivity.Visit); borrowed for the call.
   --  @param Input Admitted passive replay; borrowed for the call.
   --  @param Choice Cash, Fixed_Shares or Allocated_Capital, chosen before
   --  evaluation; the instrument need not be in the active universe.
   --  @param Settings Effective passive finance: capital, commission,
   --  slippage and model equal to the run's; the ceiling may differ.
   --  @param Rate Sessions per year; must equal the run's assumption.
   --  @param Bounds Inclusive admission ceilings.
   --  @param Measure Record Timings (never hashed) when True.
   --  @return Owned comparison; never partial.
   --  @exception Limit_Exceeded (Market.Validation) A ceiling or overflow,
   --  before any passive start.
   --  @exception Incompatible (Relative) Finance, frequency or clock
   --  differ, before any passive start.
   --  @exception Invalid_Definition (Passive) Key absent or shares above
   --  ceiling, before any passive start.
   --  @exception Invalid_Configuration (Backtest) Unsupported passive inputs.
   --  @exception Invalid_Execution_Price (Backtest.Costs) Off-grid price.
   --  @exception Execution_Failure (Backtest) Passive invariant violation
   --  or unreconciled fold attribution (message names the check).
   --  @exception Not_Admitted (Replay) Input is empty.
   function Compare
     (Run : Result; Input : not null access constant Replay.Intraday.Snapshot;
      Choice : Passive.Definition; Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency; Bounds : Limits := (others => <>);
      Measure : Boolean := False) return Comparison;

   --  Count comparisons of this instance, across all tasks, that passed
   --  admission and began the single passive execution (including ones
   --  that later failed). Admission rejections never increment it. This
   --  counts comparisons, not portfolios; Passive.Portfolio_Starts counts
   --  actual passive portfolio runs, process-wide.
   --  @return Count since elaboration.
   function Passive_Executions return Work_Count;

   --  Inspect provenance.
   --  @param Item Completed comparison.
   --  @return Identity of the original continuous validation.
   function Validation_ID (Item : Comparison) return Optimization.Digest;
   --  Inspect provenance.
   --  @param Item Completed comparison.
   --  @return Frozen schedule digest of the original validation.
   function Schedule_ID (Item : Comparison) return Optimization.Digest;
   --  Inspect provenance.
   --  @param Item Completed comparison.
   --  @return Passive benchmark identity (passive trace and definition).
   function Benchmark_ID (Item : Comparison) return Optimization.Digest;
   --  Inspect provenance.
   --  @param Item Completed comparison.
   --  @return Underlying market-benchmark-comparison-minute-v1 identity.
   function Financial_ID (Item : Comparison) return Optimization.Digest;
   --  Inspect provenance.
   --  @param Item Completed comparison.
   --  @return market-validation-minute-benchmark-comparison-v1 identity.
   function Identity (Item : Comparison) return Optimization.Digest;

   --  Inspect execution.
   --  @param Item Completed comparison.
   --  @return Complete passive execution evidence, including both settings.
   function Execution (Item : Comparison) return Passive.Evidence;
   --  Inspect the policy.
   --  @param Item Completed comparison.
   --  @return Original definition, including the complete key if any.
   function Policy_Of (Item : Comparison) return Passive.Definition;
   --  Inspect the annualization assumption.
   --  @param Item Completed comparison.
   --  @return Sessions per year of the original validation.
   function Rate_Of (Item : Comparison) return Backtest.Intraday.Performance.Frequency;
   --  Inspect whole-run statistics without recomputation.
   --  @param Item Completed comparison.
   --  @return Existing relative summary, never derived from folds.
   function Summary_Of (Item : Comparison) return Relative.Comparison;
   --  Inspect a release pair.
   --  @param Item Completed comparison.
   --  @param Index One-based evaluation index.
   --  @return Owned pair.
   --  @exception Constraint_Error Index beyond the evaluation count.
   function Release_At (Item : Comparison; Index : Positive) return Relative.Pair;
   --  Inspect a session pair.
   --  @param Item Completed comparison.
   --  @param Index One-based evaluated trading day.
   --  @return Owned pair.
   --  @exception Constraint_Error Index beyond the session count.
   function Session_At (Item : Comparison; Index : Positive) return Relative.Pair;
   --  Inspect the fold count.
   --  @param Item Completed comparison.
   --  @return Completed active folds, each with one report.
   function Count (Item : Comparison) return Positive;
   --  Inspect one fold.
   --  @param Item Completed comparison.
   --  @param Ordinal One-based fold.
   --  @return Owned compact report.
   --  @exception Constraint_Error Ordinal beyond Count.
   function Fold_At (Item : Comparison; Ordinal : Positive) return Fold_Report;
   --  Inspect passive diagnostics.
   --  @param Item Completed comparison.
   --  @return Warm-up exclusions and decision and acquisition folds.
   function Diagnostics_Of (Item : Comparison) return Diagnostics;
   --  Inspect the admission reservation.
   --  @param Item Completed comparison.
   --  @return Exact charge checked before the passive start.
   function Charge_Of (Item : Comparison) return Charge;
   --  Measure owned storage.
   --  @param Item Completed comparison.
   --  @return Inline and reserved bytes, excluding allocator overhead.
   function Retained_Bytes (Item : Comparison) return Long_Long_Integer;
   --  Inspect optional timings.
   --  @param Item Completed comparison.
   --  @return Elapsed seconds if measured, otherwise zeros.
   function Timings_Of (Item : Comparison) return Timings;

private
   --  Exclusive owner of the standalone benchmark comparison.
   type Benchmark_Access is access Passive.Result;
   --  Fold reports in chronological order.
   package Reports is new Ada.Containers.Vectors (Positive, Fold_Report);
   --  Owns the benchmark result and fold reports; digests are cached.
   type Comparison is new Ada.Finalization.Limited_Controlled with record
      --  Set once, released by Finalize.
      Financial : Benchmark_Access;
      --  One report per fold.
      Folds : Reports.Vector;
      --  Original validation, schedule and new identity, respectively.
      Validation, Schedule, ID : Optimization.Digest := [others => ' '];
      --  Original annualization assumption.
      Rate : Backtest.Intraday.Performance.Frequency := 1;
      --  Warm-up exclusions and passive placement.
      Notes : Diagnostics;
      --  Admission reservation.
      Reserved : Charge;
      --  Optional elapsed seconds.
      Times : Timings;
   end record;
   --  Release the benchmark result, also after failed construction.
   --  @param Item Comparison at end of lifetime.
   overriding procedure Finalize (Item : in out Comparison);
end Market.Validation.Intraday.Holdouts.Continuous.Benchmarks;
