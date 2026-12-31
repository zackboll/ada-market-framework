--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance;
with Market.Validation.Regimes.Analysis;
with Market.Backtest.Intraday.Portfolios;
with Market.Validation.Statistics;

package Market.Validation.Intraday.Regimes.Analysis is
   --  Descriptive attribution from completed ledgers or comparisons only.
   --  Results own their evidence. Serialize access to each result and input.

   --  Exact signed quanta and arithmetic distributions use the daily types.
   package Base renames Daily.Analysis;
   --  Disconnected USD sums in 1e-8 quanta, not bounded by native money.
   subtype Sum is Base.Sum;
   --  Reuse daily limits: Source bounds ledger releases including warm-up
   --  or compared evaluations; Evaluation bounds session assignments,
   --  Buckets requires seven, Episodes includes any unrecovered drawdown.
   subtype Limits is Base.Limits;
   --  Daily distribution record (fractional units, not annualized). Here the
   --  mean and sample deviation come from exact signed return fractions, each
   --  truncated toward zero at 168 decimal places before integer summation.
   --  Cancellation and near-equal returns therefore survive rounding: the
   --  deviation is zero only for exactly equal returns. A mean that
   --  truncation cannot tell from zero (about 1E-168) is reported as zero. Mean lies within Worst .. Best.
   subtype Distribution is Base.Distribution;
   --  Daily counts and sums; Stale and Benchmark_Stale count stale held
   --  instruments at endpoints. Cost fields are unavailable on paired reports.
   subtype Contribution is Base.Contribution;
   --  Seven independent aggregates, including Unknown.
   subtype Contributions is Base.Contributions;
   --  Stale flat instrument counts at endpoints, without equity effects.
   type Flat_Counts is record
      --  Per-label strategy and optional passive stale flat counts.
      Strategy, Benchmark : Daily.Counts := [others => 0];
   end record;

   --  A single assignment; before and after equity are exact USD quanta.
   --  @field Paired True for a comparison, false for a ledger with costs.
   type Assignment (Paired : Boolean := False) is record
      --  Original scheduled ordinal, session, opening and release evidence.
      Clock : Classification;
      --  Evaluation indexes and held/flat diagnostics for each side.
      Session : Statistics.Session_Evidence;
      --  Original strategy equity endpoints, return and stale evidence.
      Strategy : Statistics.Period_Return;
      case Paired is
         when True =>
            --  Matched passive equity endpoints, return and stale count.
            Benchmark : Statistics.Period_Return;
         when False =>
            --  Exact increments from the preceding valuation in USD quanta.
            Realized, Commissions, Slippage : Sum;
      end case;
   end record;

   --  One entry per scheduled period, with no warm-up or gaps.
   package Assignments is new Ada.Containers.Vectors (Positive, Assignment);

   --  Session endpoint or original funding (ordinal zero).
   subtype Point is Base.Point;
   --  One uninterrupted underwater episode on the session clock.
   subtype Episode is Base.Episode;
   --  Chronological episodes; first peak and first deepest trough win ties.
   package Episodes renames Base.Episodes;

   --  Whole-run reconciliation and regime evidence; read after Attribute only.
   type Report is record
      --  True for equal-funded comparisons; cost and realized fields then
      --  unavailable. Otherwise passive and paired fields are unavailable.
      Paired : Boolean;
      --  Original reference identity and selected session policy.
      Reference : Provenance;
      --  Source identity, origin, funding instant and stale policy.
      Evidence : Statistics.Evidence;
      --  Explicit cost outcome identity, or No_Origin outside a scenario.
      Scenario : Statistics.Digest;
      --  Flat endpoint diagnostics, separate from stale holdings.
      Flat : Flat_Counts;
      --  Original evaluation count across all seven labels.
      Scheduled : Positive;
      --  Reconciled strategy profit and optional paired passive profit in quanta.
      Net, Passive : Sum;
      --  Disconnected arithmetic contributions.
      By_Label : Contributions;
      --  Chronological audit trail, one row for each unit of Scheduled.
      Periods : Assignments.Vector;
      --  All strategy episodes, including any unrecovered last episode.
      Drawdowns : Episodes.Vector;
      --  First greatest loss fraction's episode index, zero for no loss.
      Maximum : Natural := 0;
      --  Parent trace or comparison digest, classification ID and report SHA-256.
      Parent, Calendar, ID : Optimization.Digest;
   end record;

   --  Nonmatching session count, date, opening or release time.
   Misaligned : exception;

   --  Attribute a completed fixed, account-aware or visited continuous ledger.
   --  @param Item Completed portfolio; never re-executed.
   --  @param Origin Optional enclosing validation or comparison SHA-256.
   --  @param Scenario Optional cost outcome SHA-256, caller matched to Item.
   --  @exception Invalid_Source Malformed nonblank Origin or Scenario.
   --  @param Clock Exactly matching evaluation timeline.
   --  @param Budget Explicit admission limits, including all drawdowns.
   --  @return Owned strategy report with exact fee and realized changes.
   --  @exception Misaligned Evaluation clocks differ.
   --  @exception Limit_Exceeded Insufficient work or retention budget.
   --  @param Rate Sessions per year for parent evidence, not bucket scaling.
   function Attribute
     (Item : Backtest.Intraday.Portfolios.Result; Clock : Timeline; Budget : Limits;
      Rate : Backtest.Intraday.Performance.Frequency; Origin : Statistics.Digest := Statistics.No_Origin;
      Scenario : Statistics.Digest := Statistics.No_Origin)
      return Report;

   --  Attribute a completed matched comparison, including a continuous pair.
   --  @param Item Completed equal-funded pair.
   --  @param Origin Optional enclosing validation or comparison SHA-256.
   --  @param Scenario Optional cost outcome SHA-256, caller matched to Item.
   --  @exception Invalid_Source Malformed nonblank Origin or Scenario.
   --  @param Clock Exactly matching evaluation timeline.
   --  @param Budget Explicit capture and retention limits.
   --  @return Owned report with paired statistics, not session fee breakdowns.
   --  @exception Misaligned Evaluation clocks differ.
   --  @exception Limit_Exceeded Insufficient work or retention budget.
   function Attribute
     (Item : Backtest.Intraday.Benchmarks.Result; Clock : Timeline; Budget : Limits;
      Origin : Statistics.Digest := Statistics.No_Origin;
      Scenario : Statistics.Digest := Statistics.No_Origin) return Report;
end Market.Validation.Intraday.Regimes.Analysis;
