--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;

package Market.Backtest.Performance.Relative is
   --  Provider-independent analysis of two completed equity curves. Dates and
   --  modeled UTC releases match one for one; no imputation or inner join.
   --  Exact amounts use USD quanta; all ratios are approximate fractions.

   --  Canonical analytics policy marker included in each equity identity.
   Policy : constant String := "market-relative-equity-v1";

   --  Lowercase SHA-256 in hexadecimal.
   subtype Digest is String (1 .. 64);

   --  A scheduled observation paired by matching date and UTC availability.
   type Pair is record
      --  Common Gregorian session date.
      Day : Collection.Date;
      --  Common modeled UTC availability, not a bar label.
      At_Time : Collection.Timestamp;
      --  Exact marked strategy equity.
      Strategy_Equity : Money.Amount;
      --  Exact marked benchmark equity.
      Benchmark_Equity : Money.Amount;
      --  Strategy valuation used at least one retained mark.
      Strategy_Stale : Boolean;
      --  Benchmark valuation used at least one retained mark.
      Benchmark_Stale : Boolean;
      --  Equity change divided by prior equity, absent at zero prior equity.
      Strategy_Return : Metric;
      --  Same convention for the benchmark.
      Benchmark_Return : Metric;
      --  Strategy minus benchmark return, absent unless both are defined.
      Active_Return : Metric;
      --  Strategy equity divided by its own positive starting capital.
      Strategy_Wealth : Ratio;
      --  Benchmark equity divided by its own positive starting capital.
      Benchmark_Wealth : Ratio;
      --  Strategy wealth divided by benchmark wealth, absent at zero benchmark equity.
      Relative_Wealth : Metric;
   end record;

   --  Exact excess P&L is comparable only with equal original funding.
   --  @field Available True when both initial amounts match.
   type Excess_Profit (Available : Boolean := False) is record
      case Available is
         when True =>
            --  Exact strategy minus benchmark net P&L in USD quanta.
            Value : Money.Amount;
         when False => null;
      end case;
   end record;

   --  An endpoint in scheduled order, including the initial funding baseline.
   type Endpoint is record
      --  Zero for the funding baseline, otherwise one-based evaluation ordinal.
      Session : Natural;
      --  Session date, or UTC date of funding for the baseline.
      Day : Collection.Date;
      --  Modeled UTC availability, or baseline funding time.
      At_Time : Collection.Timestamp;
   end record;

   --  Whole-curve drawdown of relative wealth, not a difference of drawdowns.
   --  @field Available False if any benchmark equity is zero.
   type Relative_Drawdown (Available : Boolean := False) is record
      case Available is
         when True =>
            --  Nonnegative maximum peak-to-trough loss fraction.
            Maximum : Ratio;
            --  Earliest peak for the first occurrence of the maximum loss.
            Peak : Endpoint;
            --  First occurrence of the maximum loss (baseline if no loss).
            Trough : Endpoint;
            --  Trough ordinal minus peak ordinal; zero with no loss.
            Sessions_To_Trough : Natural;
            --  Whether the worst episode regained its peak by the end, or no loss occurred.
            Recovered : Boolean;
            --  Nonnegative loss fraction from the latest running peak at EOF.
            Current : Ratio;
         when False => null;
      end case;
   end record;

   --  Financial evidence and statistics for the entire common interval.
   --  Means, sample moments, regression, tracking and capture statistics are
   --  available only when there is at least one scheduled release, every
   --  release has both returns defined (Undefined = 0) and the result is
   --  finite; sample moments and the statistics derived from them also need
   --  two or more releases. A non-finite result is unavailable, not clamped.
   type Report is record
      --  Original exact strategy funding.
      Strategy_Start : Money.Amount;
      --  Original exact benchmark funding.
      Benchmark_Start : Money.Amount;
      --  Last marked strategy equity, or initial capital if empty.
      Strategy_Final : Money.Amount;
      --  Last marked benchmark equity, or initial capital if empty.
      Benchmark_Final : Money.Amount;
      --  Absolute strategy P&L, total return, drawdown, volatility, Sharpe and CAGR.
      Strategy : Summary;
      --  Absolute benchmark metrics with the same conventions.
      Benchmark : Summary;
      --  Exact profit difference, absent if original funding differs.
      Excess_PnL : Excess_Profit;
      --  Strategy total return minus benchmark total return.
      Excess_Return : Ratio;
      --  Strategy ACT/365 CAGR minus benchmark CAGR when both are available.
      Excess_CAGR : Metric;
      --  Ending relative wealth; one with no observations, absent if the final
      --  benchmark equity is zero.
      Terminal_Wealth : Metric;
      --  Terminal_Wealth minus one, not the arithmetic excess return; available
      --  exactly when Terminal_Wealth is.
      Relative_Return : Metric;
      --  Whole-curve relative-wealth drawdown, including baseline of one.
      Drawdown : Relative_Drawdown;
      --  Arithmetic mean strategy return; requires all paired periods.
      Mean_Strategy : Metric;
      --  Arithmetic mean benchmark return; requires all paired periods.
      Mean_Benchmark : Metric;
      --  Arithmetic mean active return; requires all paired periods.
      Mean_Active : Metric;
      --  Sample strategy return variance (fraction squared).
      Strategy_Variance : Metric;
      --  Sample benchmark return variance (fraction squared).
      Benchmark_Variance : Metric;
      --  Sample covariance of strategy and benchmark (fraction squared).
      Covariance : Metric;
      --  Sample active return variance (fraction squared).
      Active_Variance : Metric;
      --  Covariance divided by both sample standard deviations; absent if
      --  either variance is zero.
      Correlation : Metric;
      --  Covariance divided by sample benchmark variance; absent if that
      --  variance is zero.
      Beta : Metric;
      --  Arithmetic annualized regression intercept at zero risk-free rate;
      --  available when Beta is.
      Alpha : Metric;
      --  Sample active standard deviation times square root of periods/year.
      Tracking_Error : Metric;
      --  Mean active return divided by active standard deviation, times
      --  sqrt(periods/year); absent if the active variance is zero.
      Information_Ratio : Metric;
      --  Mean strategy return divided by mean benchmark return on positive
      --  benchmark periods; absent without such a period.
      Upside_Capture : Metric;
      --  Mean strategy return divided by mean benchmark return on negative
      --  benchmark periods; absent without such a period.
      Downside_Capture : Metric;
      --  Explicit annualization factor used by both series.
      Periods : Periods_Per_Year;
      --  Scheduled releases, including stale or undefined returns.
      Scheduled : Natural := 0;
      --  Releases with both returns available.
      Defined : Natural := 0;
      --  Releases with either return unavailable; breaks both streaks.
      Undefined : Natural := 0;
      --  Releases with both returns defined and a positive benchmark return.
      Positive_Benchmark : Natural := 0;
      --  Releases with both returns defined and a negative benchmark return.
      Negative_Benchmark : Natural := 0;
      --  Releases with both returns defined and an exactly zero benchmark return.
      Zero_Benchmark : Natural := 0;
      --  Strategy wins by exact rational comparison.
      Strategy_Wins : Natural := 0;
      --  Benchmark wins by exact rational comparison.
      Benchmark_Wins : Natural := 0;
      --  Equal defined returns by exact rational comparison.
      Ties : Natural := 0;
      --  Strategy_Wins / Defined, unavailable if none are defined.
      Win_Fraction : Metric;
      --  Maximum consecutive strategy wins; ties and undefined periods break streaks.
      Longest_Winning : Natural := 0;
      --  Maximum consecutive benchmark wins; ties and undefined periods break streaks.
      Longest_Losing : Natural := 0;
      --  Releases whose strategy or benchmark valuation is stale, each
      --  counted once.
      Either_Stale : Natural := 0;
      --  Count of rows with a defined relative wealth ratio.
      Defined_Wealth : Natural := 0;
   end record;

   --  Owned, copyable result, with one retained row per scheduled release.
   --  Cannot be default constructed by callers. Serialize access to each copy.
   type Result (<>) is private;

   --  The two completed series have different counts, dates or modeled UTC
   --  releases, or use different annualization conventions.
   Incompatible_Series : exception;

   --  Compare exact monetary series on the same schedule. Storage and work
   --  are linear in the count (bounded by Schedule_Index). An empty pair
   --  returns baseline wealth of one and no period statistics.
   --  @param Strategy_Initial Positive starting strategy equity.
   --  @param Benchmark_Initial Positive starting benchmark equity.
   --  @param Baseline_At Common modeled UTC funding time, strictly before the
   --  first release; must be canonical even if both arrays are empty.
   --  @param Strategy Chronological completed strategy observations.
   --  @param Benchmark Chronological completed benchmark observations.
   --  @param Strategy_Periods Strategy periods per year.
   --  @param Benchmark_Periods Benchmark periods per year.
   --  @param Alignment_Seconds Optional output for elapsed monotonic time spent
   --    matching dates and release times, written after this check succeeds.
   --  @return Owned paired observations, exact equity identity and analytics.
   --  @exception Incompatible_Series Counts, dates, times or annualization differ.
   --  @exception Invalid_Series (Market.Backtest.Performance) Nonpositive
   --    starting capital, or invalid baseline, chronology, date or equity.
   function Analyze
     (Strategy_Initial, Benchmark_Initial : Money.Amount; Baseline_At : Collection.Timestamp;
      Strategy, Benchmark : Observations; Strategy_Periods, Benchmark_Periods : Periods_Per_Year;
      Alignment_Seconds : access Duration := null) return Result;

   --  Read exact financial evidence and approximate statistics.
   --  @param Item Completed comparison.
   --  @return Copy of the analytics and availability diagnostics.
   function Summary_Of (Item : Result) return Report;

   --  Read a paired observation.
   --  @param Item Completed comparison.
   --  @param Index One-based evaluation ordinal.
   --  @return Owned row, including exact evidence and approximate ratios.
   --  @exception Constraint_Error Index exceeds the scheduled count.
   function Pair_At (Item : Result; Index : Positive) return Pair;

   --  Read the policy-versioned identity of the exact matched equity evidence.
   --  @param Item Completed comparison.
   --  @return Hash of capital, baseline time, periods/year and ordered exact rows.
   function Identity (Item : Result) return Digest;

   --  Read the common modeled funding time, even for an empty comparison.
   --  @param Item Completed comparison.
   --  @return Canonical UTC baseline passed to Analyze.
   function Funding_Time (Item : Result) return Collection.Timestamp;

private
   --  Owns aligned observations without references to either input.
   package Rows is new Ada.Containers.Vectors (Positive, Pair);

   --  Holds only the exact equity evidence, derived ratios and their summary.
   --  @field Values Chronological paired observations.
   --  @field Totals Completed report.
   --  @field ID Digest of exact paired evidence and the analytics policy.
   --  @field Funding Common modeled UTC time of both starting balances.
   type Result is record
      Values : Rows.Vector;
      Totals : Report;
      ID : Digest;
      Funding : Collection.Timestamp;
   end record;
end Market.Backtest.Performance.Relative;