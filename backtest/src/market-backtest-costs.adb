--  SPDX-License-Identifier: Apache-2.0

package body Market.Backtest.Costs is
   use type Bars.Price, Money.Amount;
   BPS : constant := 10_000;

   procedure Validate (Policy : Commission) is
   begin
      if Policy.Fixed not in 0 .. Max_Fixed then
         raise Invalid_Commission with "fixed_commission_range";
      end if;
   end Validate;

   function Fee (Policy : Commission; Notional : Money.Amount) return Money.Amount is
      Rate : constant Money.Amount := Money.Amount (Policy.Rate);
      Part : constant Money.Amount := (Notional rem BPS) * Rate;
      Whole : constant Money.Amount := (Notional / BPS) * Rate + Part / BPS;
      Tail : constant Money.Amount := Part rem BPS;
      Up : constant Boolean := Tail > BPS / 2 or else (Tail = BPS / 2 and Whole rem 2 = 1);
   begin
      Validate (Policy);
      if Notional < 0 then
         raise Invalid_Commission with "negative_executed_notional";
      end if;
      return Policy.Fixed + Whole + (if Up then 1 else 0);
   end Fee;

   function Execution_Price (Open : Bars.Price; Direction : Side; Rate : Slippage_Rate) return Bars.Price is
      Multiplier : constant Money.Amount := Money.Amount (BPS + (if Direction = Buy then Rate else -Rate));
      Product : constant Money.Amount := Money.Amount'Integer_Value (Open) * Multiplier;
      Ticks : constant Money.Amount := Product / BPS +
        (if Direction = Buy and then Product rem BPS > 0 then 1 else 0);
   begin
      if Open <= 0.0 or else Ticks not in 1 .. Money.Amount'Integer_Value (Bars.Price'Last) then
         raise Invalid_Execution_Price with "execution_price_range";
      end if;
      return Bars.Price'Fixed_Value (Ticks);
   end Execution_Price;
end Market.Backtest.Costs;