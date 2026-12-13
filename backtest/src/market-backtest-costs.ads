--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Money;

package Market.Backtest.Costs is
   --  Deterministic fill commissions and adverse, opening-only slippage.

   --  Integral basis points of rounded executed notional (1 bp = 0.01%).
   subtype Commission_Rate is Natural range 0 .. 10_000;

   --  Integral adverse basis points of the admitted open, strictly below 100%.
   subtype Slippage_Rate is Natural range 0 .. 9_999;

   --  Maximum fixed commission: 10**20 USD per fill.
   Max_Fixed : constant := 10 ** 28;

   --  Commission charged once per successful fill.
   type Commission is record
      --  Fixed fee in 0 .. Max_Fixed; validated at admission.
      Fixed : Money.Amount;
      --  Additional fee as basis points of rounded executed notional.
      Rate : Commission_Rate;
   end record;

   --  Invalid fixed fee or negative notional passed to Fee.
   Invalid_Commission : exception;

   --  Open or adjusted execution price is outside the positive price grid.
   Invalid_Execution_Price : exception;

   --  Validate the fixed fee before strategy initialization.
   --  @param Policy Commission configuration.
   --  @exception Invalid_Commission Fixed fee is outside 0 .. Max_Fixed.
   procedure Validate (Policy : Commission);

   --  Add the fixed fee and the proportional fee rounded half to even.
   --  @param Policy Commission configuration.
   --  @param Notional Rounded nonnegative executed notional.
   --  @return Amount charged only if the execution is filled.
   --  @exception Invalid_Commission Invalid policy or negative Notional.
   --  @exception Constraint_Error Result exceeds Money.Amount.
   function Fee (Policy : Commission; Notional : Money.Amount) return Money.Amount;

   --  Adjust the open using exact basis points; round up for buys, down for
   --  sells, on the price grid. A zero rate preserves the open.
   --  @param Open Admitted stored opening price.
   --  @param Direction Side of the proposed fill.
   --  @param Rate Adverse slippage in basis points.
   --  @return Simulated execution price.
   --  @exception Invalid_Execution_Price Open or adjusted price is invalid.
   function Execution_Price (Open : Bars.Price; Direction : Side; Rate : Slippage_Rate) return Bars.Price;
end Market.Backtest.Costs;