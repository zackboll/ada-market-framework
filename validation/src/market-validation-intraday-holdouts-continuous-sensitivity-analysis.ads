--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Intraday.Performance.Relative;

generic
package Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis is
   --  Describe completed scenarios without executing any strategy, training,
   --  replay or storage read. Results own their data. No break-even threshold,
   --  slope or robustness score is inferred, and outcomes need not be monotonic.

   --  Sign of exact net profit, independent of ratio rounding.
   subtype Profitability is Validation.Sensitivity.Profitability;

   --  Descriptive evidence over all tested scenarios.
   type Description is record
      --  Scenarios with positive, zero and negative exact net profit.
      Profitable, Break_Even, Unprofitable : Natural := 0;
      --  Scenarios whose sign class differs from the baseline's.
      Transitions : Natural := 0;
      --  First ordinals attaining the highest and lowest final equity.
      Best, Worst : Positive := 1;
      --  Highest and lowest final equity in USD ticks.
      Best_Equity, Worst_Equity : Backtest.Money.Amount := 0;
      --  Scenarios with strictly higher or lower final equity than the baseline.
      Above_Baseline, Below_Baseline : Natural := 0;
      --  Largest positive release drawdown difference versus baseline.
      Deepest_Drawdown_Change : Backtest.Performance.Ratio := 0.0;
      --  Scenarios whose CAGR or annualized Sharpe is unavailable.
      Missing_CAGR, Missing_Sharpe : Natural := 0;
   end record;

   --  Summarize every completed scenario in linear time.
   --  @param Item Completed experiment.
   --  @return Counts and observed extremes.
   function Describe (Item : Experiment) return Description;

   --  Cost coordinate allowed to vary in a line or table.
   type Axis is (
      --  Fixed commission in USD ticks.
      Fixed_Commission,
      --  Proportional commission in basis points.
      Proportional_Commission,
      --  Adverse slippage in basis points.
      Adverse_Slippage);

   --  Exact coordinate on one axis.
   subtype Level is Backtest.Money.Amount;

   --  Read a coordinate from a scenario's effective costs.
   --  @param Costs Effective cost policy.
   --  @param Along Requested axis.
   --  @return Exact level in the axis's unit.
   function Level_Of (Costs : Scenarios.Policy; Along : Axis) return Level;

   --  Scenario ordinals in caller order.
   type Ordinals is array (Positive range <>) of Positive;

   --  Select tested scenarios varying only Along, holding both other coordinates.
   --  @param Item Completed experiment.
   --  @param Along Varying axis.
   --  @param Holding Policy supplying the fixed coordinates; Along is ignored.
   --  @return Matching ordinals in caller order, possibly empty.
   function Line (Item : Experiment; Along : Axis; Holding : Scenarios.Policy) return Ordinals;

   --  Exact comparison of two neighboring tested scenarios.
   type Neighbor is record
      --  Earlier and later ordinals in the supplied order.
      Before, After : Positive;
      --  Exact sign classes at each point.
      Before_Profit, After_Profit : Profitability;
      --  True for any sign class change.
      Transition : Boolean;
      --  After minus Before final equity, in USD ticks.
      Equity_Change : Exact_Change;
      --  After minus Before cash deferrals and successful fills.
      Deferral_Change, Fill_Change : Long_Long_Integer;
   end record;
   --  Adjacent pairs in the supplied order.
   type Neighbors is array (Positive range <>) of Neighbor;

   --  Compare consecutive tested points without interpolation. Every ordinal
   --  is validated before the result is allocated, including a singleton.
   --  @param Item Completed experiment.
   --  @param Ordered Distinct scenario ordinals with any index bounds,
   --  typically from Line; at most Count entries, a bound fixed by the
   --  admitted scenario count rather than by the caller.
   --  @return Pairs indexed from one; empty for zero or one valid point.
   --  @exception Constraint_Error Longer than Count, an ordinal exceeds
   --  Count, or an ordinal repeats; nothing is allocated.
   function Adjacent (Item : Experiment; Ordered : Ordinals) return Neighbors;

   --  One tested point in a sparse two-axis slice.
   type Cell is record
      --  Coordinates on the first and second requested axes.
      First, Second : Level;
      --  Scenario ordinal.
      Scenario : Positive;
      --  Exact final equity and net profit in USD ticks.
      Final_Equity, Net_Profit : Backtest.Money.Amount;
   end record;
   --  Tested cells in scenario order; untested combinations are absent.
   type Cells is array (Positive range <>) of Cell;

   --  Tabulate tested scenarios that share the third coordinate.
   --  @param Item Completed experiment.
   --  @param First First varying axis.
   --  @param Second Different second varying axis.
   --  @param Holding Policy supplying the third coordinate.
   --  @return Observed cells indexed from one.
   --  @exception Constraint_Error First equals Second.
   function Table (Item : Experiment; First, Second : Axis; Holding : Scenarios.Policy) return Cells;

   --  Shorthand for the reused relative-performance package.
   package Relative renames Backtest.Intraday.Performance.Relative;

   --  Pair a scenario's evaluations with the baseline's on both clocks; the
   --  scenario is the strategy side. Uses the observations overload with
   --  explicit funding and frequency, because the portfolio overload requires
   --  matched costs. Funding, release chronology, session geometry,
   --  availability and annualization are validated; nothing is interpolated.
   --  @param Item Completed experiment.
   --  @param Scenario One-based ordinal; the baseline compares to itself.
   --  @param Limits Ceilings on evaluations, sessions and retained pairs.
   --  Both sides' completed release and session counts are checked against
   --  all three before either observation array is copied.
   --  @return Owned aligned comparison.
   --  @exception Incompatible (Market.Backtest.Intraday.Performance.Relative) Funding, frequency
   --  or clocks differ.
   --  @exception Limit_Exceeded (Market.Backtest.Intraday.Performance.Relative) Geometry exceeds
   --  Limits; nothing is copied.
   --  @exception Constraint_Error Scenario exceeds Count.
   function Align (Item : Experiment; Scenario : Positive; Limits : Relative.Budget) return Relative.Result;

   --  Exact scenario minus baseline equity of one aligned pair.
   --  @param Pair Row from Align.
   --  @return Widened USD tick difference.
   function Equity_Change (Pair : Relative.Pair) return Exact_Change;
end Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis;
