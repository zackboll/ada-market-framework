--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Costs;
with Market.Backtest.Money;

package Market.Backtest.Sizing is
   --  Exact long-only sizing estimates from caller-supplied USD values and
   --  prices. These functions do not reserve cash or predict execution.

   --  Allocation from zero to 100%, inclusive, in integral basis points.
   subtype Allocation_Rate is Natural range 0 .. 10_000;

   --  A negative USD input or nonpositive reference price was supplied.
   Invalid_Input : exception;

   --  Divide USD allocation by reference price; round down to the share grid.
   --  @param Allocation Nonnegative USD amount. Zero gives zero shares.
   --  @param Price Positive USD price, such as a completed close.
   --  @return Long-only target, not an additional purchase or a cash check.
   --  @exception Invalid_Input Negative allocation or nonpositive price.
   --  @exception Constraint_Error Target exceeds the representable share grid.
   function Fixed_Notional (Allocation : Money.Amount; Price : Bars.Price) return Strategies.Target_Quantity;

   --  Divide Equity times Rate / 10_000 by Price, flooring only the final
   --  share quantity (no intermediate USD rounding).
   --  @param Equity Nonnegative marked equity in USD quanta. Zero gives zero shares.
   --  @param Rate Allocation in integral basis points; zero gives zero shares.
   --  @param Price Positive USD reference price.
   --  @return Long-only target, without fees or an affordability check.
   --  @exception Invalid_Input Negative equity or nonpositive price.
   --  @exception Constraint_Error Rate or resulting target is out of range.
   function Percent_Of_Equity (Equity : Money.Amount; Rate : Allocation_Rate; Price : Bars.Price)
                               return Strategies.Target_Quantity;

   --  Find the greatest additional share quantity at or below Limit whose
   --  rounded notional plus commission fits Budget at the supplied price.
   --  Searches the discrete share grid (at most 60 cost probes). No fee is
   --  incurred for zero shares. A positive quantity can have zero rounded
   --  notional, as in the settlement engine.
   --  @param Budget Nonnegative USD budget; zero explicitly returns zero shares.
   --  @param Price Positive USD reference execution price, already adjusted for
   --  any assumed slippage. A different opening price can make the buy unaffordable.
   --  @param Commission Fixed and proportional fee for the single estimated buy.
   --  @param Limit Inclusive nonnegative additional share cap; zero returns zero.
   --  @return Affordable additional quantity at these inputs, not a target.
   --  @exception Invalid_Input Negative budget or nonpositive price.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed fee,
   --  even when Budget or Limit is zero.
   --  @exception Constraint_Error Limit is outside the nonnegative share grid.
   function Cash_Budget (Budget : Money.Amount; Price : Bars.Price; Commission : Costs.Commission;
                         Limit : Strategies.Target_Quantity) return Strategies.Target_Quantity;
end Market.Backtest.Sizing;
