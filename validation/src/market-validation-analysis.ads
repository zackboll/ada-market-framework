--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Performance;
with Market.Optimization;
with Market.Validation.Walk_Forward;

generic
   --  Typed validation runner whose completed folds are summarized.
   with package Validation_Run is new Market.Validation.Walk_Forward (<>);
package Market.Validation.Analysis is
   --  Descriptive statistics for independent capital resets, not a single
   --  portfolio curve. No aggregate annualization, inference or future forecast.
   --  @formal Validation_Run Instance defining the completed result type.

   --  Count of selected configurations sharing one canonical parameter ID.
   type Frequency is record
      --  Same parameter identity used by the training sweep, not a rank.
      Parameter_ID : Optimization.Digest;
      --  Number of completed tests using this exact parameter identity.
      Folds : Positive;
   end record;

   --  Frequencies in ascending ASCII parameter ID order, indexed from one.
   type Frequencies is array (Positive range <>) of Frequency;

   --  Owned aggregate statistics. All ratios are approximate fractions, not percentages.
   --  @field Distinct Number of different parameter identities selected.
   type Summary (Distinct : Natural) is record
      --  All planned folds in the completed validation, including no-winner folds.
      Scheduled : Natural;
      --  Folds with a successfully completed test.
      Evaluated : Natural;
      --  Folds without an eligible training winner.
      Unevaluable : Natural;
      --  Tests whose exact net profit is strictly positive.
      Profitable : Natural;
      --  Profitable / Evaluated, absent if Evaluated is zero.
      Profitable_Fraction : Backtest.Performance.Metric;
      --  Denominator for profitable fraction (the evaluated count).
      Profit_Coverage : Natural;
      --  Number of test returns used for mean, median, best and worst.
      Return_Coverage : Natural;
      --  Equally weighted arithmetic mean of test returns, absent if no returns.
      Mean_Return : Backtest.Performance.Metric;
      --  Middle sorted return, or mean of the middle two, absent if no returns.
      Median_Return : Backtest.Performance.Metric;
      --  Maximum test total return, absent if no tests.
      Best_Return : Backtest.Performance.Metric;
      --  Minimum test total return, absent if no tests.
      Worst_Return : Backtest.Performance.Metric;
      --  Number of folds contributing both a training and a testing return.
      Degradation_Coverage : Natural;
      --  Mean of (selected training return minus test return) across paired
      --  folds. Positive denotes deterioration; not adjusted for window length.
      Mean_Degradation : Backtest.Performance.Metric;
      --  Number of test maximum drawdowns inspected.
      Drawdown_Coverage : Natural;
      --  Largest individual testing drawdown magnitude; absent if no tests.
      Worst_Drawdown : Backtest.Performance.Metric;
      --  Adjacent scheduled pairs where both folds have a completed test.
      Comparable_Pairs : Natural;
      --  Comparable pairs with different parameter identities. Never skips gaps.
      Parameter_Changes : Natural;
      --  Counts of selected parameter identities over Evaluated folds only.
      Selections : Frequencies (1 .. Distinct);
   end record;

   --  Describe completed held-out runs without a simulation or callback.
   --  Aggregate work is O(F log F) and additional aggregate space is O(F).
   --  @param Item Completed validation; serialize calls borrowing it.
   --  @return Independent summary with explicit coverage and absent empty aggregates.
   function Describe (Item : Validation_Run.Result) return Summary;
end Market.Validation.Analysis;
