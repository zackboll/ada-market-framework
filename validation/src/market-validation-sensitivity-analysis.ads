--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Sensitivity.Runs;
with Market.Validation.Sensitivity.Scenarios;

generic
   --  Completed sensitivity reports, with their caller's typed parameters.
   with package Experiments is new Market.Validation.Sensitivity.Runs (<>);
package Market.Validation.Sensitivity.Analysis is
   --  Describe observed scenario and paired fold results without assuming
   --  monotonicity, estimating thresholds or combining independently reset equity.
   --  @formal Experiments Instance that owns the reports.

   --  Coverage of each financial metric over completed rows.
   type Metric_Name is (
      --  Total return fraction.
      Total_Return,
      --  Nonnegative maximum drawdown fraction.
      Maximum_Drawdown,
      --  Optional ACT/365 growth.
      CAGR,
      --  Optional annualized Sharpe.
      Sharpe,
      --  Optional annualized sample volatility.
      Annualized_Volatility);

   --  Number of available observations per metric; denominator is Scheduled.
   type Coverage_Counts is array (Metric_Name) of Natural;

   --  Summary over one scenario axis or one scenario's chronological folds.
   type Summary is record
      --  All supplied rows, including unevaluated ones.
      Scheduled : Natural;
      --  Successfully completed rows, including zero-trade runs.
      Evaluated : Natural;
      --  Rows with no eligible training winner.
      Unevaluated : Natural;
      --  Rows with strictly positive exact P&L.
      Profitable : Natural;
      --  Rows with exactly zero P&L.
      Break_Even : Natural;
      --  Rows with strictly negative exact P&L.
      Unprofitable : Natural;
      --  Profitable divided by Evaluated, absent if no evaluation completed.
      Profitable_Fraction : Backtest.Performance.Metric;
      --  Available observations per metric.
      Coverage : Coverage_Counts;
      --  Maximum observed return fraction, absent without an evaluated row.
      Best_Return : Backtest.Performance.Metric;
      --  Minimum observed return fraction, absent without an evaluated row.
      Worst_Return : Backtest.Performance.Metric;
      --  Equally weighted arithmetic mean return, absent without an evaluated row.
      Mean_Return : Backtest.Performance.Metric;
      --  Middle sorted return or mean of middle two; absent without an evaluated row.
      Median_Return : Backtest.Performance.Metric;
      --  Largest drawdown magnitude, absent without an evaluated row.
      Worst_Drawdown : Backtest.Performance.Metric;
      --  Number of completed rows with a corresponding baseline comparison.
      Paired : Natural;
      --  Mean baseline minus observed return fraction; positive means degradation.
      Mean_Degradation : Backtest.Performance.Metric;
      --  Profitable baseline pairs with exact zero or negative scenario P&L.
      Lost_Profitability : Natural;
      --  Pairs with strictly higher exact scenario P&L than baseline P&L.
      Improved : Natural;
      --  Sum of actual fees in USD quanta over Evaluated independent runs.
      Commissions : Exact_Change;
      --  Sum of modeled slippage in USD quanta over Evaluated independent runs.
      Slippage : Exact_Change;
   end record;

   --  Summarize like-for-like completed rows in O(N log N) time and O(N) space.
   --  Use one experiment across costs or a single cost across chronological folds.
   --  @param Rows Owned outcome values; retained comparisons supply baseline pairs.
   --  @return Descriptive statistics, coverage and exact direct cost totals.
   --  @exception Constraint_Error A direct cost sum exceeds Exact_Change.
   function Describe (Rows : Experiments.Outcomes) return Summary;

   --  Cost coordinate to vary while holding other settings fixed.
   type Axis is (
      --  Fixed fee in eight-place USD quanta.
      Fixed_Commission,
      --  Proportional commission in integral basis points.
      Proportional_Commission,
      --  Adverse slippage in integral basis points.
      Adverse_Slippage);

   --  Order-preserving exact coordinate: monetary quanta for fixed fees, otherwise basis points.
   subtype Level is Backtest.Money.Amount;

   --  Read the coordinate for an axis from an effective policy.
   --  @param Costs Effective cost settings.
   --  @param Along Coordinate to inspect.
   --  @return Exact level in the unit of Along.
   function Level_Of (Costs : Scenarios.Policy; Along : Axis) return Level;

   --  Select an axis line through a particular cost setting, preserving caller order.
   --  @param Rows One standalone experiment or one fold, in scenario order.
   --  @param Along Coordinate allowed to vary.
   --  @param Holding Costs fixing both other coordinates; Along is ignored.
   --  @return Only observed matches, including unevaluated rows, with lower bound one.
   function Line (Rows : Experiments.Outcomes; Along : Axis; Holding : Scenarios.Policy)
                  return Experiments.Outcomes;

   --  One neighboring pair. Missing evaluations do not bridge gaps.
   --  @field Comparable True if both rows completed.
   type Neighbor (Comparable : Boolean := False) is record
      --  Scenario ordinal at the earlier caller-ordered level.
      Before : Positive;
      --  Scenario ordinal at the next caller-ordered level.
      After : Positive;
      case Comparable is
         when True =>
            --  Exact sign class at the earlier level.
            Before_Profit : Profitability;
            --  Exact sign class at the later level.
            After_Profit : Profitability;
            --  True for any change of sign class, including to or from break-even.
            Transition : Boolean;
            --  After minus Before, not a continuous slope or threshold.
            Change : Comparison;
         when False => null;
      end case;
   end record;

   --  Observed pairs in line order. The first pair has index `Ordered'First`
   --  of the line passed to `Neighbors` (one for a line from `Line`, `Rows_Of`
   --  or `Scenario_Rows`).
   type Neighbors is array (Positive range <>) of Neighbor;

   --  Compare adjacent tested levels, including reversals.
   --  @param Ordered Axis line in caller order, typically from Line.
   --  @return Adjacent pairs; empty if fewer than two rows were supplied.
   function Adjacent (Ordered : Experiments.Outcomes) return Neighbors;

   --  One observed cell in a sparse two-axis table; untested pairs have no cell.
   type Cell is record
      --  Exact coordinate on the first requested axis.
      First : Level;
      --  Exact coordinate on the second requested axis.
      Second : Level;
      --  Owned observation, possibly unevaluated.
      Observation : Experiments.Outcome;
   end record;

   --  Sparse cells ordered by scenario ordinal for framework-produced input.
   type Cells is array (Positive range <>) of Cell;

   --  Tabulate given scenarios at two varying coordinates and one fixed setting.
   --  @param Rows One standalone experiment or fold in scenario order.
   --  @param First First displayed coordinate.
   --  @param Second Different second displayed coordinate.
   --  @param Holding Cost policy supplying the third coordinate.
   --  @return Observed cells only, in input order and indexed from one.
   --  @exception Constraint_Error First and Second denote the same axis.
   function Table (Rows : Experiments.Outcomes; First, Second : Axis; Holding : Scenarios.Policy) return Cells;
end Market.Validation.Sensitivity.Analysis;