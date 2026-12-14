--  SPDX-License-Identifier: Apache-2.0

private with GNAT.SHA256;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;

package Market.Validation.Sensitivity is
   --  Offline cost experiments using independent cash-constrained simulations.

   --  Exact signed eight-place USD quanta for differences and sums. The
   --  enlarged range accommodates differences even at opposite Amount limits.
   type Exact_Change is range -(10 ** 38 - 1) .. 10 ** 38 - 1;

   --  Cumulative admission units; all ceilings are explicit.
   subtype Work_Count is Long_Long_Integer range 0 .. Long_Long_Integer'Last;

   --  Limits charged before starting strategy factories, even for no-winner folds.
   type Budget is record
      --  Maximum scenarios, including the designated baseline.
      Scenarios : Natural;
      --  Maximum scheduled validation folds; not charged for standalone runs.
      Folds : Natural;
      --  Raw training candidates plus all possible independent tests.
      Evaluations : Work_Count;
      --  Sum of series times releases for charged runs, including warm-up.
      Slot_Releases : Work_Count;
      --  Scenario outcomes plus baseline fold and raw ranking rows.
      Retained_Rows : Work_Count;
   end record;

   --  Sign of exact net P&L, independent of displayed return rounding.
   type Profitability is (
      --  Exact net P&L below zero.
      Unprofitable,
      --  Exact net P&L is zero.
      Break_Even,
      --  Exact net P&L above zero.
      Profitable);

   --  Classify exact net P&L on the monetary grid.
   --  @param Net_Profit Ending minus starting equity in USD quanta.
   --  @return Strict sign classification.
   function Classify (Net_Profit : Backtest.Money.Amount) return Profitability;

   --  Signed scenario minus reference differences, not causal attribution.
   --  Monetary fields use exact USD quanta; ratio differences are fractions.
   type Comparison is record
      --  Change in marked ending equity, including changed executions/exposure.
      Final_Equity : Exact_Change;
      --  Change in exact net profit.
      Net_Profit : Exact_Change;
      --  Change in total return.
      Total_Return : Backtest.Performance.Ratio;
      --  Change in drawdown magnitude; positive means a deeper drawdown.
      Maximum_Drawdown : Backtest.Performance.Ratio;
      --  Change in Sharpe, absent unless available on both sides.
      Sharpe : Backtest.Performance.Metric;
      --  Change in actual commissions, already reflected in equity.
      Commissions : Exact_Change;
      --  Change in modeled slippage, already reflected in execution prices.
      Slippage : Exact_Change;
      --  Change in executed gross buy notional.
      Buy_Notional : Exact_Change;
      --  Change in executed gross sell notional.
      Sell_Notional : Exact_Change;
      --  Change in successful buy count.
      Buys : Long_Long_Integer;
      --  Change in successful sell count.
      Sells : Long_Long_Integer;
      --  Change in count of unfunded attempts.
      Cash_Deferrals : Long_Long_Integer;
      --  Change in count of missing openings.
      Missing_Openings : Long_Long_Integer;
      --  Change in count of unresolved targets at EOF.
      Unresolved_Targets : Long_Long_Integer;
      --  The reference was profitable and the scenario is strictly unprofitable.
      Becomes_Unprofitable : Boolean;
      --  The reference was profitable and the scenario is break-even or worse.
      Loses_Profitability : Boolean;
   end record;

   --  Compare two completed portfolio summaries without simulating either.
   --  @param Observed Scenario whose performance is being described.
   --  @param Reference Designated baseline or neighboring completed run.
   --  @return Signed differences and exact-profit transitions.
   function Compare (Observed, Reference : Backtest.Portfolios.Report) return Comparison;

private
   --  Removes leading blanks, such as the sign position of a nonnegative
   --  `'Image`, so that encoded numbers have one spelling.
   --  @param Value Text to trim.
   --  @return Value without leading blanks.
   function Trim (Value : String) return String;

   --  Adds one field to an identity hash as `<decimal length>:<bytes>`, so
   --  field boundaries are unambiguous; every sensitivity identity is a
   --  sequence of such fields (docs/cost-sensitivity.md).
   --  @param Hash Hash being built.
   --  @param Value Field bytes.
   procedure Frame (Hash : in out GNAT.SHA256.Context; Value : String);
end Market.Validation.Sensitivity;