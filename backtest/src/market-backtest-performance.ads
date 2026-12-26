--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Money;

package Market.Backtest.Performance is
   --  Approximate ratios over chronological, exact nonnegative USD equity.
   --  Annualized risk uses sample dispersion and a zero risk-free rate.

   --  Evaluation periods assumed per year; 252 is a daily US-equity example.
   subtype Periods_Per_Year is Positive range 1 .. 366;

   --  Approximate, dimensionless result, expressed as a fraction, not percent.
   type Ratio is new Long_Long_Float;

   --  A ratio whose absence differs from a legitimate zero.
   type Metric
     ( --  True if a finite result is available.
      Available : Boolean := False)
   is record
      case Available is
         when True =>
            --  Approximate dimensionless value.
            Value : Ratio;
         when False => null;
      end case;
   end record;

   --  Equity sampled at one completed evaluation release.
   type Observation is record
      --  Gregorian session date, YYYY-MM-DD.
      Day : Collection.Date;
      --  Modeled release time in canonical UTC.
      At_Time : Collection.Timestamp;
      --  Exact nonnegative equity.
      Equity : Money.Amount;
      --  True if any held instrument uses a retained earlier closing mark.
      Stale : Boolean;
   end record;

   --  Up to Replay.Max_Sessions observations, excluding warm-up and baseline.
   type Observations is array (Schedule_Index range <>) of Observation;

   --  Maximum drawdown magnitude, nonnegative, with times only for a loss.
   type Drawdown_Extent
     ( --  True if equity ever fell below an earlier peak.
      Has_Loss : Boolean := False)
   is record
      --  Positive magnitude for a loss, otherwise zero.
      Magnitude : Ratio := 0.0;
      case Has_Loss is
         when True =>
            --  Earliest time the relevant running peak was reached.
            Peak_At : Collection.Timestamp;
            --  First release attaining the maximum loss fraction.
            Trough_At : Collection.Timestamp;
         when False => null;
      end case;
   end record;

   --  Copyable summary, including availability and retained-mark diagnostics.
   type Summary is record
      --  Exact final minus initial equity.
      Net_Profit : Money.Amount;
      --  Final equity divided by initial capital minus one; zero for no periods.
      Total_Return : Ratio;
      --  Maximum peak-relative loss over baseline and evaluation observations.
      Maximum_Drawdown : Drawdown_Extent;
      --  Sample return standard deviation multiplied by sqrt(Periods);
      --  unavailable with fewer than two periods or any undefined return.
      Annualized_Volatility : Metric;
      --  Zero risk-free rate; unavailable with zero or unavailable dispersion.
      Sharpe : Metric;
      --  ACT/365 growth from first to last evaluation dates; unavailable if
      --  duration is zero or the annualized ratio would overflow. Zero final
      --  equity, or a ratio too small to represent, gives -1.0. Small
      --  gains and losses use the tick difference and near-zero series
      --  to avoid subtracting nearly equal floating-point values.
      CAGR : Metric;
      --  Count of periods with no return because prior equity was zero.
      Undefined_Returns : Natural;
      --  Count of valuations using retained marks; ratios include those marks.
      Stale_Valuations : Natural;
   end record;

   --  Invalid capital, equity, date or chronological sequence.
   Invalid_Series : exception;

   --  Compute a period return without discarding zero-denominator periods.
   --  @param Before Nonnegative prior equity or initial capital.
   --  @param After Nonnegative current equity.
   --  @return Unavailable if Before is zero; otherwise (After - Before) / Before.
   --  @exception Invalid_Series Either amount is negative.
   function Period_Return (Before, After : Money.Amount) return Metric;

   --  Advance an exact running peak and calculate its exact difference from equity.
   --  @param Peak Previous positive peak (initially starting equity); updated to the greater of Peak and Equity.
   --  @param Equity Current nonnegative equity.
   --  @param Loss Updated peak minus Equity; divide by the updated peak for the loss fraction.
   --  @exception Invalid_Series Peak is nonpositive or Equity is negative.
   procedure Drawdown_Step (Peak : in out Money.Amount; Equity : Money.Amount; Loss : out Money.Amount);

   --  Summarize in one chronological pass using exact peak comparisons and
   --  online sample variance. Any undefined period makes both risk metrics
   --  unavailable rather than conditioning them on the remaining periods.
   --  @param Initial Strictly positive starting equity.
   --  @param Baseline_At Time of initial equity, strictly before the first
   --  release; ignored when Items is empty.
   --  @param Items Increasing session dates and UTC availability times.
   --  @param Periods Explicit annualization factor; no inferred calendar rate.
   --  @return Summary over all evaluation observations, including stale ones.
   --  @exception Invalid_Series Invalid chronology, equity, date or capital.
   function Analyze
     (Initial : Money.Amount; Baseline_At : Collection.Timestamp; Items : Observations;
      Periods : Periods_Per_Year) return Summary;
end Market.Backtest.Performance;