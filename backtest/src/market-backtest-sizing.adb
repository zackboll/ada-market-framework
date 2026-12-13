--  SPDX-License-Identifier: Apache-2.0

package body Market.Backtest.Sizing is
   use type Bars.Price, Money.Amount;

   --  A share quantity as an integer count of 1e-8 share ticks.
   subtype Share_Ticks is Money.Amount range 0 .. Money.Amount'Integer_Value (Strategies.Target_Quantity'Last);
   BPS : constant := 10_000;

   procedure Validate (Value : Money.Amount; Price : Bars.Price) is
   begin
      if Value < 0 or else Price <= 0.0 then
         raise Invalid_Input with "sizing_amount_or_price";
      end if;
   end Validate;

   --  Value * Multiplier / Price in share ticks, rounded down. Amounts, prices
   --  and shares all use a 1e-8 grid, so quanta over price ticks is a share
   --  count and Multiplier = Money.Scale converts it to ticks; a percentage
   --  scales Money.Scale by the rate in basis points.
   function Floor_Shares (Value, Multiplier : Money.Amount; Price : Bars.Price) return Strategies.Target_Quantity is
      Divisor : constant Money.Amount := Money.Amount'Integer_Value (Price);
      Whole : constant Money.Amount := Value / Divisor;
   begin
      if Multiplier = 0 then
         return 0.0;
      elsif Whole > Share_Ticks'Last / Multiplier then
         raise Constraint_Error with "sizing_share_range";
      end if;
      --  Split the division before multiplying. The remainder product uses
      --  at most 26 digits even when the full numerator would overflow.
      declare
         Ticks : constant Share_Ticks := Whole * Multiplier + (Value rem Divisor) * Multiplier / Divisor;
      begin
         return Strategies.Target_Quantity'Fixed_Value (Ticks);
      end;
   end Floor_Shares;

   function Fixed_Notional (Allocation : Money.Amount; Price : Bars.Price) return Strategies.Target_Quantity is
   begin
      Validate (Allocation, Price);
      return Floor_Shares (Allocation, Money.Scale, Price);
   end Fixed_Notional;

   function Percent_Of_Equity (Equity : Money.Amount; Rate : Allocation_Rate; Price : Bars.Price)
                               return Strategies.Target_Quantity is
   begin
      Validate (Equity, Price);
      return Floor_Shares (Equity, Money.Amount (Rate) * (Money.Scale / BPS), Price);
   end Percent_Of_Equity;

   function Cash_Budget (Budget : Money.Amount; Price : Bars.Price; Commission : Costs.Commission;
                         Limit : Strategies.Target_Quantity) return Strategies.Target_Quantity is
      Low : Share_Ticks := 0;
      High : Share_Ticks := Money.Amount'Integer_Value (Limit);
   begin
      Validate (Budget, Price);
      Costs.Validate (Commission);
      if Budget = 0 or else Budget < Commission.Fixed then
         return 0.0;
      end if;
      --  Both rounded notional and rounded fee are nondecreasing on this
      --  grid. Keep zero as the feasible no-purchase choice (no fee).
      while Low < High loop
         declare
            Mid : constant Share_Ticks := Low + (High - Low + 1) / 2;
            Notional : constant Money.Amount := Money.Notional (Price, Strategies.Target_Quantity'Fixed_Value (Mid));
         begin
            if Notional <= Budget and then Costs.Fee (Commission, Notional) <= Budget - Notional then
               Low := Mid;
            else
               High := Mid - 1;
            end if;
         end;
      end loop;
      return Strategies.Target_Quantity'Fixed_Value (Low);
   end Cash_Budget;
end Market.Backtest.Sizing;
