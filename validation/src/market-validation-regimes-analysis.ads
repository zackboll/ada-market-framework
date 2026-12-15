--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Ada.Numerics.Big_Numbers.Big_Integers;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Validation.Statistics;

package Market.Validation.Regimes.Analysis is
   --  Descriptive attribution from completed ledgers or comparisons only.
   --  Results own their evidence. Serialize access to each result and input.

   --  Exact signed USD quanta (1e-8); disconnected sums can exceed Money.Amount.
   subtype Sum is Ada.Numerics.Big_Numbers.Big_Integers.Valid_Big_Integer;

   --  Explicit ceilings for a single attribution.
   type Limits is record
      --  Maximum source releases including any portfolio warm-up.
      Source : Natural;
      --  Maximum evaluation observations captured, assigned and retained.
      Evaluation : Natural;
      --  Maximum aggregate records (seven required).
      Buckets : Natural;
      --  Maximum retained strategy drawdowns, including open episodes.
      Episodes : Natural;
   end record;

   --  Optional arithmetic statistics over defined observations only.
   type Distribution is record
      --  Denominator and sign counts; zeros are defined returns.
      Defined, Positive_Count, Negative_Count, Flat : Natural := 0;
      --  Fractional arithmetic mean and extrema; absent for empty samples.
      Mean, Best, Worst : Perf.Metric;
      --  Unannualized sample deviation, absent below two observations.
      Dispersion : Perf.Metric;
   end record;

   --  Attribution for one joint label, including all stale periods.
   type Contribution is record
      --  Scheduled periods; undefined strategy returns are counted separately.
      Scheduled, Undefined : Natural := 0;
      --  Exact marked strategy equity change in USD quanta.
      Profit : Sum;
      --  Cumulative realized and cost increments, ledger reports only.
      Realized, Commissions, Slippage : Sum;
      --  All defined strategy periods, not restricted to defined pairs.
      Returns : Distribution;
      --  Stale holdings for ledgers; stale sessions per side for comparisons.
      Stale, Benchmark_Stale : Natural := 0;
      --  Exact passive and excess profit for matched comparisons only.
      Benchmark, Excess : Sum;
      --  Paired sample only; Active sign counts are wins, losses and ties.
      Strategy_Paired, Benchmark_Paired, Active : Distribution;
   end record;

   --  One bucket per label, including Unknown.
   type Contributions is array (Regime) of Contribution;

   --  A single assignment; before and after equity are exact USD quanta.
   --  @field Paired True for a comparison, false for a ledger with costs.
   type Assignment (Paired : Boolean := False) is record
      --  Original scheduled ordinal, session, opening and release evidence.
      Clock : Classification;
      --  Original strategy equity endpoints, return and stale evidence.
      Strategy : Statistics.Period_Return;
      case Paired is
         when True =>
            --  Matched passive equity endpoints, return and stale flag.
            Benchmark : Statistics.Period_Return;
         when False =>
            --  Exact increments from the preceding valuation in USD quanta.
            Realized, Commissions, Slippage : Sum;
      end case;
   end record;

   --  One entry per scheduled period, with no warm-up or gaps.
   package Assignments is new Ada.Containers.Vectors (Positive, Assignment);

   --  One point on the uninterrupted strategy equity curve.
   type Point is record
      --  Evaluation session, zero at original funding.
      Ordinal : Natural;
      --  Session date, including at funding.
      Day : Collection.Date;
      --  Completion availability UTC, or the initial opening.
      At_Time : Collection.Timestamp;
      --  Pre-opening classification; funding uses the first session.
      Label : Regime;
      --  Exact USD quanta.
      Equity : Backtest.Money.Amount;
   end record;

   --  One uninterrupted underwater interval, ordered by onset.
   --  @field Recovered True if a release regained the running peak.
   type Episode (Recovered : Boolean := False) is record
      --  Earliest high-water point and first deepest point in this interval.
      Peak, Trough : Point;
      --  Positive USD quanta lost at trough.
      Loss : Backtest.Money.Amount;
      --  Loss divided by peak equity as an approximate fraction.
      Magnitude : Perf.Ratio;
      --  Scheduled underwater sessions, excluding recovery.
      Duration : Positive;
      --  From this onset through the first trough inclusive.
      Decline : Counts;
      case Recovered is
         when True =>
            --  First point back at or above the peak.
            Recovery : Point;
         when False => null;
      end case;
   end record;

   --  Owned chronological drawdowns.
   package Episodes is new Ada.Containers.Vectors (Positive, Episode);

   --  Whole-run reconciliation and regime evidence; read after Attribute only.
   type Report is record
      --  True for equal-funded comparisons; cost and realized fields then
      --  unavailable. Otherwise passive and paired fields are unavailable.
      Paired : Boolean;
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
   --  @param Clock Exactly matching evaluation timeline.
   --  @param Budget Explicit admission limits, including all drawdowns.
   --  @return Owned strategy report with exact fee and realized changes.
   --  @exception Misaligned Evaluation clocks differ.
   --  @exception Limit_Exceeded Insufficient work or retention budget.
   function Attribute (Item : Backtest.Portfolios.Result; Clock : Timeline; Budget : Limits) return Report;

   --  Attribute a completed matched comparison, including a validation Whole.
   --  @param Item Completed equal-funded pair.
   --  @param Clock Exactly matching evaluation timeline.
   --  @param Budget Explicit capture and retention limits.
   --  @return Owned report with paired statistics, not daily fee breakdowns.
   --  @exception Misaligned Evaluation clocks differ.
   --  @exception Limit_Exceeded Insufficient work or retention budget.
   function Attribute (Item : Backtest.Benchmarks.Result; Clock : Timeline; Budget : Limits) return Report;
end Market.Validation.Regimes.Analysis;
